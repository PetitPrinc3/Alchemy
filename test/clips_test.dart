import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/clips.dart';
import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/page_cache.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/api/waiting.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

Track song(String id, String title, [String artist = 'Ida']) => Track(
  id: id,
  title: title,
  artists: [Artist(id: 'UC1', name: artist)],
  image: ImageDetails(fullUrl: 'https://lh3.googleusercontent.com/$id=w1000-h1000'),
);

Track clip(String id, String title, [String artist = 'Ida']) => Track(
  id: id,
  title: title,
  artists: [Artist(id: 'UC1', name: artist)],
  duration: const Duration(minutes: 4),
  image: ImageDetails(fullUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg'),
);

void main() {
  List<String?> ids(Iterable<Track> tracks) => [for (final t in tracks) t.id];

  test('a clip is known by its picture', () {
    expect(isClip(clip('a', 'Sel')), true);
    expect(isClip(song('a', 'Sel')), false);
    expect(isClip(Track(id: 'a', title: 'Sel')), false);
    expect(isClip(Waiting.clip(clip('a', 'Sel'))), false);
  });

  test('songs rather than clips', () {
    final List<Track> tracks = [
      clip('v1', 'Ida - Sel (Official Video)'),
      song('s1', 'Sel'),
      clip('v2', 'Port (Clip officiel)'),
      clip('v3', 'Port (Lyrics)'),
      song('s2', 'Halo'),
    ];
    expect(ids(preferSongs(tracks)), ['s1', 'find_c_v2', 's2']);
    expect(ids(preferSongs(tracks, enough: 2)), ['s1', 's2']);
    // Twice is the same as once
    expect(ids(preferSongs(preferSongs(tracks))), ['s1', 'find_c_v2', 's2']);
    // A playlist keeps all of its tracks
    expect(ids(asSongs(tracks)),
        ['find_c_v1', 's1', 'find_c_v2', 'find_c_v3', 's2']);
    expect(songAmong(tracks, tracks.first)?.id, 's1');
    expect(songAmong(tracks, tracks[2]), null);
  });

  test('a clip becomes its song, or stays what it is', () async {
    final List<Object> found = [];
    Object? failure;
    final Waiting waiting = Waiting(
      search: (kind, wanted) async {
        if (failure != null) throw failure;
        final Track video = wanted.item! as Track;
        return video.id == 'v1' ? song('s1', 'Sel') : video;
      },
      onFound: (kind, wanted, item) => found.add(wanted.item!),
    );
    final Track one = Waiting.clip(clip('v1', 'Sel (Clip)'));
    final Track two = Waiting.clip(clip('v2', 'Port (Clip)'));
    expect(Waiting.owns(one.id), true);
    expect(Waiting.isClip(one.id), true);
    expect(Waiting.isClip('find_v_v1'), false);
    expect(Waiting.kindOf(one.id!), LibraryKind.tracks);
    // The server of the app takes nothing else
    expect(RegExp(r'^[\w.=-]+$').hasMatch(one.id!), true);

    failure = const SocketException('no network');
    Object? thrown;
    try {
      await waiting.findTrack(two);
    } catch (e) {
      thrown = e;
    }
    expect(thrown is SocketException, true);
    failure = null;
    expect((await waiting.findTrack(one))?.id, 's1');
    expect((await waiting.findTrack(two))?.id, 'v2');
    expect(waiting.now(one).id, 's1');
    expect(waiting.isMissing(two.id), false);
    expect(ids(found.cast<Track>()), ['v1', 'v2']);

    // As it comes back from a saved page, or from its id alone
    final Track saved = Track.fromJson(
        jsonDecode(jsonEncode(Waiting.clip(clip('v3', 'Halo'))))
            as Map<String, dynamic>);
    expect((await waiting.findTrack(saved))?.id, 'v3');
    expect(Waiting.videoOf(one).id, 'v1');
    expect(Waiting.videoOf(song('s9', 'Halo')).id, 's9');
  });

  group('on this device', () {
    late Directory directory;
    setUp(() => directory = Directory.systemTemp.createTempSync('clips'));
    tearDown(() => directory.deleteSync(recursive: true));

    test('songs of clips are remembered', () async {
      PageCache cache() => PageCache(directory: () async => directory);
      final ClipSongs songs = ClipSongs(cache())
        ..remember('v1', song('s1', 'Sel'))
        ..remember('v2', null);
      expect(songs.knows('v1'), true);
      expect(songs.knows('v3'), false);
      await Future<void>.delayed(const Duration(milliseconds: 5300));
      final ClipSongs again = ClipSongs(cache());
      await again.open();
      expect(again['v1']?.id, 's1');
      expect(again['v1']?.image?.full, contains('lh3.'));
      expect((again.knows('v2'), again['v2']), (true, null));
    });

    test('the library never keeps one that waits', () async {
      final UserLibrary library = UserLibrary();
      await library.open(JsonFile('${directory.path}/library.json'));
      final Track waitingClip = Waiting.clip(clip('v1', 'Sel'));
      await library.setLoved(LibraryKind.tracks, waitingClip, true);
      final String list = await library.createPlaylist('Route', [waitingClip]);
      expect(ids(library.lovedTracks), ['v1']);
      expect(ids(library.playlist(list)!.tracks!), ['v1']);
    });
  });
}
