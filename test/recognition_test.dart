import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/recognition.dart';
import 'package:alchemy/api/track_finder.dart';
import 'package:alchemy/utils/service_keys.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

/// As in the documentation of ACRCloud.
String _answer(String songs) =>
    '{"status":{"msg":"Success","version":"1.0","code":0},'
    '"metadata":{"timestamp_utc":"2020-01-19 02:58:28",$songs}}';

const String _hello = '{"acrid":"6049f11da7095e8bb8266871d4a70873",'
    '"title":"Hello","artists":[{"name":"Adele","langs":[]}],'
    '"album":{"name":"Hello"},"duration_ms":295000,"score":100,'
    '"external_ids":{"isrc":"GBBKS1500214"},'
    '"external_metadata":{"youtube":{"vid":"YQHsXMglC9A"},'
    '"deezer":{"track":{"id":"110265034"}}}}';

String _failure(int code) =>
    '{"status":{"code":$code, "msg":"why", "version":"0.1"}}';

/// A catalogue with these songs, searched as the real one is.
Future<Track?> _find(
  List<HeardSong> songs,
  List<(String id, String title, String artist, int seconds)> catalogue, {
  List<String>? asked,
}) =>
    findHeard(
      songs,
      find: TrackFinder(
        tracks: (query) async {
          asked?.add(query);
          return [
            for (final (String id, String title, String artist, int s)
                in catalogue)
              MusicMatch(
                id: id,
                title: title,
                artists: [artist],
                duration: Duration(seconds: s),
                item: Track(id: id, title: title),
              ),
          ];
        },
        albums: (_) async => const [],
      ).findTrack,
      load: (video) async => Track(id: video, title: 'video'),
    );

HeardSong _heard(String title, String artist, {int? seconds, String? video}) =>
    HeardSong(
      MusicMatch(
        title: title,
        artists: [artist],
        duration: seconds == null ? null : Duration(seconds: seconds),
      ),
      video: video,
    );

void main() {
  test('reads the songs of an answer', () {
    final Recognition answer = Recognition.read(_answer('"music":[$_hello]'));
    final HeardSong song = (answer as Recognized).songs.single;
    expect(song.title, 'Hello');
    expect(song.artists, 'Adele');
    expect(song.match.duration, const Duration(milliseconds: 295000));
    expect(song.video, 'YQHsXMglC9A');
  });

  test('reads a hummed tune, and lengths written as texts', () {
    final Recognition answer = Recognition.read(_answer(
        '"humming":[{"title":"Hey Jude","duration_ms":"431000",'
        '"artists":[{"name":"The Beatles"}],"score":0.81}]'));
    final HeardSong song = (answer as Recognized).songs.single;
    expect(song.title, 'Hey Jude');
    expect(song.match.duration, const Duration(seconds: 431));
    expect(song.video, null);
  });

  test('keeps the title when the rest has another form', () {
    final Recognition answer = Recognition.read(_answer(
        '"music":[{"title":"Hello","artists":null,"external_metadata":'
        '{"youtube":[{"vid":"YQHsXMglC9A"}]}},{"title":" "},7]'));
    final HeardSong song = (answer as Recognized).songs.single;
    expect(song.artists, '');
    expect(song.video, 'YQHsXMglC9A');
  });

  test('a refusal is not a song that nobody knows', () {
    expect(Recognition.read(_failure(1001)) is NothingRecognized, true);
    expect(Recognition.read(_answer('"music":[]')) is NothingRecognized, true);
    for (final (int code, RecognitionProblem problem) in [
      (3001, RecognitionProblem.key),
      (3014, RecognitionProblem.key),
      (3003, RecognitionProblem.limit),
      (3015, RecognitionProblem.limit),
      (3000, RecognitionProblem.service),
      (2005, RecognitionProblem.service),
      (2000, RecognitionProblem.microphone),
      (2004, RecognitionProblem.silence),
      (4242, RecognitionProblem.other),
    ]) {
      final RecognitionFailure failure =
          Recognition.read(_failure(code)) as RecognitionFailure;
      expect(failure.problem, problem, reason: '$code');
      expect(failure.code, code);
      expect(failure.details, 'why');
    }
    for (final String? broken in [null, '', '<html>', '[]', '{}']) {
      expect(
          (Recognition.read(broken) as RecognitionFailure).problem,
          RecognitionProblem.other,
          reason: '$broken');
    }
  });

  test('finds the very recording first', () async {
    final Track? track = await _find([
      _heard('Hello', 'Adele', seconds: 295),
    ], [
      ('live', 'Hello (Live)', 'Adele', 300),
      ('song', 'Hello', 'Adele', 296),
    ]);
    expect(track?.id, 'song');
  });

  test('a radio edit leads to the song', () async {
    final Track? track = await _find([
      _heard('Get Lucky (Radio Edit) [feat. Pharrell Williams]', 'Daft Punk',
          seconds: 248),
    ], [
      ('album', 'Get Lucky (feat. Pharrell Williams)', 'Daft Punk', 369),
    ]);
    expect(track?.id, 'album');
  });

  test('then the video, then the other songs', () async {
    expect(
        (await _find([_heard('Hello', 'Adele', video: 'YQHsXMglC9A')], []))?.id,
        'YQHsXMglC9A');
    expect(
        (await _find([
          _heard('Hallo', 'Someone'),
          _heard('Hello', 'Adele'),
        ], [
          ('song', 'Hello', 'Adele', 296),
        ]))
            ?.id,
        'song');
    expect(await _find([_heard('Hello', 'Adele')], []), null);
  });

  test('a search that fails is not a song that is missing', () async {
    Object? error;
    try {
      await findHeard(
        [_heard('Hello', 'Adele')],
        find: (_) async => throw StateError('offline'),
        load: (_) async => throw StateError('offline'),
      );
    } catch (e) {
      error = e;
    }
    expect(error is StateError, true);
  });

  test('keys are read as they are pasted', () {
    ServiceKey.typed = {
      'acrcloudHost': ' https://identify-eu-west-1.acrcloud.com/v1/identify ',
      'acrcloudSongApiKey': "'abc123'",
      'acrcloudSongApiSecret': '"a/b+c="',
    };
    expect(ServiceKey.acrcloudHost.value, 'identify-eu-west-1.acrcloud.com');
    expect(ServiceKey.acrcloudSongApiKey.value, 'abc123');
    expect(ServiceKey.acrcloudSongApiSecret.value, 'a/b+c=');
    ServiceKey.typed = {};
  });
}
