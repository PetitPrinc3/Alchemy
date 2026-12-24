import 'package:html/parser.dart' show parseFragment;

import '../utils/track_match.dart';
import 'csv_reader.dart';
import 'foreign_library.dart';

/// Reads what Apple gives back about Apple Music: the archive of
/// privacy.apple.com, or the library that the Music app of a computer exports.
class AppleExport {
  static const String tracksFile = 'Apple Music Library Tracks.json';
  static const String playlistsFile = 'Apple Music Library Playlists.json';
  static const String favoritesFile = 'Apple Music - Favorites.csv';

  /// Light, and with the name of the artists: "Play Activity" has neither
  static const String historyFile =
      'Apple Music - Play History Daily Tracks.csv';
  static const List<String> files = [
    tracksFile, playlistsFile, favoritesFile, historyFile, //
  ];

  final Map<String, MusicMatch> _byId = {};
  final Set<String> _onlyInPlaylists = {};
  final List<String> _loved = [];
  final List<Map<dynamic, dynamic>> _containers = [];
  final List<MusicMatch> _favorites = [];
  final List<MusicMatch> _albums = [];
  final List<String> _artists = [];
  final List<ForeignPlaylist> _playlists = [];
  final Listens _listens = Listens();
  bool _isKnown = false;

  bool addJson(Object? json) {
    if (json is! List) return false;
    final Map<dynamic, dynamic>? first = json.whereType<Map>().firstOrNull;
    if (first == null) return false;
    if (first.containsKey('Track Identifier') && first.containsKey('Title')) {
      json.whereType<Map>().forEach(_readTrack);
    } else if (first.containsKey('Container Type')) {
      _containers.addAll(json.whereType<Map>());
    } else {
      return false;
    }
    return _isKnown = true;
  }

  void _readTrack(Map<dynamic, dynamic> track) {
    final String title = '${track['Title'] ?? ''}';
    final String type = '${track['Content Type'] ?? 'Song'}';
    if (title.isEmpty || type != 'Song') return;
    final String id = '${track['Track Identifier']}';
    final Object? length = track['Track Duration'];
    _byId[id] = MusicMatch(
      title: title,
      artists: [
        if (track['Artist'] ?? track['Album Artist'] case final String artist
            when artist.isNotEmpty)
          artist,
      ],
      album: track['Album'] as String?,
      duration: length is num && length > 0
          ? Duration(milliseconds: length.round())
          : null,
    );
    if (track['Playlist Only Track'] == true) _onlyInPlaylists.add(id);
    if (track['Favorite Status - Track'] == true ||
        '${track['Track Like Rating']}'.toLowerCase() == 'liked') {
      _loved.add(id);
    }
  }

  bool addCsv(String text) {
    final List<String> heads = csvRows(text).firstOrNull ?? const [];
    int at(String name) => heads.indexWhere((h) => h.trim() == name);
    if (heads.contains('Favorite Type') && heads.contains('Item Description')) {
      _readFavorites(text, at);
    } else if (heads.contains('Track Description') &&
        heads.contains('Date Played')) {
      _readHistory(text, at);
    } else {
      return false;
    }
    return _isKnown = true;
  }

  /// "Artist - Title". The first dash is not always the right one, but no other
  /// is more often.
  static MusicMatch? _described(String text) {
    final int dash = text.indexOf(' - ');
    return dash <= 0
        ? null
        : MusicMatch(
            title: text.substring(dash + 3).trim(),
            artists: [text.substring(0, dash).trim()],
          );
  }

  void _readFavorites(String text, int Function(String name) at) {
    final int type = at('Favorite Type');
    final int about = at('Item Description');
    final int opinion = at('Preference');
    for (final List<String> row in csvRows(text).skip(1)) {
      String cell(int i) => i < 0 ? '' : row.elementAtOrNull(i)?.trim() ?? '';
      if (cell(opinion).isNotEmpty && !cell(opinion).startsWith('LIKE')) {
        continue;
      }
      final MusicMatch? item = _described(cell(about));
      switch (cell(type).toUpperCase()) {
        case 'SONG' when item != null:
          _favorites.add(item);
        case 'ALBUM' when item != null:
          _albums.add(item);
        case 'ARTIST' when cell(about).isNotEmpty:
          _artists.add(cell(about));
      }
    }
  }

  void _readHistory(String text, int Function(String name) at) {
    final int about = at('Track Description');
    final int date = at('Date Played');
    final int count = at('Play Count');
    final int time = at('Play Duration Milliseconds');
    for (final List<String> row in csvRows(text).skip(1)) {
      String cell(int i) => i < 0 ? '' : row.elementAtOrNull(i)?.trim() ?? '';
      final MusicMatch? track = _described(cell(about));
      // "20250311"
      final DateTime? day = DateTime.tryParse(cell(date));
      if (track == null || day == null) continue;
      final int? length = int.tryParse(cell(time));
      _listens.add(
        track,
        day,
        time: length == null ? null : Duration(milliseconds: length),
        plays: int.tryParse(cell(count)) ?? 1,
      );
    }
  }

