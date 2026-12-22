import 'dart:math';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/offline_mix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Track track(int id, String artist, [String? guest]) => Track(
        id: '$id',
        title: 'T$id',
        artists: [Artist(id: artist), if (guest != null) Artist(id: guest)],
      );
  final List<Track> pool = [
    for (int i = 0; i < 100; i++) track(i, 'a${i % 5}'),
  ];

  OfflineMix mix(int seed, {Set<String> loved = const {}, List<String>? history}) =>
      OfflineMix(
        isLoved: (t) => loved.contains(t.id),
        history: history ?? const [],
        random: Random(seed),
      );

  test('uses each track once and never repeats an artist', () {
    final List<Track> out = mix(1).build(pool);
    expect(out.map((t) => t.id).toSet().length, 100);
    int repeats = 0;
    for (int i = 1; i < 80; i++) {
      if (out[i].artists!.first.id == out[i - 1].artists!.first.id) repeats++;
    }
    expect(repeats, 0);
  });

  test('loved tracks come first more often, just heard ones later', () {
    double rank(Set<String> ids, OfflineMix Function(int) make) {
      double total = 0;
      for (int seed = 0; seed < 40; seed++) {
        final List<Track> out = make(seed).build(pool);
        for (int i = 0; i < out.length; i++) {
          if (ids.contains(out[i].id)) total += i;
        }
      }
      return total / 40 / ids.length;
    }

    final Set<String> some = {for (int i = 0; i < 20; i++) '$i'};
    final double normal = rank(some, mix);
    final double loved = rank(some, (s) => mix(s, loved: some));
    final double heard = rank(some, (s) => mix(s, history: some.toList()));
    expect(loved < normal - 8, true, reason: '$loved / $normal');
    expect(heard > normal + 15, true, reason: '$heard / $normal');
  });

  test('an artist mix starts from them and their friends', () {
    final List<Track> tracks = [
      ...pool,
      track(200, 'star', 'friend'),
      track(201, 'star'),
      track(202, 'friend'),
    ];
    final List<String?> ids = mix(3)
        .around(Artist(id: 'star'), tracks)
        .map((t) => t.id)
        .toList();
    expect(ids.toSet(), {'200', '201', '202'});
  });

  test('copes with nothing, and with a single artist', () {
    expect(mix(1).build([]), isEmpty);
    final List<Track> one = [for (int i = 0; i < 5; i++) track(i, 'solo')];
    expect(mix(1).build(one).length, 5);
  });
}
