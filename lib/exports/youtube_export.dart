import '../utils/text_search.dart';
import '../utils/track_match.dart';
import 'csv_reader.dart';
import 'foreign_library.dart';

/// Reads what Google Takeout gives about YouTube Music. The names of its files
/// and folders are in the language of the account: only their headings are not.
class YouTubeExport {
  final List<MusicMatch> _library = [];
  final Map<String, List<String>> _playlists = {};
  final Listens _listens = Listens();
  bool _isKnown = false;

  static final RegExp _videoId = RegExp(r'^[\w-]{11}$');

  /// [name] is the one of the file, without its folder. The headings are in the
  /// language of the account: the ids of the videos give it away.
  bool addCsv(String name, String text) {
    final List<List<String>> start = csvRows(text).take(2).toList();
    if (start.isEmpty) return false;
    final bool isEnglish = start.first.first.trim() == 'Video ID';
    final bool hasIds =
        start.length == 2 && _videoId.hasMatch(start.last.first.trim());
    final int columns = start.first.length;
    // An id, then a title, an album and one column for each artist
    if (columns >= 4 && hasIds) {
      _readLibrary(text);
    } else if (columns == 2 &&
        (isEnglish ||
            hasIds && DateTime.tryParse(start.last.last.trim()) != null)) {
      _readPlaylist(name, text);
    } else {
      return false;
    }
    return _isKnown = true;
  }

  void _readLibrary(String text) {
    for (final List<String> row in csvRows(text).skip(1)) {
      final List<String> cells = [for (final String c in row) c.trim()];
      if (cells.length < 2 || !_videoId.hasMatch(cells.first)) continue;
      final String album = cells.elementAtOrNull(2) ?? '';
      _library.add(
        MusicMatch(
          id: cells.first,
          title: cells[1],
          artists: cells.skip(3).where((a) => a.isNotEmpty).toList(),
          album: album.isEmpty ? null : album,
        ),
      );
    }
  }

  static const Set<String> _notMusic = {
    'watch later', 'a regarder plus tard', 'regarder plus tard', //
    'ver mas tarde', 'spater ansehen', 'guarda piu tardi',
  };

  static final RegExp _around = RegExp(
    r'\.csv$|[- ]vid[eé]os(?=\.csv$)|^v[ií]d[eé]os d[aeiu]l?l?a? (lista de reproducción|playlist) ',
    caseSensitive: false,
  );

  void _readPlaylist(String name, String text) {
    // "Road trip-videos.csv", or "Vídeos da playlist Road trip.csv"
    final String title = name.replaceAll(_around, '').trim();
    if (_notMusic.contains(normalizeText(title))) return;
    (_playlists[title] ??= []).addAll([
      for (final List<String> row in csvRows(text).skip(1))
        if (row.first.trim() case final String video
            when _videoId.hasMatch(video))
          video,
    ]);
  }

  /// "watch-history.json": videos and music together.
  bool addJson(Object? json) {
    if (json is! List) return false;
    final List<Map<dynamic, dynamic>> plays = [
      for (final Object? play in json)
        if (play is Map && play['header'] != null) play,
    ];
    if (plays.isEmpty) return false;
    final List<(String, String, Map<dynamic, dynamic>)> music = [
      for (final Map play in plays)
        if ('${play['header']}'.contains('YouTube Music'))
          if (Uri.tryParse('${play['titleUrl'] ?? ''}')?.queryParameters['v']
              case final String id when _videoId.hasMatch(id))
            (id, '${play['title'] ?? ''}', play),
    ];
    // "Watched Halo", in the language of the account: what all of them have
    final (String before, String after) = _shared([
      for (final (_, String title, _) in music) title,
    ]);
    for (final (String id, String title, Map<dynamic, dynamic> play) in music) {
      final DateTime? at = DateTime.tryParse('${play['time']}');
      if (at == null) continue;
      final Object? by = (play['subtitles'] as List?)?.firstOrNull;
      _listens.add(
        MusicMatch(
          id: id,
          title: title.substring(before.length, title.length - after.length),
          artists: [
            if (by is Map && by['name'] != null)
              '${by['name']}'.replaceFirst(RegExp(r' - Topic$'), ''),
          ],
        ),
        at.toLocal(),
      );
    }
    return _isKnown = true;
  }

  /// What they all start with, and what they all end with.
  static (String, String) _shared(List<String> titles) {
    if (titles.toSet().length < 3) return ('', '');
    String before = titles.first;
    String after = titles.first;
    for (final String title in titles) {
      int i = 0;
      while (i < before.length && i < title.length && before[i] == title[i]) {
        i++;
      }
      before = before.substring(0, i);
      int j = 0;
      while (j < after.length &&
          j < title.length &&
          after[after.length - 1 - j] == title[title.length - 1 - j]) {
        j++;
      }
      after = after.substring(after.length - j);
    }
    // Whole words: "Watched T" when every title starts with a T
    before = before.substring(0, before.lastIndexOf(RegExp(r'[\s"«“「]')) + 1);
    final int word = after.indexOf(RegExp(r'[\s"»”」]'));
    after = word < 0 ? '' : after.substring(word);
    final bool isTooMuch = titles.any(
      (t) => t.length <= before.length + after.length,
    );
    return isTooMuch ? ('', '') : (before, after);
  }

  /// Null if none of the files came from YouTube.
  ForeignLibrary? get library {
    if (!_isKnown) return null;
    final Map<String?, MusicMatch> known = {
      for (final HeardTrack heard in _listens.tracks.values)
        heard.track.id: heard.track,
      for (final MusicMatch track in _library) track.id: track,
    };
    return ForeignLibrary(
      service: Service.youtube,
      tracks: _library,
      playlists: [
        for (final MapEntry(key: title, value: ids) in _playlists.entries)
          if (ids.isNotEmpty)
            ForeignPlaylist(title, [
              for (final String id in ids)
                known[id] ?? MusicMatch(id: id, title: ''),
            ]),
      ],
      listens: _listens,
    );
  }
}
