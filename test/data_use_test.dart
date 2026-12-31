import 'dart:io';

import 'package:alchemy/utils/data_use.dart';
import 'package:flutter_test/flutter_test.dart';

const String cover = 'https://lh3.googleusercontent.com/abc=w1000-h1000-l90-rj';
String at(int size) =>
    'https://lh3.googleusercontent.com/abc=w$size-h$size-l90-rj';

void main() {
  bool isMobile = true;
  DataSaving chosen = DataSaving.balanced;
  DataUse make() =>
      DataUse(isMetered: () async => isMobile, chosen: () => chosen);
  setUp(() {
    isMobile = true;
    chosen = DataSaving.balanced;
  });

  test('Wi-Fi has no limit, whatever was chosen', () async {
    isMobile = false;
    for (chosen in DataSaving.values) {
      final DataUse use = make();
      expect(await use.check(), DataSaving.off);
      expect(use.ahead(), Ahead.start);
      expect(use.ahead(isNext: true), Ahead.start);
      expect(use.cover(cover), cover);
      expect(use.cover(cover, 500), at(500));
    }
  });

  test('each level goes less far than the one before', () async {
    final List<(Ahead, Ahead, String, String, String)> levels = [];
    for (chosen in DataSaving.values) {
      final DataUse use = make();
      expect(await use.check(), chosen);
      levels.add((
        use.ahead(isNext: true),
        use.ahead(),
        use.cover(cover),
        use.cover(cover, 500),
        use.cover(cover, 140),
      ));
    }
    expect(levels, [
      (Ahead.start, Ahead.start, at(1000), at(500), at(140)),
      (Ahead.start, Ahead.address, at(500), at(500), at(140)),
      (Ahead.address, Ahead.nothing, at(500), at(264), at(140)),
    ]);
  });

  test('a cover that is there is not asked for again in another size',
      () async {
    final DataUse use = make();
    isMobile = false;
    await use.check();
    expect(use.cover(cover, 1000), at(1000));
    isMobile = true;
    await use.check();
    expect(use.cover(cover, 1000), at(1000));
    // The player and the notification ask for the one that was shown
    expect(use.cover(cover), at(1000));
    // Smaller, it is another picture for the cache
    expect(use.cover(cover, 500), at(500));
  });

  test('the notification and the player ask for the same picture', () async {
    final DataUse use = make();
    await use.check();
    final String shown = use.cover(cover);
    expect(use.cover(shown), shown);
    expect(use.cover(cover, 1000), shown);
  });

  test('pictures with a single size are left alone', () async {
    chosen = DataSaving.most;
    final DataUse use = make();
    await use.check();
    const String feed = 'https://example.org/show.jpg';
    expect(use.cover(feed), feed);
    expect(use.cover(feed, 264), feed);
    expect(use.cover(''), '');
  });

  test('what is remembered does not grow for ever', () async {
    final DataUse use = make();
    for (int i = 0; i < 2000; i++) {
      use.cover('https://lh3.googleusercontent.com/$i=w1000-h1000');
    }
    expect(use.knownCovers, lessThanOrEqualTo(600));
  });

  test('nobody to tell: the last answer stays', () async {
    bool isBroken = false;
    final DataUse use = DataUse(
      isMetered: () async => isBroken ? throw const SocketException('') : true,
      chosen: () => DataSaving.most,
    );
    expect(use.level, DataSaving.off);
    expect(await use.check(), DataSaving.most);
    isBroken = true;
    expect(await use.check(), DataSaving.most);
  });

  test('what is announced goes down with the level', () {
    for (final bool isLow in [false, true]) {
      final List<int> sizes = [
        for (final DataSaving s in DataSaving.values)
          dataPerHour(s, isLow: isLow),
      ];
      expect(sizes, [...sizes]..sort((a, b) => b.compareTo(a)));
      // ignore: avoid_print
      print('  isLow $isLow: $sizes');
    }
  });
}
