import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/json_view.dart';
import 'definitions.dart';
import 'music_pages.dart';
import 'youtube_parser.dart';

/// Asks YouTube Music what its own site asks, like NewPipe does: no account, no
/// key, nothing about the user.
///
/// The backup of InnerTubePages, for when a change of YouTube is not in
/// InnerTubeX yet.
class YouTubeMusic implements MusicPages {
  YouTubeMusic(
    this._client, {
    required this.language,
    required this.country,
  });

  final http.Client _client;

  /// Of the titles of the pages: "fr"
  final String Function() language;

  /// Of the charts and the new releases: "FR"
  final String Function() country;

  static const String _host = 'music.youtube.com';
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';

  /// Given by the first answer. Without it, some pages come back empty.
  String? _visitor;
  DateTime _visitorSince = DateTime.now();

  /// YouTube recognizes a visitor by it: none lasts longer
  static const Duration _visit = Duration(hours: 3);

  @override
  void forgetVisitor() {
    _visitor = null;
    _visitorSince = DateTime.now();
  }

  Future<JsonView> _ask(
    String endpoint,
    Map<String, Object?> question, {
    Continuation? after,
    String? language,
  }) async {
    final String spoken = language ?? this.language();
    final DateTime now = DateTime.now().toUtc();
    String two(int n) => '$n'.padLeft(2, '0');
    final Uri address = Uri.https(_host, '/youtubei/v1/$endpoint', {
      'prettyPrint': 'false',
      if (after != null && !after.isInBody) ...{
        'ctoken': after.token,
        'continuation': after.token,
      },
    });
    // Android can keep the app open for days
    if (DateTime.now().difference(_visitorSince) > _visit) forgetVisitor();
    final String? visitor = _visitor;
    final http.Response response = await _client.post(
      address,
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': userAgent,
        'Origin': 'https://$_host',
        'Referer': 'https://$_host/',
        'Accept-Language': spoken,
        // "Reject all" on the page about cookies, which would come first
        'Cookie': 'SOCS=CAI',
        if (visitor != null) 'X-Goog-Visitor-Id': visitor,
      },
      body: jsonEncode({
        'context': {
          'client': {
            'clientName': 'WEB_REMIX',
            'clientVersion':
                '1.${now.year}${two(now.month)}${two(now.day)}.01.00',
            'hl': spoken,
            'gl': country(),
            if (visitor != null) 'visitorData': visitor,
          },
          'user': {'lockedSafetyMode': false},
        },
        if (after != null && after.isInBody)
          'continuation': after.token
        else
          ...question,
      }),
    );
    if (response.statusCode != 200) {
      throw YouTubeException('HTTP ${response.statusCode} for $endpoint');
    }
    final JsonView page = JsonView(jsonDecode(utf8.decode(response.bodyBytes)));
    _visitor = page.at('responseContext.visitorData').string ?? _visitor;
    return page;
  }

  Future<JsonView> _browse(BrowseTarget target,
          {Continuation? after, String? language}) =>
      _ask(
        'browse',
        {
          'browseId': target.id,
          if (target.params != null) 'params': target.params,
        },
        after: after,
        language: language,
      );

  // ---- Search ----

  static const Map<MusicFilter, String> _filters = {
    MusicFilter.songs: 'EgWKAQIIAWoMEA4QChADEAQQCRAF',
    MusicFilter.videos: 'EgWKAQIQAWoMEA4QChADEAQQCRAF',
    MusicFilter.albums: 'EgWKAQIYAWoMEA4QChADEAQQCRAF',
    MusicFilter.artists: 'EgWKAQIgAWoMEA4QChADEAQQCRAF',
    MusicFilter.playlists: 'EgeKAQQoAEABagwQDhAKEAMQBBAJEAU=',
  };

  @override
  Future<List<Object>> search(String query, {MusicFilter? filter}) async =>
      YouTubeParser.results(await _ask('search', {
        'query': query,
        'params': ?_filters[filter],
      }));

  @override
  Future<List<String>> suggestions(String query) async =>
      YouTubeParser.suggestions(
          await _ask('music/get_search_suggestions', {'input': query}));

  // ---- Pages ----

  @override
  Future<Album> album(String id) async {
    final JsonView page = await _browse(BrowseTarget(id));
    return YouTubeParser.album(page, id) ??
        (throw YouTubeException('no album $id'));
  }

  @override
  Future<Playlist> playlist(String id, {int limit = 100}) async {
    final BrowseTarget target = BrowseTarget('VL$id');
    JsonView page = await _browse(target);
    final Playlist playlist = YouTubeParser.playlist(page, id) ??
        (throw YouTubeException('no playlist $id'));
    final List<Track> tracks = playlist.tracks!;
    final Set<String?> known = {for (final Track t in tracks) t.id};
    while (tracks.length < limit) {
      final Continuation? next = YouTubeParser.next(page);
      if (next == null) break;
      page = await _browse(target, after: next);
      final int before = tracks.length;
      for (final Track t in YouTubeParser.moreTracks(page)) {
        if (known.add(t.id)) tracks.add(t);
      }
      // The same page again would never end
      if (tracks.length == before) break;
    }
    if ((playlist.trackCount ?? 0) < tracks.length ||
        YouTubeParser.next(page) == null) {
      playlist.trackCount = tracks.length;
    }
    playlist.duration = tracks.fold<Duration>(
        Duration.zero, (sum, t) => sum + t.duration);
    return playlist;
  }

  @override
  Future<Artist> artist(String id) async {
    final JsonView page = await _browse(BrowseTarget(id));
    return YouTubeParser.artist(page, id) ??
        (throw YouTubeException('no artist $id'));
  }

  @override
  Future<List<Album>> discography(String artistId) async {
    final JsonView page = await _browse(BrowseTarget(artistId));
    final List<BrowseTarget> more = YouTubeParser.albumPages(page);
    final Map<String?, Album> albums = {
      for (final Album a
          in YouTubeParser.artist(page, artistId)?.albums ?? const [])
        a.id: a,
    };
    for (final (int i, BrowseTarget target) in more.indexed) {
      for (final Album a in YouTubeParser.albums(await _browse(target))) {
        albums[a.id] ??= a
          ..type = i == 0 ? AlbumType.ALBUM : AlbumType.SINGLE;
      }
    }
    return albums.values.toList()
      ..sort((a, b) => (b.releaseDate ?? '').compareTo(a.releaseDate ?? ''));
  }

  @override
  Future<List<Track>> songsOf(String artistId, {int limit = 100}) async {
    final JsonView page = await _browse(BrowseTarget(artistId));
    final String? list = YouTubeParser.songsPage(page);
    if (list != null) return (await playlist(list, limit: limit)).tracks!;
    return YouTubeParser.artist(page, artistId)?.topTracks ?? [];
  }

  @override
  Future<List<PageSection>> sections(BrowseTarget target,
      {int pages = 1, String? language}) async {
    JsonView page = await _browse(target, language: language);
    final List<PageSection> out = YouTubeParser.sections(page);
    for (int i = 1; i < pages; i++) {
      final Continuation? next = YouTubeParser.next(page);
      if (next == null) break;
      page = await _browse(target, after: next, language: language);
      out.addAll(YouTubeParser.sections(page));
    }
    return out;
  }

  // ---- Radio ----

  @override
  Future<List<Track>> radio(String trackId, {int limit = 50}) =>
      _queue({'videoId': trackId, 'playlistId': 'RDAMVM$trackId'}, limit);

  @override
  Future<List<Track>> mix(String playlistId, {int limit = 50}) =>
      _queue({'playlistId': playlistId}, limit);

  Future<List<Track>> _queue(Map<String, Object?> from, int limit) async {
    final Map<String, Object?> question = {
      'enablePersistentPlaylistPanel': true,
      'isAudioOnly': true,
      'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
      'params': 'wAEB',
      ...from,
    };
    JsonView page = await _ask('next', question);
    final List<Track> tracks = YouTubeParser.radio(page);
    final Set<String?> known = {for (final Track t in tracks) t.id};
    while (tracks.isNotEmpty && tracks.length < limit) {
      final Continuation? next = YouTubeParser.next(page);
      if (next == null) break;
      page = await _ask('next', question, after: next);
      final int before = tracks.length;
      for (final Track t in YouTubeParser.moreTracks(page)) {
        if (known.add(t.id)) tracks.add(t);
      }
      if (tracks.length == before) break;
    }
    return tracks;
  }
}
