import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../utils/text_search.dart';
import 'definitions.dart';

final OfflineLibrary offlineLibrary = OfflineLibrary();

class OfflineStats {
  const OfflineStats({
    this.tracks = 0,
    this.albums = 0,
    this.playlists = 0,
    this.episodes = 0,
    this.bytes = 0,
  });

  final int tracks;
  final int albums;
  final int playlists;
  final int episodes;
  final int bytes;
}

/// What is on the device: its description in a database, its files in a folder.
///
/// Which tracks are there is also kept in memory, so that any widget can ask
/// synchronously. Listeners are told when it changes.
class OfflineLibrary extends ChangeNotifier {
  static const int _version = 1;

  Database? _db;
  String _directory = '';
  final Completer<void> _ready = Completer<void>();

  final Set<String> _tracks = {};
  final Set<String> _albums = {};
  final Set<String> _playlists = {};
  final Set<String> _episodes = {};
  final Set<String> _artists = {};
  _SearchIndex? _searchIndex;

  /// Told about the tracks that are no longer wanted here, before their files go.
  /// Some may still be on their way.
  Future<void> Function(List<String> ids)? onRemoved;

  /// Reads wait for it: screens may open before the database does.
  Future<void> get ready => _ready.future;

  /// Folder holding the files, named after the id of their track
  String get directory => _directory;

  bool hasTrack(String? id) => _tracks.contains(id) || _episodes.contains(id);
  bool hasAlbum(String? id) => _albums.contains(id);
  bool hasPlaylist(String? id) => _playlists.contains(id);
  bool get isEmpty => _tracks.isEmpty && _episodes.isEmpty;
  int get trackCount => _tracks.length;

  /// How many of these tracks are on the device
  int countAvailable(Iterable<Track>? tracks) =>
      tracks?.where((t) => _tracks.contains(t.id)).length ?? 0;

  // ---- Opening ----

  Future<void> open(String databasePath, String directory) async {
    if (_ready.isCompleted) return;
    _directory = directory;
    try {
      _db = await openDatabase(
        databasePath,
        version: _version,
        onCreate: (db, _) async {
          await _createTables(db);
          await _createIndexes(db);
        },
      );
      await _loadIds();
    } catch (e, st) {
      // The app still works, only without its offline content
      Logger.root.severe('Could not open the offline library', e, st);
    } finally {
      _ready.complete();
      notifyListeners();
    }
  }

  static Future<void> _createTables(Database db) async {
    final Batch b = db.batch();
    b.execute('''CREATE TABLE Tracks (
        id TEXT PRIMARY KEY, title TEXT, album TEXT, artists TEXT, duration INTEGER, image TEXT, trackNumber INTEGER, offline INTEGER, lyrics TEXT, favorite INTEGER, diskNumber INTEGER, explicit INTEGER)''');
    b.execute('''CREATE TABLE Albums (
        id TEXT PRIMARY KEY, title TEXT, artists TEXT, tracks TEXT, image TEXT, fans INTEGER, offline INTEGER, library INTEGER, type INTEGER, releaseDate TEXT)''');
    b.execute('''CREATE TABLE Artists (
        id TEXT PRIMARY KEY, name TEXT, albums TEXT, topTracks TEXT, image TEXT, fans INTEGER, hasNextPage INTEGER, offline INTEGER, library INTEGER, radio INTEGER)''');
    b.execute('''CREATE TABLE Playlists (
        id TEXT PRIMARY KEY, title TEXT, tracks TEXT, image TEXT, duration INTEGER, userId TEXT, userName TEXT, fans INTEGER, library INTEGER, description TEXT)''');
    b.execute('''CREATE TABLE Shows (
        id TEXT PRIMARY KEY, name TEXT, authors TEXT, description TEXT, fans INTEGER, isExplicit INTEGER, isLibrary INTEGER, offline INTEGER, image TEXT, feed TEXT)''');
    b.execute('''CREATE TABLE Episodes (
        id TEXT PRIMARY KEY, title TEXT, description TEXT, url TEXT, duration INTEGER, publishedDate TEXT, image TEXT, isExplicit INTEGER, offline INTEGER, showId TEXT)''');
    await b.commit(noResult: true);
  }

