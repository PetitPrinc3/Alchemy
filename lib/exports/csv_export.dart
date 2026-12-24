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
  final List<ForeignPlaylist> _playlists = [];

  /// [name] is the one of the file, without its folder.
  bool add(String name, String text) {
    final ExportTable table = ExportTable(csvRows(text));
    if (!table.hasTracks) return false;
    final List<ForeignPlaylist> playlists = table.playlists(or: _titleOf(name));
    if (playlists.isEmpty) {
      final List<MusicMatch> tracks = table.matches();
      if (tracks.isEmpty) return false;
      _playlists.add(ForeignPlaylist(_titleOf(name), tracks));
      return true;
    }
    _playlists.addAll(playlists);
    for (final List<String> row in table.rows) {
      if (table.isInPlaylist(row)) continue;
      final MusicMatch? item = table.match(row);
      if (item == null) continue;
      switch (table.typeOf(row)) {
        case 'album':
          _albums.add(item);
        case 'artist':
          _artists.add(item.artists.firstOrNull ?? item.title);
        default:
          _tracks.add(item);
      }
    }
    return true;
  }

  static String _titleOf(String name) => name
      .replaceFirst(RegExp(r'\.csv$', caseSensitive: false), '')
      .replaceAll('_', ' ')
      .trim();

  /// Null if there was nothing.
  ForeignLibrary? get library {
    final ForeignLibrary library = ForeignLibrary(
      service: Service.other,
      tracks: _tracks,
      albums: _albums,
      artists: _artists,
      playlists: _playlists,
    );
    return library.isEmpty ? null : library;
  }
}
