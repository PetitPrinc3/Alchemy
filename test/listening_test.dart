import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/listening.dart';
import 'package:alchemy/api/tastes.dart';
import 'package:alchemy/api/waiting.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

Track track(String id, String title, String artist, {int seconds = 200}) =>
    Track(
      id: id,
      title: title,
      duration: Duration(seconds: seconds),
      artists: [Artist(id: 'UC_$artist', name: artist)],
    );

void main() {
  late Directory directory;

  Future<Listening> open([String name = 'a']) async {
    final Listening listening = Listening();
    await listening.open(
      JsonFile('${directory.path}/$name.json'),
      JsonFile('${directory.path}/${name}_others.json'),
    );
    return listening;
  }

  Listens years() => Listens()
    ..add(
      const MusicMatch(title: 'Halo', artists: ['Ida'], isrc: 'FR1'),
      DateTime(2019, 5),
      time: const Duration(seconds: 200),
    )
    ..add(
      const MusicMatch(title: 'Halo', artists: ['Ida']),
      DateTime(2026, 5),
      time: const Duration(seconds: 200),
    )
    ..add(
      const MusicMatch(title: 'Sel', artists: ['Anouk']),
      DateTime(2026, 6),
      time: const Duration(seconds: 3),
    );

  setUp(() => directory = Directory.systemTemp.createTempSync('listening'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('what is played counts, what is skipped does not', () async {
    Listening listening = await open();
    final DateTime at = DateTime(2026, 12, 23);
    listening.heard(
      track('v1', 'Halo', 'Ida'),
      const Duration(seconds: 180),
      at: at,
    );
    listening.heard(
      track('v1', 'Halo', 'Ida'),
      const Duration(seconds: 12),
      at: at,
    );
    listening.heard(
      track('v1', 'Halo', 'Ida'),
      const Duration(seconds: 1),
      at: at,
    );
    // On repeat
    listening.heard(
      track('v2', 'Sel', 'Anouk'),
      const Duration(seconds: 810),
      at: at,
    );
    // Half of a very short one
    listening.heard(
      track('v3', 'Bref', 'Anouk', seconds: 20),
      const Duration(seconds: 15),
      at: at,
    );
    await listening.flush();
    listening = await open();
    expect(listening.of(track('x', 'Halo', 'Ida'))!.total(), Heard(1, 192));
    expect(listening.top().map((t) => t.title).toList(), [
      'Sel',
      'Halo',
      'Bref',
    ]);
    expect(listening.top().first.total(2026).plays, 4);
    expect(listening.topArtists().first.$1, 'Anouk');
    expect(listening.monthsOf(2026).last, Heard(6, 1017));
    expect(listening.top().first.toTrack().id, 'v2');
  });

  test('importing twice does not count twice', () async {
    Listening listening = await open();
    await listening.addForeign(Service.spotify, years());
    await listening.addForeign(Service.spotify, years());
    expect(listening.of(track('x', 'Halo', 'Ida'))!.total(), Heard(2, 400));
    // Another service does
    await listening.addForeign(Service.deezer, years());
    expect(listening.of(track('x', 'Halo', 'Ida'))!.total(2019), Heard(2, 400));
    listening = await open();
    expect(listening.of(track('x', 'Halo', 'Ida'))!.total(), Heard(4, 800));
    // A few minutes are not a year
    expect(listening.years, isEmpty);
    expect(listening.monthsOf(2019)[4], Heard(2, 400));
    // It can be played: it will be looked for
    final Track halo = listening.top().first.toTrack();
    expect(Waiting.owns(halo.id), true);
    listening.learn(
      const MusicMatch(title: 'Halo', artists: ['Ida']),
      track('v1', 'Halo', 'Ida'),
    );
    expect(listening.top().first.toTrack().id, 'v1');
  });

  test('from one phone to another, and back', () async {
    final Listening old = await open('old');
    final DateTime at = DateTime(2026, 12, 23);
    old.heard(track('v1', 'Halo', 'Ida'), const Duration(seconds: 200), at: at);
    await old.addForeign(Service.spotify, years());
    Map<String, dynamic> copy(Listening of) =>
        jsonDecode(jsonEncode(of.toJson())) as Map<String, dynamic>;

    Listening recent = await open('new');
    recent.heard(
      track('v1', 'Halo', 'Ida'),
      const Duration(seconds: 200),
      at: at,
    );
    await recent.merge(copy(old));
    await recent.merge(copy(old));
    expect(recent.of(track('x', 'Halo', 'Ida'))!.total(), Heard(4, 800));
    recent = await open('new');
    expect(recent.of(track('x', 'Halo', 'Ida'))!.total(), Heard(4, 800));
    await old.merge(copy(recent));
    expect(old.of(track('x', 'Halo', 'Ida'))!.total(), Heard(4, 800));
    await recent.clear();
    expect((await open('new')).isEmpty, true);
  });

  test('tastes', () async {
    final Listening listening = await open();
    final Listens listens = Listens();
    void play(String artist, int year, int times) {
      for (int i = 0; i < times; i++) {
        listens.add(
          MusicMatch(title: 'T$artist', artists: [artist]),
          DateTime(year, 1, 1 + i % 28),
        );
      }
    }

    play('Ida', 2026, 40);
    play('Anouk', 2020, 40);
    play('Olga', 2026, 1);
    await listening.addForeign(Service.spotify, listens);
    expect(listening.years, [2026, 2020]);
    final Tastes tastes = Tastes(
      played: listening.tracks,
      loved: [track('v', 'Port', 'Hublot')],
      now: DateTime(2026, 12),
    );
    expect(tastes.favoriteArtists(), ['Ida', 'Anouk', 'Hublot', 'Olga']);
    expect(tastes.ofArtist('ida'), 1);
    expect(tastes.ofArtist('Inconnu'), 0);
    expect(tastes.knows(track('x', 'TIda', 'Ida')), true);
    expect(tastes.knows(track('x', 'Port', 'Hublot')), true);
    expect(tastes.knows(track('x', 'Neuf', 'Ida')), false);
  });
}
