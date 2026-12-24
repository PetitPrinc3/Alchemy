import 'dart:convert';
import 'dart:typed_data';

import 'package:alchemy/api/definitions.dart';
import 'package:alchemy/api/library_csv.dart';
import 'package:alchemy/api/user_library.dart';
import 'package:alchemy/exports/export_reader.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('what is exported can be imported again', () async {
    Track track(String id, String title, List<String> artists) => Track(
      id: id,
      title: title,
      album: Album(title: 'Marée'),
      artists: [for (final String a in artists) Artist(name: a)],
    );
    final UserLibrary library = UserLibrary();
    await library.setLoved(
      LibraryKind.tracks,
      track('v1', 'Halo, "encore"', ['Ida Ström', 'Olga']),
      true,
    );
    await library.setLoved(
      LibraryKind.albums,
      Album(
        id: 'MPREb_1',
        title: 'Lilas',
        artists: [Artist(name: 'Mina')],
      ),
      true,
    );
    await library.setLoved(
      LibraryKind.artists,
      Artist(id: 'UC1', name: 'Hublot'),
      true,
    );
    await library.createPlaylist('Route', [
      track('v2', 'Sel', ['Anouk']),
      track('v1', 'Halo, "encore"', ['Ida Ström', 'Olga']),
    ]);
    final String csv = libraryToCsv(library);
    expect(csv.contains('https://music.youtube.com/watch?v=v1'), true);

    final ForeignLibrary read = readExports([
      ('alchemy.csv', Uint8List.fromList(utf8.encode(csv))),
    ]);
    expect(read.tracks.single.title, 'Halo, "encore"');
    expect(read.tracks.single.artists, ['Ida Ström', 'Olga']);
    expect(read.albums.single.title, 'Lilas');
    expect(read.artists, ['Hublot']);
    expect(read.playlists.single.title, 'Route');
    expect(
      [for (final t in read.playlists.single.tracks) t.title],
      ['Sel', 'Halo, "encore"'],
    );
  });
}
