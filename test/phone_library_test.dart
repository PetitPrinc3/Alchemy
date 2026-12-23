import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/phone_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy_surfaces/phone_music.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late List<PhoneMusicFile> files;

  PhoneMusicFile file(
    int id,
    String path, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    int track = 0,
    int year = 0,
    int seconds = 200,
  }) =>
      PhoneMusicFile(
        id: id,
        path: '/storage/emulated/0/$path',
        title: title,
        artist: artist,
        album: album,
        albumArtist: albumArtist,
        track: track,
        year: year,
        duration: Duration(seconds: seconds),
        size: seconds * 40000,
        modified: 7,
      );

  Future<PhoneLibrary> open() async {
    final PhoneLibrary library = PhoneLibrary();
    await library.open(JsonFile('${directory.path}/phone.json'),
        scan: () async => files);
    await library.refresh(isAllowed: true);
    return library;
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('phone');
    files = [
      file(1, 'Music/Halo/02.mp3',
          title: 'Second', artist: 'Ida', album: 'Halo', track: 2, year: 2019),
      file(2, 'Music/Halo/01.mp3',
          title: 'First', artist: 'Ida feat. Olga', album: 'Halo', track: 1),
      file(3, 'Music/Halo/21.mp3',
          title: 'Bonus', artist: 'Ida', album: 'Halo', track: 2001),
      file(4, 'Download/voice.opus',
          title: 'Écoute-moi', artist: 'olga', album: 'Download'),
      file(5, 'Music/beep.mp3', title: 'Beep', seconds: 3),
    ];
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('reads what Android gives', () {
    final PhoneMusicFile read = PhoneMusicFile.fromRow([
      12, 'Title', '<unknown>', 'Album', 1004, null, 61000, 5, 'audio/mpeg', //
      1, 2, '/a/b.mp3',
    ]);
    expect(read.artist, null);
    expect(read.albumArtist, null); // Not given by older versions
    expect(read.duration, const Duration(minutes: 1, seconds: 1));
    expect(read.uri, 'content://media/external/audio/media/12');
  });

  test('makes albums in order, discs included', () async {
    final PhoneLibrary library = await open();
    final Album album = library.albums.single;
    expect(album.tracks!.map((t) => t.title).toList(),
        ['First', 'Second', 'Bonus']);
    expect(album.artistString, 'Ida');
    expect(album.tracks!.last.diskNumber, 2);
    expect(PhoneLibrary.owns(album.id), true);
    // One cover, so read only once
    expect(album.tracks!.map((t) => t.image!.full).toSet().length, 1);
  });

  test('the folder is not an album, sounds are not music', () async {
    final PhoneLibrary library = await open();
    final Track voice =
        library.tracks.firstWhere((t) => t.title == 'Écoute-moi');
    expect(voice.album!.id, null);
    expect(library.trackCount, 4);
    await library.setHasShort(true);
    expect(library.trackCount, 5);
  });

  test('artists: several in one tag, any case', () async {
    final PhoneLibrary library = await open();
    expect(library.artists.map((a) => a.name).toList(), ['Ida', 'Olga']);
    final Artist olga = library.artists.last;
    expect(olga.topTracks.map((t) => t.title).toList(),
        ['Écoute-moi', 'First']);
    expect(library.artists.first.albums.single.title, 'Halo');
  });

  test('compilations have no artist of their own', () async {
    files = [
      for (int i = 0; i < 3; i++)
        file(i, 'Music/Mix/$i.mp3', title: 'T$i', artist: 'A$i', album: 'Mix'),
    ];
    final PhoneLibrary library = await open();
    expect(library.albums.single.artists!.single.id, null);
  });

  test('same name, another folder: another album', () async {
    files = [
      file(1, 'Music/A/1.mp3', title: 'x', artist: 'A', album: 'Best of'),
      file(2, 'Music/B/1.mp3', title: 'y', artist: 'B', album: 'Best of'),
    ];
    expect((await open()).albums.length, 2);
  });

  test('ids stay the same, whatever Android renumbers', () async {
    final List<String?> before = (await open()).tracks.map((t) => t.id).toList();
    files = [
      for (final PhoneMusicFile f in files)
        PhoneMusicFile(
          id: f.id + 1000,
          path: f.path,
          title: f.title,
          artist: f.artist,
          album: f.album,
          duration: f.duration,
        ),
    ];
    final PhoneLibrary library = await open();
    expect(library.tracks.map((t) => t.id).toList(), before);
    expect(library.uriOf(before.first)!.contains('/100'), true);
  });

  test('favorites and playlists survive a restart, and a moved file', () async {
    PhoneLibrary library = await open();
    final Track first = library.tracks.firstWhere((t) => t.title == 'First');
    await library.setLoved(first, true);
    final String list = await library.createPlaylist('Road', [first]);
    await library.addToPlaylist(
        list, Track(id: '3135556', title: 'From Deezer', artists: []));
    expect(library.isLoved(first.id), true);

    library = await open();
    expect(library.isLoved(first.id), true);
    expect(library.playlist(list)!.tracks!.map((t) => t.title).toList(),
        ['First', 'From Deezer']);

    files[1] = file(77, 'Music/Sorted/first song.mp3',
        title: 'First', artist: 'Ida feat. Olga', album: 'Halo', track: 1);
    library = await open();
    final Track moved = library.tracks.firstWhere((t) => t.title == 'First');
    expect(moved.id == first.id, false);
    expect(library.isLoved(moved.id), true);
    expect(library.playlist(list)!.tracks!.first.id, moved.id);
  });

  test('a deleted file stays in its playlist, but cannot be played', () async {
    PhoneLibrary library = await open();
    final Track first = library.tracks.firstWhere((t) => t.title == 'First');
    final String list = await library.createPlaylist('Road', [first]);
    files.removeAt(1);
    library = await open();
    expect(library.playlist(list)!.tracks!.single.title, 'First');
    expect(library.has(first.id), false);
    await library.removeFromPlaylist(list, first.id!);
    await library.renamePlaylist(list, 'Sea');
    expect(library.playlists.single.title, 'Sea');
    expect(library.playlists.single.tracks, isEmpty);
  });

  test('hidden folders', () async {
    PhoneLibrary library = await open();
    expect(library.folders.map((f) => f.name).toList(), ['Download', 'Halo']);
    await library.setHidden('/storage/emulated/0/Download', true);
    expect(library.trackCount, 3);
    library = await open();
    expect(library.trackCount, 3);
    expect(library.hiddenFolders.length, 1);
  });

  test('without the permission, nothing but what is saved', () async {
    PhoneLibrary library = await open();
    await library.setLoved(library.tracks.first, true);
    library = PhoneLibrary();
    await library.open(JsonFile('${directory.path}/phone.json'),
        scan: () async => throw Exception('refused'));
    await library.refresh(isAllowed: false);
    expect(library.isAllowed, false);
    expect(library.isEmpty, true);
    expect(library.favorites.tracks!.length, 1);
  });

  test('search: accents, artist, album', () async {
    final PhoneLibrary library = await open();
    expect(library.search('ecoute').tracks!.single.title, 'Écoute-moi');
    expect(library.search('halo').tracks!.length, 3);
    expect(library.search('halo').albums!.single.title, 'Halo');
    expect(library.search('olga').artists!.single.name, 'Olga');
  });

  test('search: a typo is forgiven, but does not get in the way', () async {
    files = [
      file(1, 'Music/a.mp3', title: 'Verre', artist: 'Nora'),
      file(2, 'Music/b.mp3', title: 'Quai', artist: 'Tomas Ferreira'),
    ];
    final PhoneLibrary library = await open();
    expect(library.search('verre').artists, isEmpty);
    expect(library.search('verre').tracks!.single.title, 'Verre');
    expect(library.search('verra').tracks!.single.title, 'Verre');
  });

  test('quality', () async {
    final PhoneLibrary library = await open();
    expect(library.qualityOf(library.tracks.last.id), 'MP3 320 kbps');
  });

  test('five thousand files do not take long', () async {
    files = [
      for (int i = 0; i < 5000; i++)
        file(i, 'Music/Album ${i ~/ 12}/$i.mp3',
            title: 'Track ${i * 7919 % 5000}',
            artist: 'Artist ${i ~/ 40}',
            album: 'Album ${i ~/ 12}',
            track: i % 12 + 1),
    ];
    final Stopwatch watch = Stopwatch()..start();
    final PhoneLibrary library = await open();
    expect(library.albums.length, 417);
    expect(watch.elapsedMilliseconds < 3000, true);
  });
}
