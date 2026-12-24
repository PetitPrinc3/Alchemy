import 'dart:math';

import '../service/audio_service.dart';
import 'blind_questions.dart';
import 'cache.dart';
import 'definitions.dart';
import 'music_library.dart';

/// One game: questions, answers and points. Made from the tracks of a playlist,
/// with scores kept on the device.
class BlindTestGame {
  BlindTestGame(this.playlist, this.type);

  final Playlist playlist;
  final BlindTestSubType type;
  final List<BlindQuestion> questions = [];
  int points = 0;

  Future<void> load() async {
    List<Track> tracks = playlist.tracks ?? const [];
    if (tracks.length < (playlist.trackCount ?? 0) || tracks.isEmpty) {
      await for (final Playlist page
          in musicLibrary.playlist(playlist.id ?? '')) {
        tracks = page.tracks ?? tracks;
      }
    }
    questions.addAll(makeBlindQuestions(
      tracks.where((t) => musicLibrary.isPlayable(t.id)).toList(),
      type,
      Random(),
    ));
  }

  Future<void> play(AudioPlayerHandler player, BlindQuestion question) =>
      player.playBlindTest(question.track, cover: playlist.image?.full);

  /// Counts the points of an answer. Returns the id of the right one.
  String answer(BlindQuestion question, String id, Duration left) {
    final String good = question.track.id!;
    if (id == good) points += pointsFor(left);
    return good;
  }

  static int bestScore(Playlist playlist, BlindTestSubType type) =>
      cache.blindTestScores['${playlist.id}_${type.name}'] ?? 0;

  /// Keeps the score. Returns the best one.
  Future<int> finish() async {
    if (points > bestScore(playlist, type)) {
      cache.blindTestScores['${playlist.id}_${type.name}'] = points;
      await cache.save();
    }
    return bestScore(playlist, type);
  }
}
