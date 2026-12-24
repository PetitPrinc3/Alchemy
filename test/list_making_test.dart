import 'dart:math';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/listening.dart';
import 'package:alchemy/api/list_making.dart';
import 'package:alchemy/api/tastes.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

Track track(String id, String title, String artist) => Track(
  id: id,
  title: title,
  artists: [Artist(name: artist)],
);

void main() {
  test('weeks start on Mondays', () {
    expect(weekOf(DateTime(2026, 12, 23)), '2026-12-21');
    expect(weekOf(DateTime(2026, 12, 21)), '2026-12-21');
    expect(weekOf(DateTime(2027, 1, 3)), '2026-12-28');
  });

  test('forgotten: often, and long ago', () async {
    final Listening listening = Listening();
    final Listens listens = Listens();
    void play(String title, DateTime at, int times) {
      for (int i = 0; i < times; i++) {
        listens.add(MusicMatch(title: title, artists: const ['Ida']), at);
      }
    }

    play('Vieux', DateTime(2025, 3), 8);
    play('Vieux et rare', DateTime(2025, 3), 2);
    play('Tout frais', DateTime(2026, 12), 9);
    await listening.addForeign(Service.spotify, listens);
    final List<PlayedTrack> forgotten = forgottenTracks(
      listening.tracks,
      DateTime(2026, 12, 23),
    );
    expect(forgotten.map((t) => t.title).toList(), ['Vieux']);
  });

  test('discoveries are new, and varied', () {
    final Tastes tastes = Tastes(loved: [track('a', 'Halo', 'Ida')]);
    final List<Track> found = discover(
      [
        track('x1', 'Halo', 'Ida'),
        for (int i = 0; i < 6; i++) track('i$i', 'Autre $i', 'Ida'),
        for (int i = 0; i < 6; i++) track('o$i', 'Titre $i', 'Olga'),
        track('o1', 'Titre 1', 'Olga'),
        track('h', 'Port', 'Hublot'),
      ],
      tastes,
      random: Random(1),
    );
    expect(found.any((t) => t.title == 'Halo'), false);
    expect(found.length, 5);
    expect({for (final t in found) t.id}.length, 5);
  });
}
