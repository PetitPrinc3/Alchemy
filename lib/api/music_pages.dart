import 'package:logging/logging.dart';

import '../utils/cover_url.dart';
import 'definitions.dart';
import 'http_client.dart';

/// What a search is limited to.
enum MusicFilter { songs, videos, albums, artists, playlists }

/// YouTube Music did not answer, or not what was expected.
class YouTubeException implements Exception {
  const YouTubeException(this.message);

  final String message;

  @override
  String toString() => 'YouTube Music: $message';
}

/// It was taken down, or never existed.
class NoSuchTrack extends YouTubeException {
  const NoSuchTrack(String id) : super('no track $id');
}

/// A page to open: its id, and what narrows it.
class BrowseTarget {
  const BrowseTarget(this.id, [this.params]);

  final String id;
  final String? params;

  static const BrowseTarget home = BrowseTarget('FEmusic_home');
  static const BrowseTarget explore = BrowseTarget('FEmusic_explore');
  static const BrowseTarget moods = BrowseTarget('FEmusic_moods_and_genres');

  /// As one string, for what is saved: "FEmusic_moods|ggMPOg1u".
  static BrowseTarget parse(String text) {
    final int cut = text.indexOf('|');
    return cut < 0
        ? BrowseTarget(text)
        : BrowseTarget(text.substring(0, cut), text.substring(cut + 1));
  }

  @override
  String toString() => params == null ? id : '$id|$params';
}

/// "Chill", "Hip-Hop"...
class Mood {
  const Mood(this.title, this.target, {this.color});

  final String title;
  final BrowseTarget target;
  final int? color;
}

class PageSection {
  const PageSection(this.title, this.items, {this.more});

  final String title;

  /// [Track], [Album], [Artist], [Playlist] or [Mood]
  final List<Object> items;
  final BrowseTarget? more;
}

/// The pages of YouTube Music, whoever reads them.
abstract interface class MusicPages {
  /// Everything at once, most relevant first, or only what [filter] keeps.
  Future<List<Object>> search(String query, {MusicFilter? filter});

  Future<List<String>> suggestions(String query);

  /// The next page is asked as somebody new.
  void forgetVisitor();

  Future<Album> album(String id);

  /// Up to [limit] tracks. [Playlist.trackCount] tells how many there are.
  Future<Playlist> playlist(String id, {int limit = 100});

  /// The page of an artist, with the few songs and albums it shows.
  Future<Artist> artist(String id);

  /// All the albums of an artist, singles included.
  Future<List<Album>> discography(String artistId);

  /// All the songs of an artist, most played first.
  Future<List<Track>> songsOf(String artistId, {int limit = 100});

  /// A page made of sections: home, new releases, a mood...
  Future<List<PageSection>> sections(BrowseTarget target,
      {int pages = 1, String? language});

  /// An endless list around a track: [limit] of them, itself first.
  Future<List<Track>> radio(String trackId, {int limit = 50});

  /// A mix found on a page, which has no page of its own.
  Future<List<Track>> mix(String playlistId, {int limit = 50});
}

