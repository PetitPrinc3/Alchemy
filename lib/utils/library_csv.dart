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
  final int seconds = int.tryParse('${song['DURATION']}') ?? 0;
  return [
    title,
    // A comma can be part of a name: "Tyler, The Creator"
    names.isEmpty ? song['ART_NAME'] : names.join('; '),
    song['ALB_TITLE'],
    playlist,
    playlist == null ? 'Favorite' : 'Playlist',
    song['ISRC'],
    seconds > 0 ? seconds * 1000 : null,
  ];
}

List<Object?> albumRow(String title, String? artist) =>
    [title, artist, title, null, 'Album', null, null];

List<Object?> artistRow(String name) =>
    [name, name, null, null, 'Artist', null, null];

List<Object?> podcastRow(String name, String? author) =>
    [name, author ?? '', null, null, 'Podcast', null, null];
