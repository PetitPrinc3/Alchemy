import 'dart:io';

import 'package:alchemy/api/definitions.dart';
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

  test('those left unfinished can be shown, the last one first', () async {
    ShowEpisode episode(String id) => ShowEpisode(
      id: id,
      title: 'Episode $id',
      description: 'long ' * 1000,
      url: 'https://pod.example/$id.mp3',
      show: Show(id: 'pod_1', name: 'Grand Angle', feed: 'https://f'),
    );
    for (final String id in ['a', 'b', 'c']) {
      progress.save(id, const Duration(minutes: 5), hour,
          about: () => episode(id));
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
    progress.save('a', const Duration(minutes: 9), hour,
        about: () => throw StateError('already known'));
    progress.finish('b', hour);
    expect([for (final (e, _) in progress.started()) e.id], ['a', 'c']);

    // From before the app remembered what they are
    await Future<void>.delayed(const Duration(milliseconds: 3));
    progress.save('d', const Duration(minutes: 5), hour);
    expect(progress.started().length, 2);
    progress.describe(episode('d'), episode('d').show!);
    progress.describe(episode('never opened'), Show(id: 'pod_1'));
    await progress.flush();

    final EpisodeProgress next = open();
    await next.ready;
    expect([for (final (e, _) in next.started()) e.title],
        ['Episode d', 'Episode a', 'Episode c']);
    final (ShowEpisode first, Show show) = next.started().first;
    expect(show.name, 'Grand Angle');
    expect(first.url, 'https://pod.example/d.mp3');
    expect(first.description!.length < 1600, true);
    next.restart('d');
    expect(next.started().length, 2);
  });
}