/// Two readers of the same pages, written by different people: when YouTube
/// changes, they rarely fail together.
///
/// [main] is asked first. [backup] answers when it cannot, and goes first for a
/// while once this happened several times in a row.
class SteadyMusic implements MusicPages {
  SteadyMusic(this.main, this.backup, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final MusicPages main;
  final MusicPages backup;
  final DateTime Function() _now;

  /// One failure can come from the page itself: a deleted playlist...
  static const int tolerance = 3;
  static const Duration rest = Duration(minutes: 30);

  final Map<String, int> _failures = {};
  final Map<String, DateTime> _restingUntil = {};

  @override
  void forgetVisitor() {
    main.forgetVisitor();
    backup.forgetVisitor();
  }

  /// Kinds of pages that [main] no longer reads. An update is due.
  Set<String> get broken => {
        for (final MapEntry(:key, :value) in _failures.entries)
          if (value >= tolerance) key,
      };

  Future<T> _ask<T>(
    String page,
    Future<T> Function(MusicPages reader) ask,
    bool Function(T answer) isFull,
  ) async {
    final DateTime? resting = _restingUntil[page];
    final bool isMainFirst = resting == null || _now().isAfter(resting);
    T? poor;
    Object? failure;
    StackTrace? trace;
    bool hasMainFailed = false;
    for (final MusicPages reader
        in isMainFirst ? [main, backup] : [backup, main]) {
      final bool isMain = identical(reader, main);
      try {
        final T answer = await ask(reader);
        if (isFull(answer)) {
          if (isMain) {
            _failures.remove(page);
            _restingUntil.remove(page);
          } else if (hasMainFailed) {
            _reportMain(page, failure);
          }
          return answer;
        }
        poor ??= answer;
      } catch (e, s) {
        // Nobody can answer without a network
        if (isNetworkFailure(e)) rethrow;
        failure ??= e;
        trace ??= s;
      }
      if (isMain) hasMainFailed = true;
    }
    // Nothing better: a search without results is an answer, too
    if (poor != null) return poor;
    Error.throwWithStackTrace(failure!, trace!);
  }

  void _reportMain(String page, Object? failure) {
    final int count = (_failures[page] ?? 0) + 1;
    _failures[page] = count;
    if (count >= tolerance) _restingUntil[page] = _now().add(rest);
    Logger.root.warning(
        'The backup reader answered for "$page" ($count): ${failure ?? 'empty'}');
  }

  @override
  Future<List<Object>> search(String query, {MusicFilter? filter}) => _ask(
      'search', (r) => r.search(query, filter: filter), (a) => a.isNotEmpty);

  @override
  Future<List<String>> suggestions(String query) =>
      _ask('suggestions', (r) => r.suggestions(query), (a) => a.isNotEmpty);

  @override
  Future<Album> album(String id) => _ask(
      'album', (r) => r.album(id), (a) => a.tracks?.isNotEmpty ?? false);

  @override
  Future<Playlist> playlist(String id, {int limit = 100}) => _ask('playlist',
      (r) => r.playlist(id, limit: limit), (a) => a.tracks?.isNotEmpty ?? false);

  @override
  Future<Artist> artist(String id) => _ask('artist', (r) => r.artist(id),
      (a) => a.topTracks.isNotEmpty || a.albums.isNotEmpty);

  @override
  Future<List<Album>> discography(String artistId) => _ask(
      'discography', (r) => r.discography(artistId), (a) => a.isNotEmpty);

  @override
  Future<List<Track>> songsOf(String artistId, {int limit = 100}) => _ask(
      'songs', (r) => r.songsOf(artistId, limit: limit), (a) => a.isNotEmpty);

  @override
  Future<List<PageSection>> sections(BrowseTarget target,
          {int pages = 1, String? language}) =>
      _ask(
          'sections',
          (r) => r.sections(target, pages: pages, language: language),
          (a) => a.isNotEmpty);

  @override
  Future<List<Track>> radio(String trackId, {int limit = 50}) =>
      _ask('mix', (r) => r.radio(trackId, limit: limit), (a) => a.isNotEmpty);

  @override
  Future<List<Track>> mix(String playlistId, {int limit = 50}) =>
      _ask('mix', (r) => r.mix(playlistId, limit: limit), (a) => a.isNotEmpty);
}

// ---- What both readers need ----

/// "1.2M subscribers", "12,5 M abonnés", "4 830 titres"
int? readCount(String? text) {
  final RegExpMatch? found = _count.firstMatch(text ?? '');
  if (found == null) return null;
  final String whole = found[1]!.replaceAll(RegExp(r'\D'), '');
  final double value = double.parse('$whole.${found[2] ?? '0'}');
  final int scale = switch (found[3]?.toLowerCase()) {
    'k' => 1000,
    'm' || 'mio' || 'mln' => 1000000,
    'b' || 'md' || 'mrd' => 1000000000,
    _ => 1,
  };
  return (value * scale).round();
}

final RegExp _count = RegExp(
    r'(\d{1,3}(?:[\s\u00a0\u202f.,]\d{3})+|\d+)(?:[.,](\d{1,2}))?[\s\u00a0\u202f]*(k|m|b|md|mrd|mio|mln)?\b',
    caseSensitive: false);

/// "1.2M views", "84 songs", "5 hours": how many tracks there are, when [known]
/// of them are here. The exact count is the smallest number that fits.
int? readTrackCount(Iterable<String> parts, int known) {
  int? count;
  for (final String part in parts) {
    if (!part.trim().startsWith(RegExp(r'\d'))) continue;
    final int? n = readCount(part);
    if (n != null && n >= known && (count == null || n < count)) count = n;
  }
  return count;
}

/// The same cover, large and small.
ImageDetails? coverOf(String? address, {String type = 'cover'}) {
  if (address == null || address.isEmpty) return null;
  final String url = address.startsWith('//') ? 'https:$address' : address;
  return ImageDetails(
    type: type,
    fullUrl: CoverUrl.sized(url, 1000),
    thumbUrl: CoverUrl.small(url),
  );
}

/// YouTube does not always say it, and never in the same words.
AlbumType albumTypeFor(int tracks) => tracks <= 3
    ? AlbumType.SINGLE
    : tracks <= 6
        ? AlbumType.EP
        : AlbumType.ALBUM;
