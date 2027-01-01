import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/service/lyrics_notice.dart';
import 'package:alchemy_surfaces/alchemy_surfaces.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';

const Duration _search = Duration(milliseconds: 600);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> sent;
  late List<String> asked;
  late Map<String, Lyrics> known;
  late BehaviorSubject<MediaItem?> items;
  late BehaviorSubject<PlaybackState> states;
  late LyricsNotice notice;

  MediaItem song(String id, {Map<String, dynamic>? extras}) => MediaItem(
      id: id,
      title: 'Song $id',
      artist: 'Someone',
      duration: const Duration(minutes: 3),
      extras: extras);

  Lyrics timed(List<(int, String)> lines) => Lyrics(syncedLyrics: [
        for (final (int seconds, String text) in lines)
          SynchronizedLyric(offset: Duration(seconds: seconds), text: text),
      ]);

  PlaybackState at(int seconds,
          {bool playing = true,
          AudioProcessingState step = AudioProcessingState.ready}) =>
      PlaybackState(
          playing: playing,
          processingState: step,
          updatePosition: Duration(seconds: seconds));

  /// What the notification shows, as short texts.
  List<String> calls() {
    final List<String> texts = [
      for (final MethodCall(:String method, :Object? arguments) in sent)
        if (method == 'setLyrics')
          arguments == null
              ? 'nothing'
              : (arguments as Map)['texts'] == null
                  ? '${arguments['title']} ...'
                  : '${arguments['title']} ${(arguments['texts'] as List).join('/')}'
        else
          '${(arguments as Map)['isPlaying'] == true ? arguments['isMoving'] == true ? 'plays' : 'loads' : 'pauses'}'
              ' at ${(arguments['position'] as int) ~/ 1000}',
    ];
    sent.clear();
    return texts;
  }

  setUp(() {
    sent = [];
    asked = [];
    known = {
      'a': timed([(1, 'one'), (4, 'two')]),
      'b': timed([(2, 'three'), (5, 'four')]),
      'plain': Lyrics(unsyncedLyrics: 'no time'),
    };
    items = BehaviorSubject.seeded(null);
    states = BehaviorSubject.seeded(PlaybackState());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('alchemy/surfaces'),
            (call) async {
      sent.add(call);
      return null;
    });
    notice = LyricsNotice(AlchemySurfaces(), lyricsOf: (track) async {
      asked.add(track.id!);
      return known[track.id];
    })
      ..follow(items, states)
      ..isOn = true;
  });

  Future<void> wait([Duration time = _search]) => Future<void>.delayed(time);

  test('shows the lines once they are there, with the place of the song',
      () async {
    items.add(song('a'));
    states.add(at(3));
    await wait();
    expect(calls(), ['Song a one/two', 'plays at 3']);
  });

  test('is only told about jumps', () async {
    items.add(song('a'));
    states.add(at(0));
    await wait();
    calls();
    final PlaybackState now = states.value;
    states.add(now.copyWith(bufferedPosition: const Duration(seconds: 9)));
    states.add(now.copyWith(updatePosition: now.position));
    expect(calls(), isEmpty);
    states.add(at(100));
    states.add(at(100, step: AudioProcessingState.buffering));
    states.add(at(100, playing: false));
    states.add(at(100, playing: false));
    await wait(Duration.zero);
    expect(calls(), ['plays at 100', 'loads at 100', 'pauses at 100']);
  });

  test('the words of the last song go at once', () async {
    items.add(song('a'));
    states.add(at(3));
    await wait();
    calls();
    items.add(song('b'));
    states.add(at(0));
    await wait(Duration.zero);
    expect(calls(), ['Song b ...', 'plays at 3', 'plays at 0']);
    await wait();
    expect(calls(), ['Song b three/four', 'plays at 0']);
    items.add(song('plain'));
    await wait();
    expect(calls().last, 'nothing');
  });

  test('nothing for a podcast, a blind test, or words without time', () async {
    states.add(at(0));
    for (final MediaItem item in [
      song('0'),
      song('a', extras: {'showUrl': 'https://example.com'}),
      song('plain'),
      song('unknown'),
    ]) {
      items.add(item);
      await wait();
    }
    expect(calls(), isEmpty);
    expect(asked, ['plain', 'unknown']);
  });

  test('skipped tracks are not looked for', () async {
    for (final String id in ['b', 'plain', 'a']) {
      items.add(song(id));
      await wait(const Duration(milliseconds: 50));
    }
    await wait();
    expect(asked, ['a']);
  });

  test('turned off and on while it plays', () async {
    items.add(song('a'));
    states.add(at(3));
    await wait();
    calls();
    notice.isOn = false;
    states.add(at(50));
    await wait();
    expect(calls(), ['nothing']);
    notice.isOn = true;
    await wait();
    expect(calls().first, 'Song a one/two');
  });
}
