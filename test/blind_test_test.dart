import 'dart:math';

import 'package:alchemy/api/blind_questions.dart';
import 'package:alchemy/api/definitions.dart';
import 'package:flutter_test/flutter_test.dart';

Track track(int i, {String? title, String? artist}) => Track(
      id: '$i',
      title: title ?? 'Title $i',
      artists: [Artist(id: 'a$i', name: artist ?? 'Artist $i')],
    );

void main() {
  test('ten questions, four different choices, the answer among them', () {
    final List<Track> tracks = [for (int i = 0; i < 40; i++) track(i)];
    for (final BlindTestSubType type in BlindTestSubType.values) {
      final questions = makeBlindQuestions(tracks, type, Random(3));
      expect(questions.length, 10);
      expect(questions.map((q) => q.track!.id).toSet().length, 10);
      for (final BlindQuestion q in questions) {
        expect(q.choices.length, 4);
        expect(q.choices.map((t) => t.id).toSet().length, 4);
        expect(q.choices.any((t) => t.id == q.track!.id), true);
      }
    }
  });

  test('never offers the same artist twice', () {
    final List<Track> tracks = [
      for (int i = 0; i < 40; i++) track(i, artist: 'Artist ${i % 5}'),
    ];
    for (final BlindQuestion q
        in makeBlindQuestions(tracks, BlindTestSubType.ARTISTS, Random(1))) {
      expect(
          q.choices.map((t) => t.artists!.first.name).toSet().length, 4);
    }
  });

  test('a short list gives a short game', () {
    final List<Track> tracks = [for (int i = 0; i < 5; i++) track(i)];
    expect(
      makeBlindQuestions(tracks, BlindTestSubType.TRACKS, Random(1)).length,
      5,
    );
  });

  test('refuses what cannot make four choices', () {
    void make(List<Track> tracks, BlindTestSubType type) =>
        makeBlindQuestions(tracks, type, Random(1));
    expect(() => make([track(1), track(2)], BlindTestSubType.TRACKS),
        throwsA(isA<NotEnoughTracks>()));
    expect(
      () => make([for (int i = 0; i < 9; i++) track(i, artist: 'Same')],
          BlindTestSubType.ARTISTS),
      throwsA(isA<NotEnoughTracks>()),
    );
  });

  test('the faster, the more points', () {
    expect(pointsFor(const Duration(seconds: 30)), 99);
    expect(pointsFor(const Duration(seconds: 15)), 50);
    expect(pointsFor(Duration.zero), 0);
    expect(pointsFor(const Duration(seconds: -1)), 0);
  });
}