  static Future<void> _createIndexes(Database db) async {
    final Batch b = db.batch();
    b.execute('CREATE INDEX IF NOT EXISTS TracksOffline ON Tracks(offline)');
    b.execute('CREATE INDEX IF NOT EXISTS TracksAlbum ON Tracks(album)');
    b.execute('CREATE INDEX IF NOT EXISTS AlbumsOffline ON Albums(offline)');
    b.execute('CREATE INDEX IF NOT EXISTS EpisodesShow ON Episodes(showId)');
    await b.commit(noResult: true);
  }

  Future<void> _loadIds() async {
    Future<void> fill(Set<String> ids, String table, [String? where]) async {
      final List<Map<String, Object?>> rows =
          await _db!.query(table, columns: ['id'], where: where);
      ids
        ..clear()
        ..addAll(rows.map((r) => r['id'] as String));
    }

    await fill(_tracks, 'Tracks', 'offline = 1');
    await fill(_albums, 'Albums', 'offline = 1');
    await fill(_playlists, 'Playlists');
    await fill(_episodes, 'Episodes');
    await fill(_artists, 'Artists');
  }

  void _changed() {
    _searchIndex = null;
    notifyListeners();
  }

  /// Compares the database with the files that are really there: the storage may
  /// have been cleaned, or a download finished while the app was closed.
  ///
  /// Returns the files whose description is missing.
  Future<List<String>> reconcile() async {
    await ready;
    final Database? db = _db;
    if (db == null) return [];
    final Set<String> files = {};
    try {
      final Directory folder = Directory(_directory);
      if (!await folder.exists()) return [];
      await for (final FileSystemEntity entity in folder.list()) {
        final String name = p.basename(entity.path);
        if (entity is File && _fileName.hasMatch(name)) {
          files.add(name);
        }
      }
    } catch (e) {
      // An unreadable folder does not mean that everything was deleted
      Logger.root.warning('Could not list the offline folder: $e');
      return [];
    }

    final List<String> lost =
        _tracks.where((id) => !files.contains(id)).toList();
    final List<String> lostEpisodes =
        _episodes.where((id) => !files.contains(id)).toList();
    final List<String> unknown = files
        .where((id) => !_tracks.contains(id) && !_episodes.contains(id))
        .toList();
    final List<String> known = [];
    for (final List<String> ids in _chunks(unknown)) {
      final List<Map<String, Object?>> rows = await db.query('Tracks',
          columns: ['id'], where: 'id IN (${_marks(ids)})', whereArgs: ids);
      known.addAll(rows.map((r) => r['id'] as String));
    }

    final Batch b = db.batch();
    for (final List<String> ids in _chunks(lost)) {
      b.rawUpdate(
          'UPDATE Tracks SET offline = 0 WHERE id IN (${_marks(ids)})', ids);
    }
    for (final List<String> ids in _chunks(known)) {
      b.rawUpdate(
          'UPDATE Tracks SET offline = 1 WHERE id IN (${_marks(ids)})', ids);
    }
    for (final List<String> ids in _chunks(lostEpisodes)) {
      b.delete('Episodes', where: 'id IN (${_marks(ids)})', whereArgs: ids);
    }
    await b.commit(noResult: true);

    if (lost.isNotEmpty || known.isNotEmpty || lostEpisodes.isNotEmpty) {
      Logger.root.info('Offline library repaired: ${lost.length} missing, '
          '${known.length} found again');
      _tracks
        ..removeAll(lost)
        ..addAll(known);
      _episodes.removeAll(lostEpisodes);
      _changed();
    }
    unknown.removeWhere(known.toSet().contains);
    return unknown;
  }

  /// A track of YouTube, or an episode. Not what is still being downloaded.
  static final RegExp _fileName = RegExp(r'^(?:[\w-]{11}|ep_\w+)$');

  // ---- Reading ----

  static Iterable<List<String>> _chunks(List<String> ids) sync* {
    // SQLite accepts 999 arguments at most on older devices
    for (int i = 0; i < ids.length; i += 500) {
      yield ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
    }
  }

  static String _marks(List<String> ids) =>
      List.filled(ids.length, '?').join(',');