  // ---- The library exported by the Music app, or by iTunes ----

  /// An XML property list: tracks by number, then playlists of numbers.
  bool addLibraryXml(String xml) {
    final RegExp key = RegExp(
      r'<key>([^<]*)</key>\s*(?:<(\w+)>([^<]*)</\2>|<(true|false)\s*/>)',
    );
    Map<String, String> read(String dict) => {
      for (final RegExpMatch m in key.allMatches(dict))
        m[1]!: m[4] ?? _plain(m[3] ?? ''),
    };
    final int lists = xml.indexOf('<key>Playlists</key>');
    final String tracks = xml.substring(0, lists < 0 ? null : lists);
    if (!tracks.contains('<key>Tracks</key>')) return false;
    for (final RegExpMatch m in RegExp(
      r'<key>\d+</key>\s*<dict>([\s\S]*?)</dict>',
    ).allMatches(tracks)) {
      final Map<String, String> track = read(m[1]!);
      final String? id = track['Track ID'];
      final String title = track['Name'] ?? '';
      final bool isMusic =
          track['Podcast'] == null &&
          track['Movie'] == null &&
          !(track['Kind'] ?? '').contains('video');
      if (id == null || title.isEmpty || !isMusic) continue;
      final int? length = int.tryParse(track['Total Time'] ?? '');
      final MusicMatch match = _byId[id] = MusicMatch(
        title: title,
        artists: [?track['Artist']],
        album: track['Album'],
        duration: length == null ? null : Duration(milliseconds: length),
      );
      if (track['Playlist Only'] == 'true') _onlyInPlaylists.add(id);
      if (track['Loved'] == 'true' || track['Favorited'] == 'true') {
        _loved.add(id);
      }
      final int plays = int.tryParse(track['Play Count'] ?? '') ?? 0;
      final DateTime? last = DateTime.tryParse(track['Play Date UTC'] ?? '');
      if (plays > 0 && last != null) {
        _listens.add(match, last.toLocal(), plays: plays);
      }
    }
    if (lists >= 0) _readXmlPlaylists(xml.substring(lists), read);
    return _isKnown = true;
  }

  void _readXmlPlaylists(
    String xml,
    Map<String, String> Function(String) read,
  ) {
    // The items are dictionaries inside of the one of their playlist
    for (final RegExpMatch m in RegExp(
      r'<dict>\s*((?:(?!<dict>|</dict>)[\s\S])*?)<key>Playlist Items</key>\s*<array>([\s\S]*?)</array>',
    ).allMatches(xml)) {
      final Map<String, String> about = read(m[1]!);
      final bool isMadeByApple =
          about['Master'] == 'true' ||
          about['Distinguished Kind'] != null ||
          about['Folder'] == 'true';
      if (isMadeByApple) continue;
      final List<MusicMatch> tracks = [
        for (final RegExpMatch item in RegExp(
          r'<integer>(\d+)</integer>',
        ).allMatches(m[2]!))
          ?_byId[item[1]],
      ];
      if (tracks.isEmpty) continue;
      _playlists.add(ForeignPlaylist(about['Name'] ?? 'Apple Music', tracks));
    }
  }

  static String _plain(String xml) =>
      xml.contains('&') ? parseFragment(xml).text ?? xml : xml;

  /// Null if none of the files came from Apple.
  ForeignLibrary? get library {
    if (!_isKnown) return null;
    List<MusicMatch> tracksOf(Map<dynamic, dynamic> container) => [
      for (final Object? id
          in container['Playlist Item Identifiers'] as List? ?? const [])
        ?_byId['$id'],
    ];
    final Map<String, MusicMatch> loved = {};
    void love(MusicMatch track) => loved.putIfAbsent(
      trackKey(track.title, track.artists.firstOrNull),
      () => track,
    );
    for (final String id in _loved) {
      love(_byId[id]!);
    }
    for (final Map container in _containers) {
      if (container['Container Type'] == 'Favorites Playlist') {
        tracksOf(container).forEach(love);
      }
    }
    _favorites.forEach(love);
    final List<MusicMatch> added = [
      for (final MapEntry(key: id, value: track) in _byId.entries)
        if (!_onlyInPlaylists.contains(id)) track,
    ];
    return ForeignLibrary(
      service: Service.apple,
      // Many never touch the heart: their library is what they love
      tracks: loved.isEmpty ? added : loved.values.toList(),
      albums: _albums,
      artists: _artists,
      playlists: [
        if (loved.isNotEmpty && added.isNotEmpty)
          ForeignPlaylist('Apple Music', added),
        ..._playlists,
        for (final Map container in _containers)
          if (container['Container Type'] == 'Playlist')
            if (tracksOf(container) case final List<MusicMatch> tracks
                when tracks.isNotEmpty)
              ForeignPlaylist('${container['Title'] ?? 'Apple Music'}', tracks),
      ],
      listens: _listens,
    );
  }
}
