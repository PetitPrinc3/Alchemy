import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/library_csv.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/api/waiting.dart';
import 'package:alchemy/exports/export_reader.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

/// What Alchemy 2 writes, and what the tools for Deezer write: the same library,
/// not in the same words.
const String alchemy2 = '''
"Track name","Artist name","Album","Playlist name","Type","ISRC","Duration (ms)"
"Play (feat. Mangoo)","K-391; Alan Walker; Martin Tungevaag","Play","","Favorite","NOG841914010","168000"
"Halo","Ida Ström; Olga","Marée","","Favorite","FRZ119900123","200000"
"Sel","Anouk","Sel","","Favorite","FRZ119900124","180000"
"Sel","Anouk","Sel","Route","Playlist","FRZ119900124","180000"
"Halo","Ida Ström; Olga","Marée","Route","Playlist","FRZ119900123","200000"
"Marée haute","Olga Verne","Marée haute","","Album","",""
"Ida Ström","Ida Ström","","","Artist","",""
"Cybernation","France Inter","","","Podcast","",""
"Chroniques Criminelles","TF1+","","","Podcast","",""
''';
const String deezer = '''
Track name,Artist name,Album,Playlist name,Type,ISRC
Play,"Alan Walker, K-391",Play,,Favorite,
Halo,Olga,Marée (Deluxe),,Favorite,FRZ119900123
Sel - Remastered 2020,Anouk,Sel,,Favorite,
Port,Olga,Port,,Favorite,
Sel,Anouk,Sel,route,Playlist,
Halo,Olga,Marée,route,Playlist,FRZ119900123
Port,Olga,Port,route,Playlist,
Marée haute (Deluxe),Olga Verne,,,Album,
ida strom,ida strom,,,Artist,
Cybernation,,,,Podcast,
Chroniques Criminelles,,,,Podcast,
''';

ForeignLibrary read(String text, [String name = 'library.csv']) =>
    readExports([(name, utf8.encode(text))]);

Track song(
  String id,
  String title, {
  List<String> artists = const ['Ida'],
  int seconds = 200,
}) => Track(
  id: id,
  title: title,
  duration: Duration(seconds: seconds),
  artists: [for (final String a in artists) Artist(id: 'UC$a', name: a)],
);

