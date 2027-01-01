import 'package:alchemy/service/decks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'android_players.dart';

/// The queue, between the app and the player of Android. Both have their own idea
/// of it: these tests make sure that they agree.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AndroidPlayers android;
  late Decks decks;
  final List<List<int>> sessions = [];

  Deck deck() => decks.current;
  AudioPlayer player() => decks.current.player;

  /// What Android has, for the one that has the queue
  AndroidPlayer real() => android.open
      .firstWhere((p) => p.session == player().androidAudioSessionId);

  List<AudioSource> queue(String names) => [
        for (final String name in names.split(' '))
          AudioSource.uri(Uri.parse('http://127.0.0.1/$name'), tag: name),
      ];

  /// The queue as the app shows it
  List<Object?> shown() =>
      [for (final source in player().sequenceState.effectiveSequence) source.tag];
  Object? playing() => player().sequenceState.currentSource?.tag;

  Future<void> until(bool Function() isDone) async {
    for (int i = 0; i < 300 && !isDone(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(isDone(), true);
  }

  Future<void> finish() async {
    real().finish();
    await until(() => player().processingState == ProcessingState.ready);
  }

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (call) async => null);
    JustAudioPlatform.instance = android = AndroidPlayers();
    sessions.clear();
    decks = Decks(AudioPlayer.new, onSessions: sessions.add);
  });
  tearDown(() => decks.dispose());

  test('reads the track that was asked for, and no other', () async {
    expect(await deck().load(queue('a b c d e'), index: 3), true);
    expect(android.read, ['d']);
    expect(playing(), 'd');
    // Another one, while it plays
    player().play().ignore();
    expect(await deck().load(queue('f g h'), index: 1), true);
    expect(android.read, ['d', 'g']);
    expect(playing(), 'g');
    expect(real().tracks, ['f', 'g', 'h']);
    expect(real().isHeard, true);
  });

  test('goes on in the random order that is on the screen', () async {
    await deck().load(queue('a b c d e f g h'), index: 2);
    await player().setShuffleModeEnabled(true);
    for (int i = 0; i < 5; i++) {
      await deck().shuffle();
      expect(shown().first, playing());
      expect(real().tracks, shown());
    }
    final List<Object?> order = shown();
    for (final Object? next in order.skip(1)) {
      await finish();
      expect(playing(), next);
    }
  });

  test('follows a track that is moved in the random order', () async {
    await deck().load(queue('a b c d e f'));
    await player().setShuffleModeEnabled(true);
    await deck().shuffle();
    final List<Object?> before = shown();
    await deck().moveInOrder(4, 1);
    expect(shown(), [
      before[0],
      before[4],
      ...before.sublist(1, 4),
      before[5],
    ]);
    expect(real().tracks, shown());
    await finish();
    expect(playing(), before[4]);
  });

  test('keeps its random order when it stops, then plays again', () async {
    await deck().load(queue('a b c d e f g h'));
    await player().setShuffleModeEnabled(true);
    await deck().shuffle();
    final List<Object?> before = shown();
    await player().stop();
    expect(shown(), before);
    player().play().ignore();
    await until(() => android.open.isNotEmpty && real().isHeard);
    expect(shown(), before);
    expect(real().tracks, before);
  });

  test('follows what is added, moved and removed', () async {
    await deck().load(queue('a b c d'), index: 1);
    await player().addAudioSources(queue('e f'));
    await player().insertAudioSource(2, queue('g').single);
    await player().moveAudioSource(0, 5);
    await player().removeAudioSourceAt(2);
    expect(shown(), ['b', 'g', 'd', 'e', 'a', 'f']);
    expect(real().tracks, shown());
    expect(playing(), 'b');
    expect(android.read, ['b']);
    await finish();
    expect(playing(), 'g');
  });

  test('takes the last queue that was asked for', () async {
    final Future<bool> first = deck().load(queue('a b c'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final Future<bool> last = deck().load(queue('d e f'), index: 2);
    expect(await first, false);
    expect(await last, true);
    expect(playing(), 'f');
    expect(real().tracks, ['d', 'e', 'f']);
  });

  test('does not wait for a track that is no longer wanted', () async {
    android.readTime = const Duration(milliseconds: 400);
    final Stopwatch time = Stopwatch()..start();
    // The app opens, with the queue of the last time...
    final Future<bool> first = deck().load(queue('a b c'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // ...and something else is chosen at once
    expect(await deck().load(queue('d e f'), isPlayed: true), true);
    expect(time.elapsedMilliseconds, lessThan(700));
    expect(await first, false);
    expect(playing(), 'd');
    await until(() => real().isHeard);
  });

  test('plays the last of two queues asked for at the same moment', () async {
    final Future<bool> first = deck().load(queue('a b c'), isPlayed: true);
    final Future<bool> last =
        deck().load(queue('d e f'), index: 1, isPlayed: true);
    expect(await first, false);
    expect(await last, true);
    await until(() => real().isHeard);
    expect(playing(), 'e');
    expect(android.read, ['e']);
  });

  test('says when a track cannot be read', () async {
    android.broken.add('b');
    final List<Object> errors = [];
    player().errorStream.listen(errors.add);
    expect(await deck().load(queue('a b c'), index: 1), false);
    await until(() => errors.isNotEmpty);
    // The next attempt is not lost
    expect(await deck().load(queue('a b c'), index: 2), true);
    expect(playing(), 'c');
  });

  test('empties the queue', () async {
    await deck().load(queue('a b c'));
    expect(await deck().load(const []), false);
    expect(shown(), isEmpty);
    expect(real().tracks, isEmpty);
  });

  test('fades into the next track, in the same order', () async {
    await deck().load(queue('a b c d e'));
    await player().setShuffleModeEnabled(true);
    await deck().shuffle();
    player().play().ignore();
    await until(() => real().isHeard);
    final List<Object?> order = shown();
    final AndroidPlayer former = real();

    expect(await decks.prepare(player().nextIndex!, level: 0.5), true);
    expect(decks.isPreparing(player().nextIndex!), true);
    expect(android.open.length, 2);
    expect(android.read.last, order[1]);
    expect(playing(), order[0]); // Nothing is seen before the fade

    expect(await decks.cross(const Duration(milliseconds: 200)), true);
    expect(playing(), order[1]);
    expect(shown(), order);
    expect(real().tracks, order);
    expect(decks.isFading, true);
    expect(sessions.last.length, 2);
    await until(() => former.volume < 0.6 && real().volume > 0.2);
    await until(() => !decks.isFading);
    await until(() => android.open.length == 1);
    expect(real().volume, 0.5);
    expect(real().isHeard, true);
    await finish();
    expect(playing(), order[2]);
  });

  test('does not fade into what is no longer next', () async {
    await deck().load(queue('a b c'));
    player().play().ignore();
    await until(() => real().isHeard);
    expect(await decks.prepare(1, level: 1), true);
    await player().insertAudioSource(1, queue('d').single);
    expect(decks.isPreparing(1), false);
    expect(await decks.cross(const Duration(milliseconds: 50)), false);
    expect(playing(), 'a');
    await finish();
    expect(playing(), 'd');
  });

  test('goes on without a fade if the next track is not ready', () async {
    await deck().load(queue('a b c'));
    player().play().ignore();
    await until(() => real().isHeard);
    android.broken.add('b');
    expect(await decks.prepare(1, level: 1), false);
    expect(await decks.cross(const Duration(milliseconds: 50)), false);
    expect(playing(), 'a');
    expect(real().isHeard, true);
  });
}
