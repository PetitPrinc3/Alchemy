/// A library as the tools that move music around read it, Alchemy 3 among them:
/// the name of each thing, never any sound.
library;

const List<String> _heads = [
  'Track name',
  'Artist name',
  'Album',
  'Playlist name',
  'Type',
  'ISRC',
  'Duration (ms)',
];

String _cell(Object? value) => '"${'${value ?? ''}'.replaceAll('"', '""')}"';

String libraryCsv(List<List<Object?>> rows) => [
      for (final List<Object?> row in [_heads, ...rows])
        '${row.map(_cell).join(',')}\r\n',
    ].join();

/// A track, as the pages of Deezer describe it. In a playlist, or loved without
/// one. Null if it no longer has a name.
List<Object?>? trackRow(Map<dynamic, dynamic> song, {String? playlist}) {
  final String title = [song['SNG_TITLE'], song['VERSION']]
      .where((part) => part != null && part != '')
      .join(' ');
  if (title.isEmpty) return null;
  final Object? artists = song['ARTISTS'];
  final List<String> names = [
    if (artists is List)
      for (final Object? artist in artists)
        if (artist is Map && artist['ART_NAME'] != null)
          '${artist['ART_NAME']}',
  ];
  return namedRow(
    title: title,
    artists: names.isEmpty ? ['${song['ART_NAME'] ?? ''}'] : names,
    album: song['ALB_TITLE']?.toString(),
    playlist: playlist,
    isrc: song['ISRC']?.toString(),
    duration: Duration(seconds: int.tryParse('${song['DURATION']}') ?? 0),
  );
}

/// A track that the app itself knows.
List<Object?> namedRow({
  required String title,
  required List<String> artists,
  String? album,
  String? playlist,
  String? isrc,
  Duration duration = Duration.zero,
}) =>
    [
      title,
      // A comma can be part of a name: "Tyler, The Creator"
      artists.join('; '),
      album,
      playlist,
      playlist == null ? 'Favorite' : 'Playlist',
      isrc,
      duration > Duration.zero ? duration.inMilliseconds : null,
    ];

List<Object?> albumRow(String title, String? artist) =>
    [title, artist, title, null, 'Album', null, null];

List<Object?> artistRow(String name) =>
    [name, name, null, null, 'Artist', null, null];

List<Object?> podcastRow(String name, String? author) =>
    [name, author ?? '', null, null, 'Podcast', null, null];

/// All of them, from Deezer and from the phone. An album or a podcast is there
/// once, and two playlists with the same name stay apart: a file only tells them
/// by their name.
class LibraryRows {
  final List<List<Object?>> _rows = [];
  final Set<String> _titles = {};
  final Set<String> _known = {};

  bool get isEmpty => _rows.isEmpty;

  void add(Iterable<List<Object?>> rows) =>
      _rows.addAll(rows.where((row) => '${row.first ?? ''}'.isNotEmpty));

  void addOnce(List<Object?> row) {
    final String key = [row[4], row[0], row[1]].join('|').toLowerCase();
    if (_known.add(key)) add([row]);
  }

  /// A name for a playlist, that no other one has.
  String titleFor(String? wanted) {
    final String title = (wanted ?? '').trim();
    final String first = title.isEmpty ? 'Playlist' : title;
    String free = first;
    for (int i = 2; !_titles.add(free.toLowerCase()); i++) {
      free = '$first ($i)';
    }
    return free;
  }

  @override
  String toString() => libraryCsv(_rows);
}