  /// Condition on a "1,2,3" column. A plain `LIKE '%12%'` also finds 312.
  static String _contains(String column) => "',' || $column || ',' LIKE ?";
  static String _containsArg(String id) => '%,$id,%';

  Future<List<Map<String, Object?>>> _query(
    String table, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
  }) async {
    await ready;
    return await _db?.query(table,
            columns: columns,
            where: where,
            whereArgs: whereArgs,
            orderBy: orderBy) ??
        const [];
  }

  /// Rows of several ids at once, by id
  Future<Map<String, Map<String, Object?>>> _rows(
      String table, Iterable<String?> ids,
      [List<String>? columns]) async {
    final List<String> wanted = ids.whereType<String>().toSet().toList();
    final Map<String, Map<String, Object?>> out = {};
    for (final List<String> chunk in _chunks(wanted)) {
      final List<Map<String, Object?>> rows = await _query(table,
          columns: columns,
          where: 'id IN (${_marks(chunk)})',
          whereArgs: chunk);
      for (final Map<String, Object?> row in rows) {
        out[row['id'] as String] = row;
      }
    }
    return out;
  }

  // Everything but the lyrics, which weigh more than all the rest
  static const List<String> _trackColumns = [
    'id', 'title', 'album', 'artists', 'duration', 'image', 'trackNumber', //
    'offline', 'favorite', 'diskNumber', 'explicit',
  ];

  /// Tracks with their album and artists. Three queries for a whole list,
  /// where there used to be three per track.
  Future<List<Track>> _assemble(List<Map<String, Object?>> rows) async {
    final List<Track> tracks = rows.map(Track.fromSQL).toList();
    final Map<String, Map<String, Object?>> albums = await _rows(
        'Albums', tracks.map((t) => t.album?.id), ['id', 'title', 'image']);
    final Map<String, Artist> artists =
        await _artistNames(tracks.expand((t) => t.artists ?? const []));
    for (final Track track in tracks) {
      final Map<String, Object?>? album = albums[track.album?.id];
      if (album != null) {
        track.album = Album(
          id: album['id'] as String,
          title: album['title'] as String?,
          image: ImageDetails.fromSQL(album['image'] as String?),
        );
      }
      track.artists = [
        for (final Artist a in track.artists ?? const []) artists[a.id] ?? a,
      ];
    }
    return tracks;
  }

  Future<Map<String, Artist>> _artistNames(Iterable<Artist> artists) async {
    final Map<String, Map<String, Object?>> rows = await _rows(
        'Artists', artists.map((a) => a.id), ['id', 'name', 'image']);
    return {
      for (final MapEntry(key: id, value: row) in rows.entries)
        id: Artist(
          id: id,
          name: row['name'] as String?,
          image: ImageDetails.fromSQL(row['image'] as String?),
        ),
    };
  }

  /// Tracks in the given order. Those that are unknown are skipped.
  Future<List<Track>> tracksByIds(List<String> ids) async {
    final Map<String, Map<String, Object?>> rows =
        await _rows('Tracks', ids, _trackColumns);
    return _assemble([
      for (final String id in ids)
        if (rows[id] != null) rows[id]!,
    ]);
  }

  Future<Track?> track(String id) async => (await tracksByIds([id])).firstOrNull;

  /// Every track on the device, latest downloads first.
  Future<List<Track>> tracks() async => _assemble(await _query('Tracks',
      columns: _trackColumns, where: 'offline = 1', orderBy: 'rowid DESC'));

  Future<Lyrics?> lyrics(String id) async {
    final List<Map<String, Object?>> rows = await _query('Tracks',
        columns: ['lyrics'], where: 'id = ?', whereArgs: [id]);
    final Object? json = rows.firstOrNull?['lyrics'];
    if (json is! String) return null;
    try {
      final Lyrics lyrics = Lyrics.fromJson(jsonDecode(json));
      return lyrics.isLoaded() ? lyrics : null;
    } catch (_) {
      return null; // "null", saved when there were none
    }
  }

  Future<List<Album>> _albumsFrom(List<Map<String, Object?>> rows) async {
    final List<Album> albums = rows.map(Album.fromSQL).toList();
    final Map<String, Artist> artists =
        await _artistNames(albums.expand((a) => a.artists ?? const []));
    for (final Album album in albums) {
      album.artists = [
        for (final Artist a in album.artists ?? const []) artists[a.id] ?? a,
      ];
    }
    return albums;
  }

  /// Albums downloaded as such, then those with a few tracks on the device.
  /// Their tracks only have an id.
  Future<List<Album>> albums({bool withPartial = false}) async {
    final List<Album> whole = await _albumsFrom(
        await _query('Albums', where: 'offline = 1', orderBy: 'rowid DESC'));
    if (!withPartial) return whole;
    final List<Album> partial = await _albumsFrom(await _query('Albums',
        where: 'IFNULL(offline, 0) = 0 AND id IN '
            '(SELECT album FROM Tracks WHERE offline = 1)',
        orderBy: 'title COLLATE NOCASE'));
    return whole + partial;
  }

  /// Album with those of its tracks that are on the device.
  Future<Album?> album(String id) async {
    final Map<String, Object?>? row =
        (await _query('Albums', where: 'id = ?', whereArgs: [id])).firstOrNull;
    if (row == null) return null;
    final Album album = (await _albumsFrom([row])).first;
    final List<Track> tracks = await _assemble(await _query('Tracks',
        columns: _trackColumns,
        where: 'album = ? AND offline = 1',
        whereArgs: [id],
        orderBy: 'IFNULL(diskNumber, 1), IFNULL(trackNumber, 0)'));
    // The order of the album itself when it is known
    final List<String?> order =
        (album.tracks ?? const []).map((t) => t.id).toList();
    if (order.length > 1) {
      final Map<String?, int> rank = {
        for (int i = 0; i < order.length; i++) order[i]: i,
      };
      int rankOf(Track t) => rank[t.id] ?? order.length;
      tracks.sort((a, b) => rankOf(a).compareTo(rankOf(b)));
    }
    album.tracks = tracks;
    return album;
  }

  /// Playlists on the device. Their tracks only have an id.
  Future<List<Playlist>> playlists({String? except}) async =>
      (await _query('Playlists', orderBy: 'rowid DESC'))
          .map(Playlist.fromSQL)
          .where((playlist) => playlist.id != except)
          .toList();

  /// Playlist with those of its tracks that are known.
  Future<Playlist?> playlist(String id) async {
    final Map<String, Object?>? row =
        (await _query('Playlists', where: 'id = ?', whereArgs: [id]))
            .firstOrNull;
    if (row == null) return null;
    final Playlist playlist = Playlist.fromSQL(row);
    playlist.tracks = await tracksByIds(
        [for (final Track t in playlist.tracks ?? const []) t.id!]);
    return playlist;
  }

  /// Artists with at least one track on the device.
  Future<List<Artist>> artists() async {
    final Set<String> ids = {};
    for (final Map<String, Object?> row in await _query('Tracks',
        columns: ['artists'], where: 'offline = 1')) {
      ids.addAll((row['artists'] as String? ?? '')
          .split(',')
          .where((id) => id.isNotEmpty));
    }
    final Map<String, Map<String, Object?>> rows = await _rows('Artists', ids);
    return rows.values.map(Artist.fromSQL).toList()
      ..sort((a, b) => normalizeText(a.name ?? '')
          .compareTo(normalizeText(b.name ?? '')));
  }

  /// Artist with everything about them that is on the device.
  Future<Artist?> artist(String id) async {
    final Map<String, Object?>? row =
        (await _query('Artists', where: 'id = ?', whereArgs: [id])).firstOrNull;
    if (row == null) return null;
    final Artist artist = Artist.fromSQL(row);
    artist.topTracks = await _assemble(await _query('Tracks',
        columns: _trackColumns,
        where: 'offline = 1 AND ${_contains('artists')}',
        whereArgs: [_containsArg(id)],
        orderBy: 'favorite DESC, title COLLATE NOCASE'));
    final Set<String> albumIds =
        artist.topTracks.map((t) => t.album?.id).whereType<String>().toSet();
    artist.albums = await _albumsFrom((await _rows('Albums', albumIds))
        .values
        .toList()
      ..sort((a, b) => (b['releaseDate'] as String? ?? '')
          .compareTo(a['releaseDate'] as String? ?? '')));
    final Set<String?> trackIds = artist.topTracks.map((t) => t.id).toSet();
    artist.playlists = (await playlists())
        .where((list) =>
            list.tracks?.any((t) => trackIds.contains(t.id)) ?? false)
        .toList();
    artist.hasNextPage = false;
    return artist;
  }

  Future<List<Show>> shows() async => (await _query('Shows',
          where: 'id IN (SELECT showId FROM Episodes)',
          orderBy: 'name COLLATE NOCASE'))
      .map(Show.fromSQL)
      .toList();

  Future<Show?> show(String id) async {
    final Map<String, Object?>? row =
        (await _query('Shows', where: 'id = ?', whereArgs: [id])).firstOrNull;
    if (row == null) return null;
    final Show show = Show.fromSQL(row);
    show.episodes = (await _query('Episodes',
            where: 'showId = ?', whereArgs: [id], orderBy: 'rowid DESC'))
        .map((e) => ShowEpisode.fromSQL(e)..show = show)
        .toList();
    return show;
  }

  Future<List<ShowEpisode>> episodes() async =>
      (await _query('Episodes', orderBy: 'rowid DESC'))
          .map(ShowEpisode.fromSQL)
          .toList();

  Future<OfflineStats> stats() async {
    await ready;
    int bytes = 0;
    try {
      final Directory folder = Directory(_directory);
      if (await folder.exists()) {
        await for (final FileSystemEntity file
            in folder.list(recursive: true)) {
          if (file is File) bytes += await file.length();
        }
      }
    } catch (e) {
      Logger.root.warning('Could not measure the offline folder: $e');
    }
    return OfflineStats(
      tracks: _tracks.length,
      albums: _albums.length,
      playlists: _playlists.length,
      episodes: _episodes.length,
      bytes: bytes,
    );
  }

  // ---- Search ----

  Future<_SearchIndex> _buildSearchIndex() async {
    final Map<String, String> artistNames = {
      for (final Map<String, Object?> row
          in await _query('Artists', columns: ['id', 'name']))
        row['id'] as String: normalizeText(row['name'] as String? ?? ''),
    };
    final Map<String, String> albumTitles = {
      for (final Map<String, Object?> row
          in await _query('Albums', columns: ['id', 'title']))
        row['id'] as String: normalizeText(row['title'] as String? ?? ''),
    };
    String names(Object? ids) => (ids as String? ?? '')
        .split(',')
        .map((id) => artistNames[id] ?? '')
        .join(' ');

    final List<_Entry> tracks = [];
    final Set<String> artistIds = {};
    final Set<String> albumIds = {};
    for (final Map<String, Object?> row in await _query('Tracks',
        columns: ['id', 'title', 'artists', 'album'], where: 'offline = 1')) {
      final String? album = row['album'] as String?;
      if (album != null) albumIds.add(album);
      artistIds.addAll((row['artists'] as String? ?? '').split(','));
      tracks.add(_Entry(
        row['id'] as String,
        normalizeText(row['title'] as String? ?? ''),
        '${names(row['artists'])} ${albumTitles[album] ?? ''}',
      ));
    }
    return _SearchIndex(
      tracks: tracks,
      artists: [
        for (final String id in artistIds)
          if (artistNames[id] != null) _Entry(id, artistNames[id]!),
      ],
      albums: [
        for (final Map<String, Object?> row
            in await _query('Albums', columns: ['id', 'title', 'artists']))
          if (albumIds.contains(row['id']))
            _Entry(row['id'] as String, albumTitles[row['id']]!,
                names(row['artists'])),
      ],
      playlists: [
        for (final Map<String, Object?> row
            in await _query('Playlists', columns: ['id', 'title', 'userName']))
          _Entry(row['id'] as String,
              normalizeText(row['title'] as String? ?? '')),
      ],
      shows: [
        for (final Map<String, Object?> row
            in await _query('Shows', columns: ['id', 'name']))
          _Entry(row['id'] as String,
              normalizeText(row['name'] as String? ?? '')),
      ],
      episodes: [
        for (final Map<String, Object?> row
            in await _query('Episodes', columns: ['id', 'title']))
          _Entry(row['id'] as String,
              normalizeText(row['title'] as String? ?? '')),
      ],
    );
  }

  /// Searches the device. Best matches first.
  Future<SearchResults> search(String text, {int limit = 100}) async {
    final String query = normalizeText(text);
    final _SearchIndex index = _searchIndex ??= await _buildSearchIndex();
    List<String> find(List<_Entry> entries) {
      final List<(int, _Entry)> found = [
        for (final _Entry e in entries)
          if (matchScore(query, e.title, e.context) case final int score
              when score > 0)
            (score, e),
      ]..sort((a, b) => a.$1 != b.$1
          ? b.$1.compareTo(a.$1)
          : a.$2.title.compareTo(b.$2.title));
      return [for (final (_, _Entry e) in found.take(limit)) e.id];
    }

    Future<List<T>> load<T>(String table, List<_Entry> entries,
        T Function(Map<String, Object?>) decode) async {
      final List<String> ids = find(entries);
      final Map<String, Map<String, Object?>> rows = await _rows(table, ids);
      return [
        for (final String id in ids)
          if (rows[id] != null) decode(rows[id]!),
      ];
    }

    final List<String> albumIds = find(index.albums);
    final Map<String, Map<String, Object?>> albumRows =
        await _rows('Albums', albumIds);
    return SearchResults(
      tracks: await tracksByIds(find(index.tracks)),
      albums: await _albumsFrom([
        for (final String id in albumIds)
          if (albumRows[id] != null) albumRows[id]!,
      ]),
      artists: await load('Artists', index.artists, Artist.fromSQL),
      playlists: await load('Playlists', index.playlists, Playlist.fromSQL),
      shows: await load('Shows', index.shows, Show.fromSQL),
      episodes: await load('Episodes', index.episodes, ShowEpisode.fromSQL),
    );
  }

  // ---- Writing ----

  /// Some artists have no page on YouTube. The database needs an id for each.
  static void _nameArtists(List<Artist>? artists) {
    for (final Artist artist in artists ?? const <Artist>[]) {
      artist.id ??= 'name_'
          '${md5.convert(utf8.encode(normalizeText(artist.name ?? '')))}';
    }
  }

  /// Saves a track whose file is on the device.
  Future<void> saveTrack(Track track) async {
    await ready;
    final Database? db = _db;
    if (db == null || track.id == null) return;
    _nameArtists(track.artists);
    _nameArtists(track.album?.artists);
    final Batch b = db.batch();
    b.insert('Tracks', track.toSQL(off: true),
        conflictAlgorithm: ConflictAlgorithm.replace);
    final Album? album = track.album;
    if (album?.id != null) {
      b.insert('Albums', album!.toSQL(),
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final Artist artist in track.artists ?? const []) {
      if (artist.id == null) continue;
      b.insert('Artists', artist.toSQL(),
          conflictAlgorithm: ConflictAlgorithm.ignore);
      _artists.add(artist.id!);
    }
    await b.commit(noResult: true);
    _tracks.add(track.id!);
    _changed();
  }

  bool knowsArtist(String? id) => _artists.contains(id);

  /// Completes the description of an artist.
  Future<void> saveArtist(Artist artist) => _insert('Artists', artist.toSQL(),
      then: () => _artists.add(artist.id!));

  Future<void> saveAlbum(Album album) {
    _nameArtists(album.artists);
    return _insert('Albums', album.toSQL(off: true),
        then: () => _albums.add(album.id!));
  }

  Future<void> savePlaylist(Playlist playlist) =>
      _insert('Playlists', playlist.toSQL(),
          then: () => _playlists.add(playlist.id!));

  Future<void> saveEpisode(ShowEpisode episode, Show show) async {
    await _insert('Shows', show.toSQL(off: true));
    await _insert('Episodes', {...episode.toSQL(), 'showId': show.id},
        then: () => _episodes.add(episode.id!));
  }

  Future<void> _insert(String table, Map<String, Object?> row,
      {void Function()? then}) async {
    await ready;
    if (_db == null || row['id'] == null) return;
    await _db!
        .insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
    then?.call();
    _changed();
  }

  /// Keeps the heart of a track right in the downloaded lists.
  Future<void> setFavorite(String trackId, bool isFavorite) async {
    await ready;
    await _db?.update('Tracks', {'favorite': isFavorite ? 1 : 0},
        where: 'id = ?', whereArgs: [trackId]);
  }

  /// Removes tracks from the device.
  ///
  /// Those that another downloaded album or playlist needs are kept, unless
  /// [force] is set: deleting a playlist used to break the others.
  Future<void> removeTracks(Iterable<String> ids, {bool force = false}) async {
    await ready;
    final Database? db = _db;
    if (db == null) return;
    final Set<String> needed = force ? const {} : await _neededTracks();
    final List<String> removed =
        ids.where((id) => !needed.contains(id)).toSet().toList();
    if (removed.isEmpty) return;
    final Batch b = db.batch();
    for (final List<String> chunk in _chunks(removed)) {
      b.delete('Tracks',
          where: 'id IN (${_marks(chunk)})', whereArgs: chunk);
    }
    await b.commit(noResult: true);
    _tracks.removeAll(removed);
    _changed();
    await onRemoved?.call(removed);
    await _deleteFiles(removed);
  }

  Future<Set<String>> _neededTracks() async {
    final Set<String> out = {};
    for (final (String table, String? where) in [
      ('Albums', 'offline = 1'),
      ('Playlists', null),
    ]) {
      for (final Map<String, Object?> row
          in await _query(table, columns: ['tracks'], where: where)) {
        out.addAll((row['tracks'] as String? ?? '').split(','));
      }
    }
    return out;
  }

  Future<void> removeAlbum(String id) async {
    final Map<String, Object?>? row = (await _query('Albums',
            columns: ['tracks'], where: 'id = ?', whereArgs: [id]))
        .firstOrNull;
    if (row == null) return;
    // Its description stays: single tracks of this album may be left
    await _db!.update('Albums', {'offline': 0},
        where: 'id = ?', whereArgs: [id]);
    _albums.remove(id);
    await _removeTracksOf(row);
  }

  Future<void> removePlaylist(String id) async {
    final Map<String, Object?>? row = (await _query('Playlists',
            columns: ['tracks'], where: 'id = ?', whereArgs: [id]))
        .firstOrNull;
    if (row == null) return;
    await _db!.delete('Playlists', where: 'id = ?', whereArgs: [id]);
    _playlists.remove(id);
    await _removeTracksOf(row);
  }

  Future<void> _removeTracksOf(Map<String, Object?> row) async {
    await removeTracks((row['tracks'] as String? ?? '')
        .split(',')
        .where((id) => id.isNotEmpty));
    _changed();
  }

  Future<void> removeEpisodes(Iterable<String> ids) async {
    await ready;
    final List<String> removed = ids.toList();
    for (final List<String> chunk in _chunks(removed)) {
      await _db?.delete('Episodes',
          where: 'id IN (${_marks(chunk)})', whereArgs: chunk);
    }
    _episodes.removeAll(removed);
    _changed();
    await _deleteFiles(removed);
  }

  /// Removes everything.
  Future<void> clear() async {
    await ready;
    final List<String> files = [..._tracks, ..._episodes];
    final Batch? b = _db?.batch();
    for (final String table in [
      'Tracks', 'Albums', 'Artists', 'Playlists', 'Shows', 'Episodes' //
    ]) {
      b?.delete(table);
    }
    await b?.commit(noResult: true);
    for (final Set<String> ids in [
      _tracks, _albums, _playlists, _episodes, _artists //
    ]) {
      ids.clear();
    }
    _changed();
    await _deleteFiles(files);
  }

  Future<void> _deleteFiles(Iterable<String> ids) async {
    for (final String id in ids) {
      try {
        final File file = File(p.join(_directory, id));
        if (await file.exists()) await file.delete();
      } catch (e) {
        Logger.root.warning('Could not delete the file of $id: $e');
      }
    }
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

class _Entry {
  const _Entry(this.id, this.title, [this.context = '']);

  final String id;
  final String title;

  /// Also searched, but worth less than the title
  final String context;
}

class _SearchIndex {
  const _SearchIndex({
    required this.tracks,
    required this.artists,
    required this.albums,
    required this.playlists,
    required this.shows,
    required this.episodes,
  });

  final List<_Entry> tracks;
  final List<_Entry> artists;
  final List<_Entry> albums;
  final List<_Entry> playlists;
  final List<_Entry> shows;
  final List<_Entry> episodes;
}
