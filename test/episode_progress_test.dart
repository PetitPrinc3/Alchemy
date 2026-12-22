import 'dart:io';

import 'package:alchemy/api/episode_progress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late EpisodeProgress progress;
  const Duration hour = Duration(hours: 1);

  EpisodeProgress open() =>
      EpisodeProgress(path: () async => '${directory.path}/episodes.json');

  setUp(() {
    directory = Directory.systemTemp.createTempSync('episodes');
    progress = open();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('an episode goes on from where it was, after the app is closed',
      () async {
    progress.save('a', const Duration(minutes: 24, seconds: 7), hour);
    await progress.flush();

    final EpisodeProgress next = open();
    await next.ready;
    expect(next.startOf('a'), const Duration(minutes: 24, seconds: 7));
    expect(next.of('a')!.left, const Duration(minutes: 35, seconds: 53));
    expect(next.startOf('b'), Duration.zero);
  });

  test('each episode has its own position', () async {
    progress.save('a', const Duration(minutes: 5), hour);
    progress.save('b', const Duration(minutes: 40), hour);
    expect(progress.startOf('a'), const Duration(minutes: 5));
    expect(progress.startOf('b'), const Duration(minutes: 40));
  });

  test('the player passing by the beginning does not lose the position', () {
    progress.save('a', const Duration(minutes: 5), hour);
    progress.save('a', Duration.zero, hour);
    progress.save('a', const Duration(seconds: 4), hour);
    expect(progress.startOf('a'), const Duration(minutes: 5));
  });

  test('going back to the beginning on purpose does', () async {
    progress.save('a', const Duration(minutes: 5), hour);
    progress.restart('a');
    await progress.flush();
    final EpisodeProgress next = open();
    await next.ready;
    expect(next.startOf('a'), Duration.zero);
    expect(next.of('a') == null, isTrue);
  });

  test('a finished episode starts again from its beginning', () {
    progress.save('a', const Duration(minutes: 59, seconds: 45), hour);
    expect(progress.of('a')!.isDone, isTrue);
    expect(progress.startOf('a'), Duration.zero);
    // Listened to again
    progress.save('a', const Duration(minutes: 3), hour);
    expect(progress.of('a')!.isDone, isFalse);
    expect(progress.startOf('a'), const Duration(minutes: 3));
  });

  test('a short episode is not over 30 seconds before its end', () {
    const Duration length = Duration(minutes: 2);
    progress.save('a', const Duration(minutes: 1, seconds: 40), length);
    expect(progress.of('a')!.isDone, isFalse);
    progress.save('a', const Duration(minutes: 1, seconds: 56), length);
    expect(progress.of('a')!.isDone, isTrue);
  });

  test('without a known length, the position is kept', () {
    progress.save('a', const Duration(minutes: 5), null);
    expect(progress.startOf('a'), const Duration(minutes: 5));
    expect(progress.of('a')!.fraction == null, isTrue);
  });

  test('goes on with the last one left unfinished', () async {
    progress.save('a', const Duration(minutes: 5), hour);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    progress.save('b', const Duration(minutes: 5), hour);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    progress.finish('c', hour);
    expect(progress.lastUnfinished(['a', 'b', 'c', 'd']), 'b');
    expect(progress.lastUnfinished(['c', 'd']) == null, isTrue);
  });

  test('what plays before the file is read is not lost', () async {
    progress.save('a', const Duration(minutes: 5), hour);
    progress.save('b', const Duration(minutes: 6), hour);
    await progress.flush();
    final EpisodeProgress next = open();
    next.save('a', const Duration(minutes: 30), hour);
    await next.flush();
    final EpisodeProgress last = open();
    await last.ready;
    expect(last.startOf('a'), const Duration(minutes: 30));
    expect(last.startOf('b'), const Duration(minutes: 6));
  });

  test('forgets everything with the account', () async {
    progress.save('a', const Duration(minutes: 5), hour);
    await progress.flush();
    await progress.clear();
    final EpisodeProgress next = open();
    await next.ready;
    expect(next.startOf('a'), Duration.zero);
  });
}
