import 'dart:math';

import '../exports/foreign_library.dart';
import 'definitions.dart';
import 'listening.dart';
import 'user_library.dart';

/// What the user likes, worked out here from their library and from what they
/// listened to. It sorts what YouTube Music gives to everybody.
class Tastes {
  Tastes({
    Iterable<PlayedTrack> played = const [],
    Iterable<Track> loved = const [],
    Iterable<Artist> artists = const [],
    DateTime? now,
  }) {
    final int year = (now ?? DateTime.now()).year;
    void add(String? name, double points) {
      if (name == null || name.isEmpty) return;
      final String key = artistKey(name);
      _artists[key] = (_artists[key] ?? 0) + points;
      _names[key] ??= name;
    }

    for (final PlayedTrack track in played) {
      double points = 0;
      for (int age = 0; age < 15; age++) {
        final int plays = track.total(year - age).plays;
        // Tastes change: a year ago counts for less
        points +=
            plays *
            (age == 0
                ? 1
                : age == 1
                ? 0.6
                : 0.3);
      }
      _tracks[track.key] = points;
      add(track.artist, points);
    }
    for (final Track track in loved) {
      _loved.add(_keyOf(track));
      add(track.artists?.firstOrNull?.name, 3);
    }
    for (final Artist artist in artists) {
      add(artist.name, 10);
    }
    _most = _artists.values.fold(0, max);
  }

  /// Those of the user, now.
  factory Tastes.now() {
    final (int, int, int) state = (
      listening.tracks.length,
      userLibrary.count(LibraryKind.tracks),
      userLibrary.count(LibraryKind.artists),
    );
    // Read again when it means something: it takes a while with years of music
    if (_last case (final Tastes tastes, final Object of, final DateTime at)
        when of == state &&
            DateTime.now().difference(at) < const Duration(minutes: 30)) {
      return tastes;
    }
    final Tastes tastes = Tastes(
      played: listening.tracks,
      loved: userLibrary.lovedTracks,
      artists: userLibrary.artists,
    );
    _last = (tastes, state, DateTime.now());
    return tastes;
  }

  static (Tastes, Object, DateTime)? _last;

  final Map<String, double> _artists = {};
  final Map<String, String> _names = {};
  final Map<String, double> _tracks = {};
  final Set<String> _loved = {};
  late final double _most;

  static String _keyOf(Track track) =>
      trackKey(track.title ?? '', track.artists?.firstOrNull?.name);

  bool get isEmpty => _artists.isEmpty;

  /// Between 0 and 1. The tenth favorite artist still counts for a lot.
  double ofArtist(String? name) => name == null || _most == 0
      ? 0
      : sqrt((_artists[artistKey(name)] ?? 0) / _most);

  /// Between 0 and 1, by its best known artist.
  double of(Track track) => [
    for (final Artist a in track.artists ?? const <Artist>[]) ofArtist(a.name),
  ].fold(0, max);

  /// In the library, or played more than once.
  bool knows(Track track) {
    final String key = _keyOf(track);
    return _loved.contains(key) || (_tracks[key] ?? 0) > 1;
  }

  /// Names, the favorite first.
  List<String> favoriteArtists({int count = 20}) {
    final List<String> keys = _artists.keys.toList()
      ..sort((a, b) => _artists[b]!.compareTo(_artists[a]!));
    return [for (final String key in keys.take(count)) _names[key]!];
  }
}
