import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alchemy/exports/deezer_export.dart';
import 'package:alchemy/exports/export_reader.dart';
import 'package:alchemy/exports/foreign_library.dart';
import 'package:alchemy/utils/track_match.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_writer.dart';

void main() {
  test('links', () {
    for (final (String link, String? id) in [
      ('https://www.deezer.com/fr/playlist/1234567', '1234567'),
      ('https://deezer.com/playlist/1234567?utm_source=app', '1234567'),
      ('https://www.deezer.com/fr/album/302127', null),
      ('https://www.deezer.com.evil.com/playlist/1', null),
      ('halo', null),
    ]) {
      expect(deezerPlaylistOf(link), id, reason: link);
    }
    expect(isDeezerShortLink('https://link.deezer.com/s/abc'), true);
  });

  test('the page of a playlist', () {
    final ForeignPlaylist playlist = parseDeezerPage('''
<html><script>window.__DZR_APP_STATE__ = {"DATA":{"TITLE":"Route"},"SONGS":{"data":[
{"SNG_TITLE":"Halo","VERSION":"(Live)","ARTISTS":[{"ART_NAME":"Ida"},{"ART_NAME":"Olga"}],"ISRC":"FRZ119900123","DURATION":"200"},
{"SNG_TITLE":"Sel","ART_NAME":"Anouk","DURATION":"0"}],"total":120}}</script></html>''');
    expect(playlist.title, 'Route');
    expect(playlist.tracks.first.title, 'Halo (Live)');
    expect(playlist.tracks.first.artists, ['Ida', 'Olga']);
    expect(playlist.tracks.first.duration, const Duration(seconds: 200));
    expect(playlist.tracks.last.artists, ['Anouk']);
    expect(playlist.tracks.last.duration, null);
    expect(playlist.isCut, true);
    expect(() => parseDeezerPage('<html></html>'), throwsA(isA<FormatException>()));
  });

  test('the page of a playlist, without its scripts', () {
    final ForeignPlaylist playlist = parseDeezerPage('''
<html><head><meta property="og:title" content="Route"></head><body>
<h1>Route</h1><p>100 tracks - 5 h 18 min</p><table>
<tr><td>02</td><td><a href="/en/track/1">Halo (Live 12:30)</a></td>
<td><a href="https://www.deezer.com/en/artist/2">Ida</a></td>
<td><a href="/en/album/3">Marée</a></td><td>04:01</td></tr>
<tr><th>Title</th></tr></table></body></html>''');
    expect(playlist.title, 'Route');
    expect(playlist.tracks.single.title, 'Halo (Live 12:30)');
    expect(playlist.tracks.single.artists, ['Ida']);
    expect(playlist.tracks.single.duration,
        const Duration(minutes: 4, seconds: 1));
    expect(playlist.total, 100);
  });

  test('the file of personal data', () {
    final ForeignLibrary export = readDeezerExport(
        File('test/data/deezer_export.xlsx').readAsBytesSync());
    // Nothing in this file says when they were loved
    expect(export.tracks, isEmpty);
    expect(export.lovedCount, 2);
    final MusicMatch sun =
        export.unordered.singleWhere((t) => t.title == 'Soleil froid');
    expect(sun.artists, ['Ida Ström']);
    expect(sun.isrc, 'FRZ119900123');
    expect(export.albums.single.title, 'Marée haute');
    expect(export.albums.single.artists, ['Olga Verne']);
    expect(export.artists, ['Ida Ström', 'Hublot & Cie']);
    expect(export.playlists.map((p) => p.title).toList(), ['Route', 'Mer']);
    expect(export.playlists.first.tracks.length, 2);
    expect(() => readDeezerExport(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<FormatException>()));
  });

  test('the sheets of the file of December 2026', () {
    final Uint8List book = _book({
      '1_creationData': [
        ['Email'],
        ['ida@example.com'],
      ],
      '4_favoriteArtist': [
        ['Artist Name', 'Link'],
        ['Hublot & Cie', 'www.deezer.com/artist/1'],
      ],
      '6_favoritePodcast': [
        ['Podcast Title', 'Link'],
        ['Le Quai', 'www.deezer.com/show/1'],
      ],
      '8_favoriteSong': [
        ['Song Title', 'Artists', 'Album Title', 'ISRC', 'Link'],
        ['Halo', 'Ida Ström, Olga', 'Marée', 'FRZ119900123', 'www.deezer.com/track/1'],
      ],
      '10_listeningHistory': [
        ['Song Title', 'Artist', 'ISRC', 'Album Title', 'IP Address', 'Listening Time', 'Platform Name', 'Platform Model', 'Date'],
        ['Halo', 'Ida Ström', 'FRZ119900123', 'Marée', '1.2.3.4', '200', 'android', 'x', '2024-10-24 23:00:00'],
        ['Halo', 'Olga', 'FRZ119900123', 'Marée', '1.2.3.4', '200', 'android', 'x', '2024-10-24 23:00:00'],
        ['Sel', 'Anouk', '', 'Sel', '1.2.3.4', '4', 'android', 'x', '2025-01-01 10:00:00'],
      ],
      '11_playlistCreated': [
        ['Playlist Title', 'Playlist Link', 'Status', 'Song Title', 'Artists', 'Album Title', 'ISRC', 'Track Link'],
        ['Soir', 'www.deezer.com/playlist/1', 'Public', 'Halo', 'Ida Ström', 'Marée', '', 'www.deezer.com/track/1'],
        ['Soir', 'www.deezer.com/playlist/2', 'Private', 'Sel', 'Anouk', 'Sel', '', 'www.deezer.com/track/2'],
        ['Soir', 'www.deezer.com/playlist/1', 'Public', 'Port', 'Olga', 'Port', '', 'www.deezer.com/track/3'],
      ],
    });
    final ForeignLibrary library = readExports([('deezer-data_1.xlsx', book)]);
    expect(library.service, Service.deezer);
    expect(library.unordered.single.artists, ['Ida Ström', 'Olga']);
    expect(library.unordered.single.album, 'Marée');
    expect(library.artists, ['Hublot & Cie']);
    expect(library.shows.single.title, 'Le Quai');
    // Two playlists with the same name
    expect([for (final p in library.playlists) p.tracks.length], [2, 1]);
    expect(library.playlists.first.tracks.last.title, 'Port');
    expect(library.listens!.plays, 1);
    expect(library.listens!.months['2025-01'], Heard(0, 4));
  });

  test('headings in French', () {
    final ForeignLibrary library = readDeezerExport(_book({
      '8_favoriteSong': [
        ['Titre du morceau', 'Artistes', "Titre de l'album", 'ISRC', 'Lien'],
        ['Halo', 'Ida Ström', 'Marée', 'FRZ119900123', 'www.deezer.com/track/1'],
      ],
      '10_listeningHistory': [
        ['Titre du morceau', 'Artiste', 'ISRC', "Titre de l'album", 'Adresse IP', "Durée d'écoute", 'Plateforme', 'Modèle', "Date d'écoute"],
        ['Halo', 'Ida Ström', '', 'Marée', '1.2.3.4', '200', 'android', 'x', '45589.5'],
      ],
    }));
    expect(library.unordered.single.title, 'Halo');
    expect(library.unordered.single.album, 'Marée');
    expect(library.listens!.months, {'2024-10': Heard(1, 200)});
  });

  test('chosen with the file of Alchemy 2, which knows the order', () {
    final Uint8List book = _book({
      '5_favoriteAlbum': [
        ['Album Title', 'Artist', 'UPC', 'Link'],
        ['Marée', 'Ida Ström', '', ''],
      ],
      '6_favoritePodcast': [
        ['Podcast Name', 'Link'],
        ['Le Quai', ''],
      ],
      '8_favoriteSong': [
        ['Song Title', 'Artists', 'Album Title', 'ISRC', 'Link'],
        ['Vent', 'Olga', 'Vent', 'C', ''],
        ['Sel', 'Anouk', 'Sel', 'B', ''],
        ['Halo', 'Ida Ström, Olga', 'Marée', 'A', ''],
      ],
      '10_listeningHistory': [
        ['Song Title', 'Artist', 'ISRC', 'Album Title', 'IP Address', 'Listening Time', 'Platform Name', 'Platform Model', 'Date'],
        ['Halo', 'Ida Ström', 'A', 'Marée', '1.2.3.4', '200', 'android', 'x', '2024-10-24 23:00:00'],
      ],
      '11_playlistCreated': [
        ['Playlist Title', 'Playlist Link', 'Status', 'Song Title', 'Artists', 'Album Title', 'ISRC', 'Track Link'],
        ['Soir', 'www.deezer.com/playlist/1', 'Public', 'Halo', 'Ida Ström', 'Marée', 'A', ''],
        ['Matin', 'www.deezer.com/playlist/2', 'Public', 'Sel', 'Anouk', 'Sel', 'B', ''],
      ],
    });
    final Uint8List csv = utf8.encode('''
Track name,Artist name,Album,Playlist name,Type,ISRC
Halo,Ida Ström; Olga,Marée,,Favorite,A
Sel,Anouk,Sel,,Favorite,B
Halo,Ida Ström,Marée,Soir,Playlist,A
Marée,Ida Ström,Marée,,Album,
Le Quai,Radio 1,,,Podcast,''');
    for (final files in [
      [('deezer-data_1.xlsx', book), ('alchemy_library.csv', csv)],
      [('alchemy_library.csv', csv), ('deezer-data_1.xlsx', book)],
    ]) {
      final ForeignLibrary library = readExports(files);
      // Latest first
      expect([for (final t in library.tracks) t.title], ['Sel', 'Halo']);
      expect([for (final t in library.unordered) t.title], ['Vent']);
      expect(library.lovedCount, 3);
      expect(library.albums.length, 1);
      expect(library.shows.length, 1);
      expect({for (final p in library.playlists) p.title}, {'Soir', 'Matin'});
      expect(library.playlists.length, 2);
      expect(library.listens!.plays, 1);
    }
  });
}

