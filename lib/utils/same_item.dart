/// Tells whether two descriptions are about the same thing. Two services, or two
/// files, never use the same words: other artists first, a title with its guests
/// or without them, an author or none.
library;

import 'text_search.dart';
import 'track_match.dart';

/// What makes an item what it is, ready to be compared.
class Signature {
  const Signature._(
    this.title,
    this.artists, {
    this.isrc = '',
    this.seconds = 0,
    this.needsArtist = false,
  });

  /// A recording: "Halo (Live)" is not "Halo".
  factory Signature.track(MusicMatch track) => Signature._(
    _titleOf(track.title),
    _namesOf(track.artists),
    isrc: plainIsrc(track.isrc),
    seconds: track.duration?.inSeconds ?? 0,
    needsArtist: true,
  );

  factory Signature.album(MusicMatch album) =>
      Signature._(_titleOf(album.title), _namesOf(album.artists));

  /// An artist, or a podcast with who makes it.
  factory Signature.named(String name, [List<String> by = const []]) =>
      Signature._(plainArtist(name), _namesOf(by));

  /// Empty when nobody knows it yet: it is then like nothing else
  final String title;
  final List<String> artists;
  final String isrc;

  /// 0 when it is unknown
  final int seconds;

  /// Too many tracks are called "Intro"
  final bool needsArtist;

  static String _titleOf(String title) {
    if (title.trim().isEmpty) return '';
    final ParsedTitle parsed = ParsedTitle(title);
    final List<String> version = [...parsed.marks, ...parsed.details]..sort();
    return '${parsed.words.join(' ')}|${version.join(' ')}';
  }

  static List<String> _namesOf(List<String> names) => [
    for (final String name in names)
      if (plainArtist(name) case final String plain when plain.isNotEmpty)
        plain,
  ];

  /// Services cut the silence at the end, or not
  static const int _tolerance = 10;
  static const int _sameLength = 2;

  bool isSameAs(Signature other) {
    if (isrc.isNotEmpty && isrc == other.isrc) return true;
    if (title.isEmpty || title != other.title) return false;
    final int? gap = seconds == 0 || other.seconds == 0
        ? null
        : (seconds - other.seconds).abs();
    if (artists.isEmpty || other.artists.isEmpty) {
      return !needsArtist || (gap != null && gap <= _sameLength);
    }
    return (gap ?? 0) <= _tolerance &&
        artists.any((a) => other.artists.any((b) => _isSameName(a, b)));
  }

  /// "TF1" and "TF1 Podcasts", "Tyler" and "Tyler, The Creator".
  static bool _isSameName(String a, String b) =>
      a == b || ' $a '.contains(' $b ') || ' $b '.contains(' $a ');
}

/// Finds an item among thousands, by its [Signature].
class SameItems<T extends Object> {
  final Map<String, List<(Signature, T)>> _byTitle = {};
  final Map<String, List<(Signature, T)>> _byIsrc = {};

  void add(Signature signature, T item) {
    (_byTitle[signature.title] ??= []).add((signature, item));
    if (signature.isrc.isNotEmpty) {
      (_byIsrc[signature.isrc] ??= []).add((signature, item));
    }
  }

  T? find(Signature signature, {bool Function(T item)? where}) {
    for (final (Signature known, T item) in [
      ...?_byIsrc[signature.isrc],
      ...?_byTitle[signature.title],
    ]) {
      if (known.isSameAs(signature) && (where?.call(item) ?? true)) return item;
    }
    return null;
  }
}

/// "Soir (2)" is how a file tells it from another "Soir".
String plainListTitle(String title) =>
    normalizeText(title.replaceFirst(RegExp(r'\s\(\d+\)$'), ''));

const Set<String> _lovedLists = {
  'loved tracks', 'loved songs', 'favorite tracks', 'favourite tracks', //
  'favorite songs', 'favourite songs', 'coups de coeur', 'titres favoris',
  'morceaux favoris', 'liked songs', 'liked music', 'titres likes',
  'lieblingssongs', 'canciones favoritas', 'brani preferiti',
};

/// Whether a list is what its service calls the favorites.
bool isLovedList(String title) => _lovedLists.contains(plainListTitle(title));
