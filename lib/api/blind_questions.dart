import 'dart:math';

import 'definitions.dart';

/// Answers offered for one extract.
class BlindQuestion {
  /// Null for the official ones, until answered
  Track? track;
  final String? mediaToken;
  final List<Track> choices;

  BlindQuestion({this.track, this.mediaToken, required this.choices});
}

/// Not enough tracks, or artists, to make questions.
class NotEnoughTracks implements Exception {
  const NotEnoughTracks();
}

/// How long each extract lasts.
const Duration blindExtract = Duration(seconds: 30);

/// For an answer given at once.
const int maxBlindPoints = 99;

/// The faster, the more points.
int pointsFor(Duration left) =>
    (left.inMilliseconds * maxBlindPoints / blindExtract.inMilliseconds)
        .round()
        .clamp(0, maxBlindPoints);

const int _length = 10;

/// Four choices per question, never twice the same title, or the same artist
/// if that is what must be found.
List<BlindQuestion> makeBlindQuestions(
    List<Track> tracks, BlindTestSubType type, Random random) {
  String nameOf(Track track) => (type == BlindTestSubType.TRACKS
              ? track.title
              : track.artists?.firstOrNull?.name)
          ?.trim()
          .toLowerCase() ??
      '';

  final List<Track> pool = [
    for (final Track track in tracks)
      if (track.id != null && nameOf(track).isNotEmpty) track,
  ]..shuffle(random);
  if (pool.map(nameOf).toSet().length < 4) throw const NotEnoughTracks();

  return [
    for (final Track track in pool.take(_length))
      BlindQuestion(
        track: track,
        choices: _choices(track, pool, nameOf, random),
      ),
  ];
}

List<Track> _choices(Track answer, List<Track> pool,
    String Function(Track) nameOf, Random random) {
  final Map<String, Track> choices = {nameOf(answer): answer};
  for (final Track track in [...pool]..shuffle(random)) {
    if (choices.length == 4) break;
    choices.putIfAbsent(nameOf(track), () => track);
  }
  return choices.values.toList()..shuffle(random);
}
