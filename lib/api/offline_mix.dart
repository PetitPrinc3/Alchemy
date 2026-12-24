import 'dart:math';

import 'definitions.dart';

/// Makes mixes out of what is on the device, or of what YouTube Music gives.
///
/// Not a plain shuffle: tracks you love or used to play come up more often, and
/// so do the artists you like. Those just heard wait their turn, and an artist
/// never plays twice in a row unless there is nothing else.
class OfflineMix {
  OfflineMix({
    required this.isLoved,
    this.taste,
    this.history = const [],
    Random? random,
  }) : _random = random ?? Random();

  final bool Function(Track track) isLoved;

  /// How much its artists are liked, between 0 and 1
  final double Function(Track track)? taste;

  /// Ids of the tracks played, latest last
  final List<String> history;
  final Random _random;

  static const int _justHeard = 30;

  List<Track> build(List<Track> pool, {int length = 100}) {
    final Map<String, int> plays = {};
    for (final String id in history) {
      plays[id] = (plays[id] ?? 0) + 1;
    }
    final Set<String> recent =
        history.skip(max(0, history.length - _justHeard)).toSet();

    // Weighted shuffle: each track draws a number, better odds for some
    final List<(double, Track)> drawn = [
      for (final Track track in pool)
        (
          pow(
            _random.nextDouble(),
            1 / _weight(track, plays[track.id] ?? 0, recent.contains(track.id)),
          ).toDouble(),
          track,
        ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return _spread([for (final (_, Track t) in drawn) t]).take(length).toList();
  }

  double _weight(Track track, int plays, bool isRecent) =>
      (1 +
          (isLoved(track) ? 1.5 : 0) +
          min(plays, 10) * 0.2 +
          (taste?.call(track) ?? 0) * 4) *
      (isRecent ? 0.15 : 1);

  /// Tracks of the same artist, then of the artists they play with, then others
  /// loved ones to fill up.
  List<Track> around(Artist artist, List<Track> pool, {int length = 60}) {
    bool has(Track t, Iterable<String?> ids) =>
        t.artists?.any((a) => ids.contains(a.id)) ?? false;
    final List<Track> own = pool.where((t) => has(t, [artist.id])).toList();
    final Set<String?> friends = own
        .expand((t) => t.artists ?? const <Artist>[])
        .map((a) => a.id)
        .where((id) => id != artist.id)
        .toSet();
    final List<Track> near = pool
        .where((t) => !has(t, [artist.id]) && has(t, friends))
        .toList();
    final Set<Track> used = {...own, ...near};
    final List<Track> loved =
        pool.where((t) => !used.contains(t) && isLoved(t)).toList();
    return _spread([
      ...build(own, length: length ~/ 2),
      ...build(near, length: length ~/ 4),
      ...build(loved, length: length ~/ 4),
    ]).take(length).toList();
  }

  /// Moves tracks so that the same artist does not follow itself.
  static List<Track> _spread(List<Track> tracks) {
    final List<Track> left = List.of(tracks);
    final List<Track> out = [];
    String? previous;
    while (left.isNotEmpty) {
      int next = 0;
      // Not too far: the order means something
      for (int i = 0; i < min(left.length, 25); i++) {
        if (_artistOf(left[i]) != previous) {
          next = i;
          break;
        }
      }
      final Track track = left.removeAt(next);
      previous = _artistOf(track);
      out.add(track);
    }
    return out;
  }

  static String? _artistOf(Track track) =>
      track.artists?.firstOrNull?.name ?? track.artists?.firstOrNull?.id;
}
