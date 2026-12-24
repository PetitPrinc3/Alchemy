/// How the playlists of Alchemy are filled, without asking anybody.
library;

import 'dart:math';

import 'definitions.dart';
import 'listening.dart';
import 'offline_mix.dart';
import 'tastes.dart';
import 'waiting.dart';

/// Played a lot, not for four months. Not the same ones every day.
List<PlayedTrack> forgottenTracks(
  Iterable<PlayedTrack> played,
  DateTime now, {
  int count = 40,
}) {
  final DateTime limit = now.subtract(const Duration(days: 120));
  final List<PlayedTrack> old = [
    for (final PlayedTrack track in played)
      if (track.last?.isBefore(limit) ?? false)
        if (track.total().plays >= 4) track,
  ]..sort((a, b) => b.total().plays.compareTo(a.total().plays));
  final Random random = Random(now.year * 10000 + now.month * 100 + now.day);
  return (old.take(count * 4).toList()..shuffle(random)).take(count).toList();
}

/// Monday of the week of [day].
String weekOf(DateTime day) {
  final DateTime monday = DateTime(
    day.year,
    day.month,
    day.day - day.weekday + 1,
  );
  return '${monday.year}-${monday.month}-${monday.day}';
}

/// What the user does not know among [around]. New artists first, and never
/// three times the same.
List<Track> discover(
  List<Track> around,
  Tastes tastes, {
  int count = 30,
  Random? random,
}) {
  final Map<String?, int> times = {};
  final Map<String?, Track> pool = {};
  for (final Track track in around) {
    // Near several of the seeds: more likely to please
    times[track.id] = (times[track.id] ?? 0) + 1;
    if (!tastes.knows(track) && !Waiting.owns(track.id)) {
      pool[track.id] ??= track;
    }
  }
  final Map<String?, int> byArtist = {};
  return OfflineMix(
        isLoved: (_) => false,
        taste: (t) =>
            (1 - tastes.of(t)) * 0.5 + min(times[t.id] ?? 1, 3) / 3 * 0.5,
        random: random,
      )
      .build(pool.values.toList(), length: pool.length)
      .where((t) {
        final String? artist = t.artists?.firstOrNull?.name;
        return (byArtist[artist] = (byArtist[artist] ?? 0) + 1) <= 2;
      })
      .take(count)
      .toList();
}
