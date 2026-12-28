import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/offline_library.dart';
import 'package:alchemy/api/own_library.dart';
import 'package:alchemy/api/phone_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy/utils/library_csv.dart';
import 'package:alchemy_surfaces/phone_music.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory directory;
  late OfflineLibrary offline;
  late PhoneLibrary phone;

  Track track(String id, {String album = '1'}) => Track(
        id: id,
        title: 'T$id',
        duration: const Duration(seconds: 200),
        album: Album(id: album, title: 'Album $album', tracks: []),
        artists: [Artist(id: '27', name: 'Tyler, The Creator')],
      );

  Future<void> download(Track t) async {
    File('${directory.path}/${t.id}').writeAsStringSync('x');
    await offline.saveTrack(t);
  }

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('own');
    offline = OfflineLibrary();
    await offline.open('${directory.path}/offline2.db', directory.path);
    phone = PhoneLibrary();
    await phone.open(
      JsonFile('${directory.path}/phone.json'),
      scan: () async => [
        PhoneMusicFile(
          id: 1,
          path: '/storage/emulated/0/Music/demo.mp3',
          title: 'Demo',
          artist: 'Olga',
          album: 'Maquettes',
          albumArtist: null,
          track: 1,
          year: 2020,
          duration: const Duration(seconds: 100),
          size: 1,
          modified: 7,
        ),
      ],
    );
    await phone.refresh(isAllowed: true);
  });
  tearDown(() async {
    await offline.close();
    directory.deleteSync(recursive: true);
  });

  Future<List<String>> export({
    List<Track> history = const [],
    Set<String> tracks = const {},
    Set<String> playlists = const {},
    LibraryRows? rows,
  }) async {
    final LibraryRows all = rows ?? LibraryRows();
    await addOwnLibrary(
      all,
      phone: phone,
      offline: offline,
      history: history,
      downloadsTitle: 'Downloads',
      historyTitle: 'Recently played',
      tracks: tracks,
      playlists: playlists,
    );
    // Title, playlist and type
    return [
      for (final String line in '$all'.split('\r\n').skip(1))
        if (line.isNotEmpty)
          [0, 3, 4]
              .map((i) => line.substring(1, line.length - 1).split('","')[i])
              .join('/'),
    ];
  }

  test('nothing on the phone', () async {
    final LibraryRows rows = LibraryRows();
    expect(await export(rows: rows), isEmpty);
    expect(rows.isEmpty, true);
  });

  test('favorites and playlists that Alchemy keeps', () async {
    final Track demo = phone.tracks.single;
    await phone.setLoved(demo, true);
    await phone.createPlaylist('Route', [demo, track('101')]);
    // Another one has this name on Deezer
    final LibraryRows rows = LibraryRows()..titleFor('Route');
    expect(await export(rows: rows), [
      'Demo//Favorite',
      'Demo/Route (2)/Playlist',
      'T101/Route (2)/Playlist',
    ]);
    expect('$rows', contains('"Demo","Olga","Maquettes","","Favorite","","100000"'));
    expect('$rows', contains('"T101","Tyler, The Creator","Album 1"'));
  });

  test('downloads, unless Deezer already gave them', () async {
    for (final String id in ['101', '102', '103', '104', '105']) {
      await download(track(id, album: id == '103' ? '9' : '1'));
    }
    Playlist list(String id, String title, List<String> tracks) => Playlist(
        id: id, title: title, tracks: [for (final t in tracks) track(t)]);
    await offline.savePlaylist(list('7', 'Lue sur Deezer', ['101']));
    await offline.savePlaylist(list('8', 'Éditoriale', ['102']));
    await offline.saveAlbum(Album(
      id: '9',
      title: 'Marée',
      artists: [Artist(id: '27', name: 'Tyler, The Creator')],
      tracks: [track('103', album: '9')],
    ));
    final List<String> lines = await export(
      tracks: {'101', '105'},
      playlists: {'7'},
    );
    expect(lines, [
      'T102/Éditoriale/Playlist',
      'Marée//Album',
      'T104/Downloads/Playlist',
    ]);
  });

  test('what was played last, once and latest first', () async {
    expect(
      await export(
        history: [track('1'), track('2'), track('1'), track('3')],
        tracks: {'1'},
      ),
      [
        'T3/Recently played/Playlist',
        'T1/Recently played/Playlist',
        'T2/Recently played/Playlist',
      ],
    );
  });

  test('names of playlists', () {
    final LibraryRows rows = LibraryRows();
    expect(rows.titleFor('Route'), 'Route');
    expect(rows.titleFor('route '), 'route (2)');
    expect(rows.titleFor(''), 'Playlist');
    expect(rows.titleFor(null), 'Playlist (2)');
    rows
      ..addOnce(albumRow('Halo', 'Ida'))
      ..addOnce(albumRow('halo', 'Ida'))
      ..addOnce(albumRow('Halo', 'Olga'))
      ..addOnce(artistRow(''));
    expect('$rows'.split('\r\n').length, 4);
  });
}
