import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/episode_progress.dart';
import 'package:alchemy/api/library_sync.dart';
import 'package:alchemy/api/listening.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/api/web_dav.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dav_server.dart';

late Directory directory;

/// A phone with Alchemy.
class _Phone {
  _Phone(this.name, this.server);

  final String name;
  final DavServer server;
  late UserLibrary library;
  late Listening listening;
  late EpisodeProgress episodes;
  late LibrarySync sync;
  Map<String, int> scores = {};

  JsonFile file(String what) => JsonFile('${directory.path}/$name-$what.json');

  /// Opens the app, or opens it again.
  Future<void> start() async {
    _isOpen = true;
    library = UserLibrary();
    await library.open(file('library'));
    listening = Listening();
    await listening.open(file('mine'), file('others'));
    episodes = EpisodeProgress(
        path: () async => '${directory.path}/$name-episodes.json');
    await episodes.ready;
    sync = LibrarySync(
      library: library,
      listening: listening,
      episodes: episodes,
      scores: () => scores,
      saveScores: (value) async => scores = value,
      client: server.client,
      device: () async => name,
    );
    await sync.open(file('sync'), file('base'));
  }

  bool _isOpen = false;

  Future<void> join() async {
    if (!_isOpen) await start();
    await sync.connect(
        'cloud.example.com', DavServer.user, DavServer.password);
    expect(await sync.sync(isAsked: true), true);
  }

  Future<void> love(String id) =>
      library.setLoved(LibraryKind.tracks, track(id), true);
  Future<void> unlove(String id) =>
      library.setLoved(LibraryKind.tracks, track(id), false);

  /// Latest first.
  String get loved => library.lovedTracks.map((t) => t.id).join(' ');
  String get lists => [
        for (final Playlist list in library.playlists)
          '${list.title}: ${list.tracks!.map((t) => t.id).join(' ')}',
      ].join(', ');
  String get all => jsonEncode(library.toJson());
}

Track track(String id) => Track(
      id: id,
      title: 'Song $id',
      duration: const Duration(minutes: 3),
      artists: [Artist(id: 'UC_$id', name: 'Someone $id')],
    );

Map<String, dynamic> imported(String id, {String? from}) => {
      ...UserLibrary.plainTrack(track(id)),
      if (from != null) 'from': from,
    };

