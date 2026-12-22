import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/offline_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  // The real SQLite, without a phone
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory directory;
  late OfflineLibrary library;
  String database() => '${directory.path}/offline2.db';

  Track track(String id, String title,
          {String album = '1', List<String> artists = const ['27']}) =>
      Track(
        id: id,
        title: title,
        duration: const Duration(seconds: 200),
        trackNumber: int.parse(id) % 100,
        album: Album(id: album, title: 'Album $album', tracks: [Track(id: id)]),
        artists: [for (final a in artists) Artist(id: a, name: 'Artist $a')],
        image: ImageDetails.fromPrivateString('hash$album'),
        lyrics: LyricsFull(id: 'l$id', unsyncedLyrics: 'La la la'),
      );

  void file(String id) => File('${directory.path}/$id').writeAsStringSync('x');
  bool hasFile(String id) => File('${directory.path}/$id').existsSync();
  Future<void> save(Track t) async {
    file(t.id!);
    await library.saveTrack(t);
  }

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('offline');
    library = OfflineLibrary();
    await library.open(database(), directory.path);
  });
  tearDown(() async {
    await library.close();
    directory.deleteSync(recursive: true);
  });

  test('gives back what was saved', () async {
    await save(track('101', 'Halo', artists: ['27', '312']));
    final Track saved = (await library.tracks()).single;
    expect(saved.title, 'Halo');
    expect(saved.album?.title, 'Album 1');
    expect(saved.artistString, 'Artist 27, Artist 312');
    expect(saved.image?.imageHash, 'hash1');
    expect(saved.lyrics, null); // Not loaded with the list
    expect((await library.lyrics('101'))?.unsyncedLyrics, 'La la la');
    expect(library.hasTrack('101'), true);
    expect(library.hasTrack('102'), false);
  });

  test('does not mistake artist 27 for 1270 or 312', () async {
    await save(track('101', 'One', artists: ['27']));
    await save(track('102', 'Two', artists: ['1270'], album: '2'));
    final Artist? artist = await library.artist('27');
    expect(artist?.topTracks.map((t) => t.title).toList(), ['One']);
    expect(artist?.albums.map((a) => a.id).toList(), ['1']);
  });

  test('deleting a playlist keeps the tracks that others need', () async {
    for (final String id in ['101', '102', '103']) {
      await save(track(id, 'T$id'));
    }
    await library.savePlaylist(Playlist(
        id: '10', title: 'A', tracks: [Track(id: '101'), Track(id: '102')]));
    await library.savePlaylist(Playlist(
        id: '11', title: 'B', tracks: [Track(id: '102'), Track(id: '103')]));
    await library.removePlaylist('10');
    expect(library.hasTrack('101'), false);
    expect(hasFile('101'), false);
    expect(library.hasTrack('102'), true);
    expect(hasFile('102'), true);
    expect((await library.playlist('11'))?.tracks?.length, 2);
    expect(await library.playlist('10'), null);
  });

  test('deleting one track by hand always works', () async {
    await save(track('101', 'One'));
    await library.savePlaylist(
        Playlist(id: '10', title: 'A', tracks: [Track(id: '101')]));
    await library.removeTracks(['101'], force: true);
    expect(library.hasTrack('101'), false);
    expect(hasFile('101'), false);
  });

  test('albums keep their order and tell what is available', () async {
    await library.saveAlbum(Album(
      id: '1',
      title: 'Album',
      artists: [Artist(id: '27')],
      tracks: [Track(id: '103'), Track(id: '101'), Track(id: '102')],
      type: AlbumType.EP,
    ));
    await save(track('101', 'One'));
    await save(track('103', 'Three'));
    final Album? album = await library.album('1');
    expect(album?.tracks?.map((t) => t.title).toList(), ['Three', 'One']);
    final Album listed = (await library.albums()).single;
    expect(listed.tracks?.length, 3);
    expect(library.countAvailable(listed.tracks), 2);
    expect(listed.type, AlbumType.EP);
  });

  test('an album with a single track left is still listed', () async {
    await save(track('201', 'Single', album: '9'));
    expect(await library.albums(), isEmpty);
    expect((await library.albums(withPartial: true)).single.id, '9');
  });

  test('search survives quotes, accents and typos', () async {
    await save(track('101', 'Déjà Vu'));
    await save(track('102', 'Say "Hello" 100%', album: '2'));
    expect((await library.search('deja')).tracks?.single.id, '101');
    expect((await library.search('"hello')).tracks?.single.id, '102');
    expect((await library.search("it's %' OR 1=1")).tracks, isEmpty);
    expect((await library.search('artist 27')).artists?.single.id, '27');
    expect((await library.search('album')).albums?.length, 2);
    await library.removeTracks(['101']);
    expect((await library.search('deja')).tracks, isEmpty);
  });

  test('repairs itself from the files', () async {
    await save(track('101', 'Gone'));
    await save(track('102', 'Here'));
    File('${directory.path}/101').deleteSync();
    file('555'); // Downloaded while the app was closed
    file('download.log');
    expect(await library.reconcile(), ['555']);
    expect(library.hasTrack('101'), false);
    expect(library.hasTrack('102'), true);
    // The file comes back, for instance with the SD card
    file('101');
    expect(await library.reconcile(), ['555']);
    expect(library.hasTrack('101'), true);
  });

  test('podcasts keep their show, cover included', () async {
    final Show show = Show(
        id: '5', name: 'Podcast', image: ImageDetails(fullUrl: 'https://x/y'));
    file('77');
    await library.saveEpisode(
        ShowEpisode(id: '77', title: 'Episode', duration: Duration.zero), show);
    expect(library.hasTrack('77'), true);
    final Show? saved = await library.show('5');
    expect(saved?.image?.full, 'https://x/y');
    expect(saved?.episodes?.single.title, 'Episode');
    await library.removeEpisodes(['77']);
    expect(await library.shows(), isEmpty);
    expect(hasFile('77'), false);
  });

  test('opens the database of the previous version', () async {
    await library.close();
    final Database old = await openDatabase('${directory.path}/old.db',
        version: 1, onCreate: (db, _) async {
      await db.execute(
          'CREATE TABLE Tracks (id TEXT PRIMARY KEY, title TEXT, album TEXT, artists TEXT, duration INTEGER, image TEXT, trackNumber INTEGER, offline INTEGER, lyrics TEXT, favorite INTEGER, diskNumber INTEGER, explicit INTEGER, fallback INTEGER)');
      await db.execute(
          'CREATE TABLE Albums (id TEXT PRIMARY KEY, title TEXT, artists TEXT, tracks TEXT, image TEXT, fans INTEGER, offline INTEGER, library INTEGER, type INTEGER, releaseDate TEXT)');
      await db.execute(
          'CREATE TABLE Artists (id TEXT PRIMARY KEY, name TEXT, albums TEXT, topTracks TEXT, image TEXT, fans INTEGER, hasNextPage INTEGER, offline INTEGER, library INTEGER, radio INTEGER)');
      await db.execute(
          'CREATE TABLE Playlists (id TEXT PRIMARY KEY, title TEXT, tracks TEXT, image TEXT, duration INTEGER, userId TEXT, userName TEXT, fans INTEGER, library INTEGER, description TEXT)');
      await db.execute('CREATE TABLE Shows (id TEXT PRIMARY KEY, name TEXT)');
      await db.execute('CREATE TABLE Episodes (id TEXT PRIMARY KEY, showId TEXT)');
      await db.insert('Tracks', {'id': '1', 'title': 'Old', 'offline': 1,
          'album': '3', 'artists': '27', 'lyrics': 'null', 'duration': 10});
      await db.insert('Albums', {'id': '3', 'title': 'Old album', 'artists': '',
          'tracks': '', 'type': -1, 'offline': 0});
    });
    await old.close();
    library = OfflineLibrary();
    await library.open('${directory.path}/old.db', directory.path);
    final Track saved = (await library.tracks()).single;
    expect(saved.album?.title, 'Old album');
    expect(await library.lyrics('1'), null);
    expect((await library.albums(withPartial: true)).single.type,
        AlbumType.ALBUM);
  });

  test('a large library is quick to read and search', () async {
    for (int i = 0; i < 3000; i++) {
      await library.saveTrack(track('${1000 + i}', 'Song number $i',
          album: '${i ~/ 12}', artists: ['${i % 200}']));
    }
    final Stopwatch watch = Stopwatch()..start();
    expect((await library.tracks()).length, 3000);
    final int read = watch.elapsedMilliseconds;
    watch.reset();
    expect((await library.search('number 2999')).tracks?.first.id, '3999');
    final int first = watch.elapsedMilliseconds;
    watch.reset();
    await library.search('song 12');
    // ignore: avoid_print
    print('      3000 titres : lecture $read ms, 1re recherche $first ms, '
        'suivantes ${watch.elapsedMilliseconds} ms');
    expect(read < 3000, true);
  });
}
