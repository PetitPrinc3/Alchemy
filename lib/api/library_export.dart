import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/library_csv.dart';
import 'cache.dart';
import 'deezer.dart';
import 'offline_library.dart';
import 'own_library.dart';
import 'phone_library.dart';

/// Deezer did not give a part of the library.
class ExportFailure implements Exception {
  const ExportFailure(this.what);

  final String what;

  @override
  String toString() => 'Not read: $what';
}

/// The library of the user, in one file: favorites, playlists, albums, artists
/// and podcasts of their Deezer account, that they get without waiting for days,
/// and what only this phone has.
class LibraryExport {
  LibraryExport({this.onProgress});

  /// Playlists read, out of how many
  final void Function(int done, int total)? onProgress;

  /// Playlists that could not be read, for the user to know
  final List<String> missing = [];

  /// At the same time: a library can have hundreds of playlists
  static const int _atOnce = 3;

  final LibraryRows _rows = LibraryRows();

  /// What was read on Deezer, by id
  final Set<String> _readTracks = {};
  final Set<String> _readPlaylists = {};

  /// Null if there is nothing to keep.
  Future<File?> write() async {
    if (settings.arl != null) await _readDeezer();
    await addOwnLibrary(
      _rows,
      phone: phoneLibrary,
      offline: offlineLibrary,
      history: cache.history,
      downloadsTitle: 'Downloads'.i18n,
      historyTitle: 'Recently played'.i18n,
      tracks: _readTracks,
      playlists: _readPlaylists,
    );
    if (_rows.isEmpty) return null;

    final File file = File(
        p.join((await getTemporaryDirectory()).path, 'alchemy_library.csv'));
    // Says that it is UTF-8, for the spreadsheets that would guess
    await file.writeAsString('\uFEFF$_rows', flush: true);
    return file;
  }

  Future<void> _readDeezer() async {
    final Map<String, Object?> mine = {
      'user_id': deezerAPI.userId,
      'start': 0,
      'nb': 1000,
    };
    final String loved = cache.favoritesPlaylistId;
    _rows.add(await _tracks(loved));
    // Those of the user, then those they follow
    final Map<String, String> playlists = {
      for (final String method in ['playlist.getList', 'playlist.getFavorites'])
        for (final Map list in await _read(method, mine))
          '${list['PLAYLIST_ID']}': '${list['TITLE'] ?? ''}',
    }..remove(loved);

    onProgress?.call(0, playlists.length);
    final List<MapEntry<String, String>> left = playlists.entries.toList();
    for (int i = 0; i < left.length; i += _atOnce) {
      final Iterable<MapEntry<String, String>> part =
          left.skip(i).take(_atOnce);
      final List<List<List<Object?>>> lists = await Future.wait([
        for (final MapEntry(key: id, value: title) in part)
          _tracks(id, title: _rows.titleFor(title)).catchError((Object e) {
            Logger.root.warning('$title not exported: $e');
            missing.add(title);
            return <List<Object?>>[];
          }),
      ]);
      lists.forEach(_rows.add);
      onProgress?.call(i + part.length, playlists.length);
    }

    <List<Object?>>[
      for (final Map album in await _read('album.getFavorites', mine))
        albumRow('${album['ALB_TITLE'] ?? ''}', _artistOf(album)),
      for (final Map artist in await _read('artist.getFavorites', mine))
        artistRow('${artist['ART_NAME'] ?? ''}'),
      for (final Map show in await _read('show.getFavorites', {
        'USER_ID': deezerAPI.userId,
        'START': 0,
        'NB': 10000,
      }))
        podcastRow('${show['SHOW_NAME'] ?? ''}', show['LABEL_NAME'] as String?),
    ].forEach(_rows.addOnce);
  }

  static String? _artistOf(Map album) => switch (album) {
        {'ART_NAME': final String name} => name,
        {'ARTISTS': [{'ART_NAME': final String name}, ...]} => name,
        _ => null,
      };

  Future<List<List<Object?>>> _tracks(String id, {String? title}) async {
    final List<Map> songs = await _read('playlist_getSongs', {
      'PLAYLIST_ID': id,
      'START': '0',
      'NB': '100000',
    });
    _readPlaylists.add(id);
    _readTracks.addAll(songs.map((song) => '${song['SNG_ID']}'));
    return [for (final Map song in songs) ?trackRow(song, playlist: title)];
  }

  /// An empty answer is a network that failed: better to say it than to give a
  /// library with a hole in it.
  Future<List<Map>> _read(String method, Map<String, Object?> params) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      final Object? results =
          (await deezerAPI.callGwApi(method, params: params))['results'];
      if (results is Map) {
        final Object? data = results['data'];
        return data is List ? data.whereType<Map>().toList() : const [];
      }
    }
    throw ExportFailure(method);
  }
}