void main() {
  late DavServer server;
  late _Phone a;
  late _Phone b;

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('sync');
    server = DavServer();
    a = _Phone('a', server);
    b = _Phone('b', server);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> syncBoth() async {
    expect(await a.sync.sync(), true);
    expect(await b.sync.sync(), true);
    expect(await a.sync.sync(), true);
  }

  test('the first time, nothing is lost', () async {
    await a.start();
    await a.love('1');
    await a.love('2');
    await a.library.createPlaylist('Road', [track('3')]);
    await a.join();
    await b.start();
    await b.love('9');
    await b.love('2');
    await b.join();
    await syncBoth();
    expect(b.loved.split(' ').toSet(), {'1', '2', '9'});
    expect(a.all, b.all);
    expect(b.lists, 'Road: 3');
  });

  test('what is added or removed on one is on the other', () async {
    await a.join();
    for (final String id in ['1', '2', '3', '4']) {
      await a.love(id);
    }
    final String road =
        await a.library.createPlaylist('Road', [track('1'), track('2')]);
    final String sea = await a.library.createPlaylist('Sea', [track('5')]);
    await a.sync.sync();
    await b.join();
    expect(b.loved, '4 3 2 1');

    await a.unlove('2');
    await a.love('5');
    await a.library.addToPlaylist(road, [track('7')]);
    await a.library.removeFromPlaylist(road, '1');
    await b.unlove('3');
    await b.love('6');
    await b.library.addToPlaylist(road, [track('8')]);
    await b.library.renamePlaylist(road, 'Long road');
    await b.library.deletePlaylist(sea);
    await syncBoth();
    expect(a.loved, '6 5 4 1');
    expect(a.lists, 'Long road: 2 8 7');
    expect(a.all, b.all);
  });

  test('a phone that was away for long does not bring back what was removed',
      () async {
    await a.join();
    await a.love('1');
    await a.love('2');
    await a.sync.sync();
    await b.join();
    for (int i = 0; i < 40; i++) {
      await a.love('new$i');
      await a.sync.sync();
      await a.unlove('new$i');
      await a.sync.sync();
    }
    await a.unlove('1');
    await a.sync.sync();
    await b.love('3');
    await syncBoth();
    expect(a.loved, '3 2');
    expect(b.loved, '3 2');
  });

  test('a playlist removed here, but changed there, stays', () async {
    await a.join();
    final String road = await a.library.createPlaylist('Road', [track('1')]);
    final String sea = await a.library.createPlaylist('Sea', [track('1')]);
    await a.sync.sync();
    await b.join();
    await a.library.deletePlaylist(road);
    await a.library.addToPlaylist(sea, [track('2')]);
    await b.library.addToPlaylist(road, [track('3')]);
    await b.library.deletePlaylist(sea);
    await syncBoth();
    expect(a.lists.split(', ').toSet(), {'Road: 1 3', 'Sea: 1 2'});
    expect(a.all, b.all);
  });

  test('nothing is sent when nothing changed', () async {
    await a.join();
    await a.love('1');
    await syncOf(a);
    await b.join();
    await syncBoth();
    final (int written, int sent) = (server.written, server.sent);
    await syncBoth();
    await a.start();
    await syncBoth();
    expect((server.written, server.sent), (written, sent));
  });

  test('both write at the same time', () async {
    for (final bool hasTags in [true, false]) {
      server = DavServer(hasTags: hasTags);
      a = _Phone('a$hasTags', server);
      b = _Phone('b$hasTags', server);
      await a.join();
      await a.love('1');
      await a.sync.sync();
      await b.join();
      await a.love('2');
      await b.love('3');
      server.onWrite = () async {
        await b.sync.sync();
      };
      expect(await a.sync.sync(), true);
      await syncBoth();
      await syncBoth();
      expect(a.loved.split(' ').toSet(), {'1', '2', '3'});
      expect(a.all, b.all);
    }
  });

  test('a server whose tags always change', () async {
    await a.join();
    server.isStubborn = true;
    await a.love('1');
    expect(await a.sync.sync(), true);
    await a.love('2');
    expect(await a.sync.sync(), true);
    server.isStubborn = false;
    await b.join();
    expect(b.loved, '2 1');
  });

  test('an older file put back on the server, or none, removes nothing',
      () async {
    await a.join();
    await a.love('1');
    await a.sync.sync();
    final Map<String, List<int>> old = Map.of(server.files);
    await a.love('2');
    await a.sync.sync();
    server.files.addAll(old);
    server.isStubborn = false;
    // Its tag is another one too
    await b.join();
    await syncBoth();
    expect(a.loved.split(' ').toSet(), {'1', '2'});
    server.files.clear();
    server.folders.clear();
    await syncBoth();
    expect(a.loved.split(' ').toSet(), {'1', '2'});
    for (final String name in server.files.keys.toList()) {
      server.files[name] = [1, 2, 3];
    }
    await a.start();
    expect(await a.sync.sync(isAsked: true), true);
    expect(a.loved.split(' ').toSet(), {'1', '2'});
  });

  test('many removals wait for the user', () async {
    await a.join();
    for (int i = 0; i < 60; i++) {
      await a.love('$i');
    }
    await a.sync.sync();
    await b.join();
    for (int i = 0; i < 40; i++) {
      await a.unlove('$i');
    }
    expect(await a.sync.sync(), false);
    expect(a.sync.removals, (count: 40, isHere: true));
    expect(await a.sync.settle(isWanted: true), true);
    expect(a.library.count(LibraryKind.tracks), 20);
    expect(await b.sync.sync(), false);
    expect(b.sync.removals, (count: 40, isHere: false));
    expect(b.library.count(LibraryKind.tracks), 60);
    // Not wanted: all of it comes back, everywhere
    expect(await b.sync.settle(isWanted: false), true);
    await syncBoth();
    expect(a.library.count(LibraryKind.tracks), 60);
    expect(a.all, b.all);
  });

  test('a library that could not be read does not empty the others', () async {
    await a.join();
    for (int i = 0; i < 6; i++) {
      await a.love('$i');
    }
    await a.sync.sync();
    await a.library.replaceAll({});
    expect(await a.sync.sync(), false);
    expect(a.sync.removals, (count: 6, isHere: true));
    expect(await a.sync.settle(isWanted: false), true);
    expect(a.loved, '5 4 3 2 1 0');
  });

  test('an import found on each phone in its turn is the same track', () async {
    Map<String, dynamic> file() => {
          'tracks': [
            for (int i = 0; i < 4; i++) {...imported('find_t_$i')},
          ],
          'ownPlaylists': [
            {
              'id': 'my_list_${identityHashCode(Object())}',
              'title': 'Road',
              'created': 5,
              'source': 'deezer:Road:1',
              'tracks': [imported('find_t_1'), imported('find_t_9')],
            },
          ],
        };
    await a.start();
    await a.library.replaceAll(file());
    await b.start();
    await b.library.replaceAll(file());
    await a.join();
    await b.join();
    expect(b.lists, 'Road: find_t_1 find_t_9');
    await a.library.replace(LibraryKind.tracks, 'find_t_1', track('one'));
    await b.library.replace(LibraryKind.tracks, 'find_t_1', track('uno'));
    await b.library.replace(LibraryKind.tracks, 'find_t_2', track('two'));
    await b.unlove('find_t_3');
    await syncBoth();
    await syncBoth();
    expect(a.all, b.all);
    expect(a.library.count(LibraryKind.tracks), 3);
    expect(a.loved.startsWith('find_t_0 '), true);
    expect(a.loved.endsWith(' two'), true);
    expect(a.library.playlists.single.tracks!.length, 2);
  });

  test('the files of a phone stay on it, where they are', () async {
    await a.join();
    final String road = await a.library
        .createPlaylist('Road', [track('1'), track('phone_7'), track('2')]);
    await a.love('phone_8');
    await a.love('3');
    await a.sync.sync();
    await b.join();
    expect(b.lists, 'Road: 1 2');
    expect(b.loved, '3');
    await b.library.addToPlaylist(road, [track('4')]);
    await b.love('5');
    await syncBoth();
    expect(a.lists, 'Road: 1 phone_7 2 4');
    expect(a.loved, '5 3 phone_8');
    final int written = server.written;
    await syncBoth();
    expect(server.written, written);
  });

  test('podcasts, scores and history', () async {
    await a.start();
    a.scores = {'x': 5, 'y': 9};
    a.listening.heard(track('1'), const Duration(minutes: 3));
    a.episodes.save('pod_1', const Duration(minutes: 5), null);
    await a.join();
    await b.start();
    b.scores = {'x': 7};
    b.listening.heard(track('1'), const Duration(minutes: 6));
    b.listening.heard(track('2'), const Duration(minutes: 3));
    await b.join();
    expect(await a.sync.sync(isAsked: true), true);
    expect(a.scores, {'x': 7, 'y': 9});
    expect(a.listening.of(track('1'))!.total().plays, 3);
    expect(b.listening.of(track('1'))!.total().plays, 3);
    expect(b.episodes.startOf('pod_1'), const Duration(minutes: 5));

    await Future<void>.delayed(const Duration(milliseconds: 5));
    b.episodes.save('pod_1', const Duration(minutes: 9), null);
    await syncBoth();
    expect(a.episodes.startOf('pod_1'), const Duration(minutes: 9));
    a.episodes.restart('pod_1');
    await syncBoth();
    expect(b.episodes.of('pod_1'), null);

    // Erased here is erased there, and what comes later counts
    await a.listening.clear();
    await a.sync.eraseHistory();
    expect(await a.sync.sync(), true);
    a.listening.heard(track('5'), const Duration(minutes: 3));
    expect(await b.sync.sync(isAsked: true), true);
    expect(b.listening.isEmpty, true);
    expect(await a.sync.sync(isAsked: true), true);
    expect(await b.sync.sync(isAsked: true), true);
    expect(b.listening.tracks.map((t) => t.title).toList(), ['Song 5']);
    final int written = server.written;
    expect(await a.sync.sync(isAsked: true), true);
    await b.start();
    expect(await b.sync.sync(isAsked: true), true);
    expect(server.written, written);
  });

  test('two phones know a track under two names', () async {
    await a.start();
    a.listening.heard(track('1')..id = 'x', const Duration(minutes: 3));
    await a.join();
    await b.start();
    b.listening.heard(track('1')..id = 'y', const Duration(minutes: 3));
    await b.join();
    for (int i = 0; i < 2; i++) {
      await a.sync.sync(isAsked: true);
      await b.sync.sync(isAsked: true);
    }
    final int written = server.written;
    await a.start();
    await a.sync.sync(isAsked: true);
    await b.sync.sync(isAsked: true);
    expect(server.written, written);
  });

  test('says what is wrong, and goes on once it is over', () async {
    await a.join();
    await a.love('1');
    for (final (int code, ServerProblem problem) in [
      (401, ServerProblem.refused),
      (507, ServerProblem.full),
      (500, ServerProblem.other),
    ]) {
      server.broken = code;
      expect(await a.sync.sync(), false);
      expect(a.sync.problem, problem);
    }
    server.broken = null;
    server.failure = const SocketException('nothing');
    expect(await a.sync.sync(), false);
    expect(a.sync.problem, ServerProblem.unreachable);
    server.failure = null;
    expect(await a.sync.sync(), true);
    expect(a.sync.problem, null);
    server.files.updateAll((_, _) => utf8.encode('{"version": 9}'));
    await a.start();
    a.sync.syncSoon();
    server.written = 0;
    // Its tag did not change here: another device reads it
    await b.start();
    await b.sync.connect('cloud.example.com', DavServer.user, DavServer.password);
    expect(await b.sync.sync(), false);
    expect(b.sync.isTooOld, true);
    expect(server.written, 0);
  });

  test('finds the folder of the usual servers', () async {
    Future<String> find(String root, String address) async =>
        (await WebDav.find(address, DavServer.user, DavServer.password,
                client: DavServer(root: root).client))
            .folder
            .toString();
    expect(await find('/remote.php/dav/files/ida/', 'cloud.example.com'),
        'https://cloud.example.com/remote.php/dav/files/ida/Alchemy/');
    expect(await find('/cloud/remote.php/webdav/', 'https://example.com/cloud'),
        'https://example.com/cloud/remote.php/webdav/Alchemy/');
    expect(await find('/', '192.168.1.4:5005'),
        'https://192.168.1.4:5005/Alchemy/');
    expect(await find('/dav/music/', 'http://nas/dav/music'),
        'http://nas/dav/music/Alchemy/');

    Future<ServerProblem?> problem(String address,
        {String password = DavServer.password, String root = '/'}) async {
      try {
        await WebDav.find(address, DavServer.user, password,
            client: DavServer(root: root).client);
        return null;
      } on ServerException catch (e) {
        return e.problem;
      }
    }

    expect(await problem('http://example.com'), ServerProblem.notSecure);
    expect(await problem('example.com', password: 'no'), ServerProblem.refused);
    expect(await problem('example.com', root: '/other/'),
        ServerProblem.notWebDav);
    expect(await problem(''), ServerProblem.notWebDav);
  });

  test('three phones, at random, end with the same library', () async {
    for (int seed = 0; seed < 25; seed++) {
      final Random random = Random(seed);
      final DavServer server = DavServer(hasTags: seed % 3 != 0);
      final List<_Phone> phones = [
        for (int i = 0; i < 3; i++) _Phone('p$seed-$i', server),
      ];
      for (final _Phone phone in phones) {
        await phone.join();
      }
      String id() => '${random.nextInt(14)}';
      final Set<String> loved = {};
      final Set<String> unloved = {};
      for (int step = 0; step < 60; step++) {
        final _Phone phone = phones[random.nextInt(3)];
        final List<Playlist> lists = phone.library.playlists;
        final String? list = lists.isEmpty
            ? null
            : lists[random.nextInt(lists.length)].id;
        switch (random.nextInt(10)) {
          case 0 || 1 || 2:
            final String it = id();
            loved.add(it);
            await phone.love(it);
          case 3:
            final String it = id();
            unloved.add(it);
            await phone.unlove(it);
          case 4:
            await phone.library.createPlaylist('L$step', [track(id())]);
          case 5 when list != null:
            await phone.library.addToPlaylist(list, [track(id()), track(id())]);
          case 6 when list != null:
            await phone.library.removeFromPlaylist(list, id());
          case 7 when list != null && random.nextInt(4) == 0:
            await phone.library.deletePlaylist(list);
          case 8 when list != null:
            await phone.library.renamePlaylist(list, 'R$step');
          default:
            // Another one can sync in the middle
            if (random.nextInt(4) == 0) {
              final _Phone other = phones[random.nextInt(3)];
              if (other != phone) server.onWrite = other.sync.sync;
            }
            expect(await phone.sync.sync(), true);
            server.onWrite = null;
        }
      }
      for (int i = 0; i < 2; i++) {
        for (final _Phone phone in phones) {
          expect(await phone.sync.sync(), true);
        }
      }
      expect(phones[1].all, phones[0].all, reason: 'seed $seed');
      expect(phones[2].all, phones[0].all, reason: 'seed $seed');
      expect(
          loved
              .difference(unloved)
              .difference(phones[0].loved.split(' ').toSet()),
          isEmpty,
          reason: 'seed $seed');
      final int written = server.written;
      for (final _Phone phone in phones) {
        await phone.sync.sync();
      }
      expect(server.written, written, reason: 'seed $seed');
    }
  });
}

Future<void> syncOf(_Phone phone) async =>
    expect(await phone.sync.sync(), true);