Uint8List _book(Map<String, List<List<String>>> sheets) {
  const String from = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  final List<String> names = sheets.keys.toList();
  String cell(int column, int row, String text) =>
      '<c r="${String.fromCharCode(65 + column)}${row + 1}" t="inlineStr"><is><t>'
      '${text.replaceAll('&', '&amp;')}</t></is></c>';
  return writeZip({
    'xl/workbook.xml': '<workbook><sheets>${[
      for (final (int i, String name) in names.indexed)
        '<sheet name="$name" sheetId="${i + 1}" r:id="rId$i"/>',
    ].join()}</sheets></workbook>',
    'xl/_rels/workbook.xml.rels': '<Relationships>${[
      for (int i = 0; i < names.length; i++)
        '<Relationship Id="rId$i" Type="$from/worksheet" Target="/xl/worksheets/sheet$i.xml"/>',
    ].join()}</Relationships>',
    for (final (int i, List<List<String>> rows) in sheets.values.indexed)
      'xl/worksheets/sheet$i.xml': '<worksheet><sheetData>${[
        for (final (int r, List<String> row) in rows.indexed)
          '<row r="${r + 1}">${[
            for (final (int c, String text) in row.indexed) cell(c, r, text),
          ].join()}</row>',
      ].join()}</sheetData></worksheet>',
  });
}