void main() {
  late Directory directory;
  late UserLibrary library;

  Future<UserLibrary> open() async {
    final UserLibrary library = UserLibrary();
    await library.open(JsonFile('${directory.path}/library.json'));
    return library;
  }

  List<String?> loved() => [for (final t in library.lovedTracks) t.title];
  Map<LibraryKind, int> counts() => {
    for (final LibraryKind kind in LibraryKind.values) kind: library.count(kind),
  };
  Future<void> found(LibraryKind kind, String? id, Object item) =>
      library.replace(kind, id!, item);

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('twins');
    library = await open();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  void expectOnce() {
    expect(counts(), {
      LibraryKind.tracks: 4,
      LibraryKind.albums: 1,
      LibraryKind.artists: 1,
      LibraryKind.playlists: 0,
      LibraryKind.shows: 2,
    });
    expect(library.playlists.length, 1);
    expect([for (final t in library.playlists.single.tracks!) t.title],
        ['Sel', 'Halo', 'Port']);
  }

  test('the same library from two files, whichever comes first', () async {
    await library.addForeign(read(alchemy2));
    await library.addForeign(read(deezer));
    expectOnce();
    await library.addForeign(read(alchemy2));
    expectOnce();
    // What only one of the files knows is kept
    expect([for (final s in library.shows) s.authors], ['France Inter', 'TF1+']);

    directory.listSync().forEach((f) => f.deleteSync());
    library = await open();
    await library.addForeign(read(deezer));
    await library.addForeign(read(alchemy2));
    expectOnce();
  });

  test('what was found already is recognized too', () async {
    await library.addForeign(read(alchemy2));
    for (final Track t in library.lovedTracks) {
      await found(
        LibraryKind.tracks,
        t.id,
        song('v_${t.title}', t.title!, artists: ['Alan Walker', 'Olga', 'Anouk'],
            seconds: t.duration.inSeconds + 3),
      );
    }
    await library.flush();
    library = await open();
    await library.addForeign(read(deezer));
    expectOnce();
    await library.addForeign(read(alchemy2));
    expectOnce();
  });

  test('what was loved here before is recognized too', () async {
    final Show show = Show(id: 'MPSP1', name: 'Cybernation', authors: 'France Inter');
    await library.setLoved(LibraryKind.shows, show, true);
    await library.setLoved(
      LibraryKind.tracks, song('v1', 'Halo', artists: ['Ida Ström']), true);
    await library.addForeign(read(alchemy2));
    await library.addForeign(read(deezer));
    expectOnce();
    expect(library.isLoved(LibraryKind.shows, 'MPSP1'), true);
    expect(library.isLoved(LibraryKind.tracks, 'v1'), true);
  });

  test('two items that turn out to be the same leave one, and it is told', () async {
    // Nothing says it before they are found
    await library.addForeign(ForeignLibrary(
      service: Service.other,
      tracks: const [
        MusicMatch(title: 'Halo', artists: ['Ida']),
        MusicMatch(title: 'Halo Halo', artists: ['Ida']),
      ],
      shows: const [
        MusicMatch(title: 'Le Quai', artists: ['Radio 1']),
        MusicMatch(title: 'Le Quai', artists: ['Autre']),
      ],
    ));
    expect(library.count(LibraryKind.shows), 2);
    int told = 0;
    library.addListener(() => told++);
    final [Track a, Track b] = library.lovedTracks;
    await found(LibraryKind.tracks, a.id, song('v1', 'Halo'));
    expect(told, 0);
    // Another upload of the same song
    await found(LibraryKind.tracks, b.id, song('v2', 'Halo', seconds: 201));
    expect([for (final t in library.lovedTracks) t.id], ['v1']);
    expect(told, 1);
    final [Show c, Show d] = library.shows;
    await found(LibraryKind.shows, c.id, Show(id: 'pod_1', name: 'Le Quai', authors: 'Radio 1'));
    await found(LibraryKind.shows, d.id, Show(id: 'pod_1', name: 'Le Quai', authors: 'Radio 1'));
    expect(library.count(LibraryKind.shows), 1);
    expect(told, 2);
    // And it stays that way, whatever comes again
    await library.flush();
    library = await open();
    await library.addForeign(ForeignLibrary(
      service: Service.other,
      tracks: const [MusicMatch(title: 'Halo Halo', artists: ['Ida'])],
      shows: const [MusicMatch(title: 'Le Quai', artists: ['Autre'])],
    ));
    expect(counts()[LibraryKind.tracks], 1);
    expect(counts()[LibraryKind.shows], 1);
  });

  test('other recordings are not twins', () async {
    const List<MusicMatch> tracks = [
      MusicMatch(title: 'Halo', artists: ['Ida'], duration: Duration(seconds: 200)),
      MusicMatch(title: 'Halo (Live)', artists: ['Ida'], duration: Duration(seconds: 200)),
      MusicMatch(title: 'Halo (Zed Remix)', artists: ['Ida'], duration: Duration(seconds: 200)),
      MusicMatch(title: 'Halo', artists: ['Olga'], duration: Duration(seconds: 200)),
      MusicMatch(title: 'Halo II', artists: ['Ida'], duration: Duration(seconds: 200)),
    ];
    const ForeignLibrary from = ForeignLibrary(
      service: Service.other,
      tracks: tracks,
      shows: [
        MusicMatch(title: 'Le Quai', artists: ['Radio 1']),
        MusicMatch(title: 'Le Quai', artists: ['Autre']),
      ],
    );
    await library.addForeign(from);
    expect(loved(), [for (final t in tracks) t.title]);
    expect(library.count(LibraryKind.shows), 2);
    // Loved here, one by one: the user knows
    await library.setLoved(LibraryKind.tracks, song('x1', 'Mer'), true);
    await library.setLoved(LibraryKind.tracks, song('x2', 'Mer'), true);
    expect(library.count(LibraryKind.tracks), 7);
    await library.flush();
    library = await open();
    expect(library.count(LibraryKind.tracks), 7);
  });

  test('playlists with one name and other tracks stay apart', () async {
    await library.createPlaylist('Route', [song('a', 'Vent'), song('b', 'Pluie')]);
    await library.addForeign(read(alchemy2));
    expect(library.playlists.length, 2);
    // "Soir (2)" is how Alchemy 2 tells two of them apart
    ForeignPlaylist list(String title, List<String> tracks) => ForeignPlaylist(
      title,
      [for (final String t in tracks) MusicMatch(title: t, artists: const ['Ida'])],
    );
    await library.addForeign(ForeignLibrary(service: Service.other, playlists: [
      list('Soir', ['Un', 'Deux']),
      list('Soir (2)', ['Trois', 'Quatre']),
    ]));
    await library.addForeign(ForeignLibrary(service: Service.deezer, playlists: [
      list('Soir', ['Trois', 'Quatre', 'Cinq']),
      list('Soir', ['Un', 'Deux']),
    ]));
    expect(library.playlists.length, 4);
    expect([
      for (final p in library.playlists)
        if (p.title!.startsWith('Soir')) p.trackCount,
    ], [2, 3]);
  });

  test('the favorites of Deezer are not a playlist', () async {
    await library.addForeign(read(alchemy2));
    await library.addForeign(read('''
Track name,Artist name,Album,Playlist name,Type,ISRC
Halo,Olga,Marée,Loved Tracks,Playlist,
Port,Olga,Port,Loved Tracks,Playlist,
Sel,Anouk,Sel,My Favorites,Favorite,'''));
    expect(library.playlists.length, 1);
    expect(library.count(LibraryKind.tracks), 4);
    await library.addForeign(
      read('Titre,Artiste\nHalo,Olga\nVent,Olga', 'Coups de cœur.csv'));
    expect(library.playlists.length, 1);
    expect(library.count(LibraryKind.tracks), 5);
  });

  group('order', () {
    List<String?> shown() => [for (final t in library.favorites.tracks!) t.title];

    test('from the oldest to the latest, like Deezer', () async {
      await library.addForeign(read(alchemy2));
      expect(shown(), ['Play (feat. Mangoo)', 'Halo', 'Sel']);
      await library.setLoved(LibraryKind.tracks, song('v1', 'Vent'), true);
      await library.setLoved(LibraryKind.tracks, song('v2', 'Pluie'), true);
      // Loved after Sel on Deezer, before what was loved here
      await library.addForeign(read(deezer));
      expect(shown(),
          ['Play (feat. Mangoo)', 'Halo', 'Sel', 'Port', 'Vent', 'Pluie']);
      library.isLatestFirst = () => true;
      expect(shown(),
          ['Pluie', 'Vent', 'Port', 'Sel', 'Halo', 'Play (feat. Mangoo)']);
    });

    test('a file with less keeps the rest in its place', () async {
      await library.addForeign(read(alchemy2));
      await library.addForeign(read('''
Track name,Artist name,Type
Play,K-391,Favorite
Nuit,Olga,Favorite
Sel,Anouk,Favorite'''));
      expect(shown(), ['Play (feat. Mangoo)', 'Nuit', 'Halo', 'Sel']);
    });

    test('a file that says nothing of it does not change it', () async {
      ForeignLibrary deezerData(List<String> titles) => ForeignLibrary(
        service: Service.deezer,
        unordered: [
          for (final String t in titles) MusicMatch(title: t, artists: const ['Olga']),
        ],
      );
      final ForeignLibrary ordered = read('''
Track name,Artist name,Type
Un,Olga,Favorite
Deux,Olga,Favorite
Trois,Olga,Favorite''');
      final ForeignLibrary data = deezerData(['Trois', 'Neuf', 'Un', 'Deux']);

      await library.addForeign(ordered);
      await library.setLoved(LibraryKind.tracks, song('v1', 'Vent'), true);
      await library.addForeign(data);
      // Only it has "Neuf": before what was loved here
      expect(shown(), ['Un', 'Deux', 'Trois', 'Neuf', 'Vent']);
      await library.addForeign(data);
      expect(shown(), ['Un', 'Deux', 'Trois', 'Neuf', 'Vent']);

      // The other way round, the order comes with the second file
      directory.listSync().forEach((f) => f.deleteSync());
      library = await open();
      await library.addForeign(data);
      expect(library.count(LibraryKind.tracks), 4);
      await library.addForeign(ordered);
      expect(shown().where((t) => t != 'Neuf'), ['Un', 'Deux', 'Trois']);
    });

    test('dates say more than the order of the lines', () async {
      await library.addForeign(read('''
Track name,Artist name,Type,Release date,Added at
Sel,Anouk,Favorite,2001-01-01,2024-05-01T10:00:00Z
Halo,Olga,Favorite,2020-01-01,2019-05-01T10:00:00Z
Port,Olga,Favorite,1999-01-01,2026-05-01T10:00:00Z'''));
      expect(shown(), ['Halo', 'Sel', 'Port']);
    });

    test('a copy for other apps keeps it', () async {
      await library.addForeign(read(alchemy2));
      await library.setLoved(LibraryKind.tracks, song('v1', 'Vent'), true);
      final List<String?> before = shown();
      final String csv = libraryToCsv(library);
      directory.listSync().forEach((f) => f.deleteSync());
      library = await open();
      await library.addForeign(read(csv));
      expect(shown(), before);
    });
  });

  test('opening the library changes nothing', () async {
    // Twins of a first version, in the order they had
    final Map<String, dynamic> old = {
      'tracks': [
        UserLibrary.plainTrack(song('v1', 'Halo')),
        for (final String title in ['Sel', 'Halo'])
          {
            'id': Waiting.idOfTrack(MusicMatch(title: title, artists: const ['Ida'])),
            'title': title,
            'duration': 0,
            'album': {'title': null},
            'artists': [{'name': 'Ida'}],
          },
      ],
    };
    final File file = File('${directory.path}/library.json')
      ..writeAsStringSync(jsonEncode(old));
    final String before = file.readAsStringSync();
    for (int i = 0; i < 3; i++) {
      library = await open();
      expect(loved(), ['Halo', 'Sel', 'Halo']);
      expect(file.readAsStringSync(), before);
    }
  });

  test('an empty library takes the order of the last file, twice too', () async {
    const List<String> titles = ['Un', 'Deux', 'Trois', 'Quatre', 'Cinq', 'Six'];
    String csv(Iterable<String> titles, String artists) => [
      'Track name,Artist name,Type',
      for (final String t in titles) '$t,$artists,Favorite',
    ].join('\n');
    final String right = csv(titles, '"Ida; Olga"');
    // Other words, one track less, and the other way round
    final String wrong = csv(titles.reversed.skip(1), 'Olga');
    List<String?> shown() => [for (final t in library.favorites.tracks!) t.title];

    for (final List<String> files in [
      [right],
      [right, right],
      [wrong, right],
      [right, wrong, right],
    ]) {
      directory.listSync().forEach((f) => f.deleteSync());
      library = await open();
      for (final String file in files) {
        await library.addForeign(read(file));
      }
      expect(shown(), titles);
      library = await open();
      expect(shown(), titles);
    }
  });
}
