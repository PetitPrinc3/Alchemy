import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/api/waiting.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/json_file.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

MusicMatch wanted(String title, [String artist = 'Ida']) =>
    MusicMatch(title: title, artists: [artist], isrc: 'FR$title');

Track there(String id, String title) => Track(
  id: id,
  title: title,
  artists: [Artist(id: 'UC1', name: 'Ida')],
);

void main() {
  late Directory directory;
  late UserLibrary library;

  Future<UserLibrary> open() async {
    final UserLibrary library = UserLibrary();
    await library.open(JsonFile('${directory.path}/library.json'));
    return library;
  }

  /// Finds what is in [catalog], by title.
  (Waiting, List<String>) finder(
    Map<String, Object> catalog, {
    Future<void> Function(String title)? before,
  }) {
    final List<String> asked = [];
    late final Waiting waiting;
    waiting = Waiting(
      search: (kind, wanted) async {
        asked.add(wanted.title);
        await before?.call(wanted.title);
        return catalog[wanted.title];
      },
      onFound: (kind, wanted, item) =>
          library.replace(kind, Waiting.idFor(kind, wanted), item),
      onMissing: (kind, wanted) =>
          library.setMissing(kind, Waiting.idFor(kind, wanted)),
      saved: (id) => library.wanted(id),
    );
    return (waiting, asked);
  }

  final ForeignLibrary foreign = ForeignLibrary(
    service: Service.deezer,
    tracks: [wanted('Halo'), wanted('Sel')],
    artists: const ['Ida'],
    playlists: [
      ForeignPlaylist('Route', [wanted('Sel'), wanted('Port')]),
      ForeignPlaylist('Route', [wanted('Halo')]),
    ],
  );

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('waiting');
    library = await open();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('ids', () {
    final String id = Waiting.idOfTrack(wanted('Halo'));
    expect(Waiting.owns(id), true);
    expect(Waiting.idOfTrack(wanted('Halo - Remaster 2011')), id);
    expect(
      Waiting.idOfTrack(const MusicMatch(id: 'abcdefghijk', title: '')),
      'find_v_abcdefghijk',
    );
    // The server of the app takes nothing else
    expect(RegExp(r'^[\w.=-]+$').hasMatch(id), true);
    for (final LibraryKind kind in LibraryKind.values) {
      expect(Waiting.kindOf(Waiting.idFor(kind, wanted('Halo'))), kind);
    }
  });

  test('a library is there at once, and once', () async {
    final List<String> ids = await library.addForeign(foreign);
    expect(library.lovedTracks.map((t) => t.title).toList(), ['Halo', 'Sel']);
    expect(library.artists.single.name, 'Ida');
    expect([for (final p in library.playlists) p.trackCount], [2, 1]);
    expect(library.waitingCount, 4);
    expect(library.wanted(library.lovedTracks.first.id!)!.isrc, 'FRHalo');

    // The same file again
    expect(await library.addForeign(foreign), ids);
    expect(library.lovedTracks.length, 2);
    expect(library.playlists.length, 2);
    expect(library.playlists.first.trackCount, 2);
  });

  test('a track found is found everywhere, for ever', () async {
    await library.addForeign(foreign);
    final (Waiting waiting, List<String> asked) = finder({
      'Halo': there('v1', 'Halo'),
      'Sel': there('v2', 'Sel'),
    });
    final Track halo = library.lovedTracks.first;
    expect(waiting.now(halo).id, halo.id);
    expect((await waiting.find(halo.id!) as Track).id, 'v1');
    expect(waiting.now(halo).id, 'v1');
    expect(waiting.idNow(halo.id), 'v1');
    expect(library.lovedTracks.first.id, 'v1');
    expect(library.isLoved(LibraryKind.tracks, 'v1'), true);
    expect(library.playlists.last.tracks!.single.id, 'v1');
    await waiting.find(halo.id!);
    expect(asked, ['Halo']);

    await library.flush();
    library = await open();
    expect(library.lovedTracks.first.id, 'v1');
    // Importing again does not bring the old one back
    await library.addForeign(foreign);
    expect(library.lovedTracks.map((t) => t.title).toList(), ['Halo', 'Sel']);
    expect(library.playlists.last.trackCount, 1);
  });

  test('only what is on the screen is looked for', () async {
    await library.addForeign(foreign);
    final Completer<void> network = Completer();
    final (Waiting waiting, List<String> asked) = finder(
      {},
      before: (_) => network.future,
    );
    final List<Track> rows = [
      for (int i = 0; i < 6; i++)
        Track(id: Waiting.idOfTrack(wanted('t$i')), title: 't$i'),
    ];
    rows.forEach(waiting.show);
    expect(asked, ['t0', 't1']);
    // Scrolled away before their turn
    rows.take(4).forEach(waiting.hide);
    network.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, ['t0', 't1', 't4', 't5']);
  });

  test('what plays goes first', () async {
    final Completer<void> network = Completer();
    final (Waiting waiting, List<String> asked) = finder({
      't5': there('v5', 't5'),
    }, before: (_) => network.future);
    final List<Track> rows = [
      for (int i = 0; i < 6; i++)
        Track(id: Waiting.idOfTrack(wanted('t$i')), title: 't$i'),
    ];
    rows.forEach(waiting.show);
    final Future<Object?> next = waiting.find(rows[5].id!);
    network.complete();
    expect((await next as Track).id, 'v5');
    expect(asked[2], 't5');
  });

  test('missing is not the same as no network', () async {
    await library.addForeign(foreign);
    bool isOnline = false;
    final (Waiting waiting, _) = finder(
      {},
      before: (_) async {
        if (!isOnline) throw const SocketException('no network');
      },
    );
    final String id = library.lovedTracks.first.id!;
    waiting.now(library.lovedTracks.first);
    Object? failure;
    await waiting.find(id).catchError((Object e) => failure = e);
    expect(failure, isA<SocketException>());
    expect(waiting.isMissing(id), false);
    isOnline = true;
    expect(await waiting.find(id), null);
    expect(waiting.isMissing(id), true);
    expect(library.missingTracks.single.title, 'Halo');

    // The user finds it by hand
    waiting.choose(id, there('v9', 'Halo (Live)'));
    expect(library.missingTracks, isEmpty);
    expect(library.lovedTracks.first.id, 'v9');
    expect(library.playlists.last.tracks!.single.id, 'v9');
  });

  test('two tracks that turn out to be the same', () async {
    await library.addForeign(
      ForeignLibrary(
        service: Service.other,
        tracks: [wanted('Halo'), wanted('Haloo')],
      ),
    );
    final (Waiting waiting, _) = finder({
      'Halo': there('v1', 'Halo'),
      'Haloo': there('v1', 'Halo'),
    });
    for (final Track t in library.lovedTracks) {
      await waiting.find(t.id!);
    }
    expect(library.lovedTracks.map((t) => t.id).toList(), ['v1']);
  });

  test('a copy from a phone that found more', () async {
    Map<String, dynamic> copy() => jsonDecode(jsonEncode(library.toJson()));
    await library.addForeign(foreign);
    final Map<String, dynamic> before = copy();
    final (Waiting waiting, _) = finder({'Halo': there('v1', 'Halo')});
    await waiting.find(library.lovedTracks.first.id!);
    final Map<String, dynamic> after = copy();
    await library.flush();

    final UserLibrary other = UserLibrary();
    await other.merge(before);
    expect(Waiting.owns(other.lovedTracks.first.id), true);
    await other.merge(after);
    expect(other.lovedTracks.map((t) => t.id).first, 'v1');
    expect(other.lovedTracks.length, 2);
    await other.merge(before);
    expect(other.lovedTracks.length, 2);
    expect(other.playlists.length, 2);
  });
}
