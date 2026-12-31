/// Reads what Deezer gives to its users: the pages of public playlists, and the
/// file with their personal data. Nobody has to sign in for either.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' show Document, Element;
import 'package:html/parser.dart' show parse;

import '../utils/track_match.dart';
import 'export_table.dart';
import 'foreign_library.dart';
import 'xlsx_reader.dart';

/// The id of a playlist, from its link. Null if it is not one.
String? deezerPlaylistOf(String link) {
  final Uri? uri = Uri.tryParse(link.trim());
  if (uri == null || !RegExp(r'(^|\.)deezer\.com$').hasMatch(uri.host)) {
    return null;
  }
  final List<String> path = uri.pathSegments;
  final int at = path.indexOf('playlist');
  final String? id = at < 0 ? null : path.elementAtOrNull(at + 1);
  return id != null && RegExp(r'^\d+$').hasMatch(id) ? id : null;
}

/// Short links lead to the ones above.
bool isDeezerShortLink(String link) =>
    Uri.tryParse(link.trim())?.host == 'link.deezer.com';

/// Reads the page `www.deezer.com/en/playlist/ID`. It only has the first tracks
/// of a long playlist: 40 in December 2026.
ForeignPlaylist parseDeezerPage(String html) {
  final Map<dynamic, dynamic>? page = _stateOf(html);
  final Object? songs = page?['SONGS'];
  if (page == null || songs is! Map || songs['data'] is! List) {
    return _parseTable(html);
  }
  final List<MusicMatch> tracks = [
    for (final Object? song in songs['data'] as List)
      if (song is Map && song['SNG_TITLE'] != null)
        MusicMatch(
          title: [
            song['SNG_TITLE'],
            song['VERSION'],
          ].where((t) => t != null && t != '').join(' '),
          artists: [
            for (final Object? artist in song['ARTISTS'] as List? ?? const [])
              if (artist is Map && artist['ART_NAME'] != null)
                '${artist['ART_NAME']}',
            if (song['ARTISTS'] is! List && song['ART_NAME'] != null)
              '${song['ART_NAME']}',
          ],
          isrc: song['ISRC'] as String?,
          duration: switch (int.tryParse('${song['DURATION']}')) {
            final int seconds when seconds > 0 => Duration(seconds: seconds),
            _ => null,
          },
        ),
  ];
  return ForeignPlaylist(
    '${(page['DATA'] as Map?)?['TITLE'] ?? 'Deezer'}',
    tracks,
    total: int.tryParse('${songs['total']}'),
  );
}

/// What the scripts of the page work with.
Map<dynamic, dynamic>? _stateOf(String html) {
  final int at = html.indexOf('window.__DZR_APP_STATE__');
  final int from = at < 0 ? -1 : html.indexOf('{', at);
  final int to = from < 0 ? -1 : html.indexOf('</script>', from);
  if (to < 0) return null;
  final String json = html.substring(from, to).trim();
  try {
    return jsonDecode(
          json.endsWith(';') ? json.substring(0, json.length - 1) : json,
        )
        as Map<dynamic, dynamic>;
  } on FormatException {
    return null;
  }
}

/// The same from what is on screen, for the day when the scripts change.
ForeignPlaylist _parseTable(String html) {
  final Document page = parse(html);
  List<String> links(Element row, String kind) => [
    for (final Element link in row.querySelectorAll('a[href*="/$kind/"]'))
      if (link.text.trim().isNotEmpty) link.text.trim(),
  ];
  final RegExp length = RegExp(r'^\s*(\d{1,3}):(\d{2})\s*$');
  final List<MusicMatch> tracks = [];
  for (final Element row in page.querySelectorAll('tr')) {
    final String? title = links(row, 'track').firstOrNull;
    if (title == null) continue;
    final RegExpMatch? time = [
      for (final Element cell in row.querySelectorAll('*'))
        ?length.firstMatch(cell.text),
    ].lastOrNull;
    tracks.add(
      MusicMatch(
        title: title,
        artists: links(row, 'artist'),
        duration: time == null
            ? null
            : Duration(
                minutes: int.parse(time[1]!),
                seconds: int.parse(time[2]!),
              ),
      ),
    );
  }
  if (tracks.isEmpty) {
    throw const FormatException('No playlist on this page of Deezer');
  }
  final String? total = RegExp(
    r'(\d+)\s+tracks?\b',
  ).firstMatch(page.body?.text ?? '')?[1];
  return ForeignPlaylist(
    page
            .querySelector('meta[property="og:title"]')
            ?.attributes['content']
            ?.trim() ??
        'Deezer',
    tracks,
    total: total == null ? null : int.parse(total),
  );
}

/// Reads the file of personal data: its name ends in .xlsx, and it has one sheet
/// for each kind of data. The other sheets hold addresses, payments and devices:
/// they are not even opened.
ForeignLibrary readDeezerExport(Uint8List bytes) {
  const List<String> wanted = [
    'favoriteSong', 'favoriteAlbum', 'favoriteArtist', 'favoritePodcast', //
    'playlistCreated', 'listeningHistory',
  ];
  // "8_favoriteSong": the number may change
  bool isSheet(String sheet, String name) =>
      sheet.toLowerCase().endsWith(name.toLowerCase());
  final Map<String, List<List<String>>> sheets = readXlsx(
    bytes,
    wanted: (sheet) => wanted.any((name) => isSheet(sheet, name)),
  );
  ExportTable table(String name) => ExportTable(
    sheets.entries
        .firstWhere(
          (s) => isSheet(s.key, name),
          orElse: () => const MapEntry('', []),
        )
        .value,
  );

  final ExportTable history = table('listeningHistory');
  final Listens listens = Listens();
  String? previous;
  for (final List<String> row in history.rows) {
    final MusicMatch? track = history.match(row);
    final DateTime? at = history.date(row);
    if (track == null || at == null) continue;
    // The same listen comes once for each artist of the track
    final String listen = '$at ${track.isrc ?? track.title}';
    if (listen == previous) continue;
    previous = listen;
    listens.add(track, at, time: history.seconds(row));
  }
  final ExportTable songs = table('favoriteSong');
  final ExportTable playlists = table('playlistCreated');
  return ForeignLibrary(
    service: Service.deezer,
    // Neither a date nor an order: this sheet is not sorted
    unordered: [
      ...songs.loved(songs.rows),
      ...playlists.loved(playlists.rows.where(playlists.isLoved)),
    ],
    albums: table('favoriteAlbum').matches(),
    artists: table('favoriteArtist').names(),
    shows: [
      for (final String name in table('favoritePodcast').names())
        MusicMatch(title: name),
    ],
    playlists: playlists.playlists(or: 'Deezer'),
    listens: listens,
  );
}
