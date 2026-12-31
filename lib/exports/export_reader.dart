import 'dart:convert';
import 'dart:typed_data';

import 'apple_export.dart';
import 'csv_export.dart';
import 'deezer_export.dart';
import 'foreign_library.dart';
import 'spotify_export.dart';
import 'youtube_export.dart';
import 'zip_reader.dart';

/// Reads the files that a service gives to its users, zipped or not. Nobody has
/// to say which service: what they hold tells.
///
/// Throws a [FormatException] if there is no music in them.
ForeignLibrary readExports(List<(String name, Uint8List bytes)> files) {
  final _Reader reader = _Reader();
  for (final (String name, Uint8List bytes) in files) {
    reader.add(name, bytes);
  }
  return reader.library ?? (throw const FormatException('No music in there'));
}

class _Reader {
  final SpotifyExport _spotify = SpotifyExport();
  final AppleExport _apple = AppleExport();
  final YouTubeExport _youtube = YouTubeExport();
  final CsvExport _csv = CsvExport();
  ForeignLibrary? _deezer;

  /// Zipped in one another: three times at Apple
  static const int _deepest = 4;

  void add(String path, Uint8List bytes, [int depth = 0]) {
    final String name = path.split(RegExp(r'[/\\]')).last;
    if (name.startsWith('.') || name.startsWith('__MACOSX')) return;
    if (ZipReader.isZip(bytes)) return _addArchive(name, bytes, depth);
    final String lower = name.toLowerCase();
    if (lower.endsWith('.json')) {
      _addJson(utf8.decode(bytes, allowMalformed: true));
    } else if (lower.endsWith('.xml')) {
      _apple.addLibraryXml(utf8.decode(bytes, allowMalformed: true));
    } else {
      // Phones like to change the end of the names
      final String text = utf8.decode(bytes, allowMalformed: true);
      final String start = text.trimLeft();
      if (start.startsWith('<')) {
        _apple.addLibraryXml(text);
      } else if (start.startsWith('[') || start.startsWith('{')) {
        _addJson(text);
      } else {
        _apple.addCsv(text) ||
            _youtube.addCsv(name, text) ||
            _csv.add(name, text);
      }
    }
  }

  void _addArchive(String name, Uint8List bytes, int depth) {
    final ZipReader zip = ZipReader(bytes);
    // A spreadsheet is a ZIP file too
    if (zip.names.contains('xl/workbook.xml')) {
      _deezer = readDeezerExport(bytes);
      return;
    }
    if (depth >= _deepest) return;
    for (final String path in zip.names) {
      if (!_isWorthReading(path)) continue;
      final Uint8List? content = zip.read(path);
      if (content != null) add(path, content, depth + 1);
    }
  }

  /// Archives also hold payments, addresses, messages... None of our business.
  static bool _isWorthReading(String path) {
    final String name = path.split('/').last.toLowerCase();
    if (name.endsWith('.xlsx')) return true;
    if (path.contains('Apple')) {
      // "Apple_Media_Services.zip", then "Apple Music Library Tracks.json.zip"
      return (name.endsWith('.zip') && !path.contains('/')) ||
          name.startsWith('apple_media_services') ||
          AppleExport.files.any((f) => name.startsWith(f.toLowerCase()));
    }
    return switch (name.split('.').last) {
      'json' => RegExp(
        r'librar|playlist|histor|bibliothe|verlauf|storico',
      ).hasMatch(name),
      'csv' => true,
      'zip' => true,
      _ => false,
    };
  }

  void _addJson(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return;
    }
    _spotify.add(json) || _apple.addJson(json) || _youtube.addJson(json);
  }

  ForeignLibrary? get library {
    final List<ForeignLibrary> found = [
      for (final ForeignLibrary? library in [
        _deezer, _spotify.library, _apple.library, _youtube.library, //
        _csv.library,
      ])
        if (library != null && !library.isEmpty) library,
    ];
    return found.length > 1
        ? ForeignLibrary.together(found)
        : found.firstOrNull;
  }
}
