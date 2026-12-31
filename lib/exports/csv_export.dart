import '../utils/same_item.dart';
import '../utils/track_match.dart';
import 'csv_reader.dart';
import 'export_table.dart';
import 'foreign_library.dart';

/// Reads the CSV files that most tools make to move music around, and those of
/// Alchemy. One playlist by file, or all of them in one.
class CsvExport {
  final List<MusicMatch> _tracks = [];
  final List<MusicMatch> _albums = [];
  final List<String> _artists = [];
  final List<MusicMatch> _shows = [];
  final List<ForeignPlaylist> _playlists = [];
  bool _isSpotify = false;

  /// [name] is the one of the file, without its folder.
  bool add(String name, String text) {
    if (_addExportify(name, text)) return true;
    final ExportTable table = ExportTable(csvRows(text));
    if (!table.hasTracks) return false;
    final String title = _titleOf(name);
    if (!table.hasLists) {
      final List<MusicMatch> tracks = table.matches();
      if (tracks.isEmpty) return false;
      isLovedList(title)
          ? _tracks.addAll(table.loved(table.rows))
          : _playlists.add(ForeignPlaylist(title, tracks));
      return true;
    }
    _playlists.addAll(table.playlists(or: title));
    _tracks.addAll(table.loved(table.rows.where(table.isLoved)));
    for (final List<String> row in table.rows) {
      if (table.isInPlaylist(row) || table.isLoved(row)) continue;
      final MusicMatch? item = table.match(row);
      if (item == null) continue;
      switch (table.typeOf(row)) {
        case 'album':
          _albums.add(item);
        case 'artist':
          _artists.add(item.artists.firstOrNull ?? item.title);
        case 'podcast':
          _shows.add(item);
      }
    }
    return true;
  }

  /// The files of exportify.app, one for each playlist. Their headings are in the
  /// language of the page: the addresses in their cells are not.
  bool _addExportify(String name, String text) {
    final Iterable<List<String>> rows = csvRows(text).skip(1);
    final List<String>? first = rows.firstOrNull;
    if (first == null || first.length < 12) return false;
    final String kind = first[0].split(':').elementAtOrNull(1) ?? '';
    final bool areAlbums = kind == 'album' && first[2].startsWith('spotify:');
    if (!first[0].startsWith('spotify:') ||
        !areAlbums && (first.length < 17 || !_isAlbum(first[4]))) {
      return false;
    }
    _isSpotify = true;
    MusicMatch read(List<String> row) => MusicMatch(
      title: row[1],
      artists: ExportTable.splitArtists(row[3]),
      album: areAlbums ? null : row[5],
      isrc: areAlbums || row[16].isEmpty ? null : row[16],
      duration: switch (areAlbums ? null : int.tryParse(row[12])) {
        final int length when length > 0 => Duration(milliseconds: length),
        _ => null,
      },
    );
    final List<MusicMatch> items = [
      for (final List<String> row in rows)
        // Podcasts can be in a playlist, too
        if (row.length >= (areAlbums ? 4 : 17) &&
            row[1].isNotEmpty &&
            !row[0].startsWith('spotify:episode:'))
          read(row),
    ];
    final String title = _titleOf(name);
    if (areAlbums) {
      _albums.addAll(items);
    } else if (title == 'liked') {
      _tracks.addAll(items);
    } else if (items.isNotEmpty) {
      // They are all written in lower case
      _playlists.add(
        ForeignPlaylist(title[0].toUpperCase() + title.substring(1), items),
      );
    }
    return true;
  }

  static bool _isAlbum(String cell) =>
      cell.isEmpty || cell.startsWith('spotify:album:');

  static String _titleOf(String name) => name
      .replaceFirst(RegExp(r'\.csv$', caseSensitive: false), '')
      .replaceAll('_', ' ')
      .trim();

  /// Null if there was nothing.
  ForeignLibrary? get library {
    final ForeignLibrary library = ForeignLibrary(
      service: _isSpotify ? Service.spotify : Service.other,
      tracks: _tracks,
      albums: _albums,
      artists: _artists,
      playlists: _playlists,
      shows: _shows,
    );
    return library.isEmpty ? null : library;
  }
}
