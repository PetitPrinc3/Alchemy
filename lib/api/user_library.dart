import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../exports/foreign_library.dart';
import '../translations.i18n.dart';
import '../utils/json_file.dart';
import '../utils/text_search.dart';
import '../utils/track_match.dart';
import 'definitions.dart';
import 'phone_library.dart';
import 'playlist_cover.dart';
import 'waiting.dart';

final UserLibrary userLibrary = UserLibrary();

/// What can be added to the library, and what its lists are called in its file.
enum LibraryKind { tracks, albums, artists, playlists, shows }

/// The library of the user: favorites and playlists. There is no account: all of
/// it is on the phone, in one file, and nowhere else.
///
/// It keeps enough of each item to show it without a network, whether it comes
/// from YouTube Music, a podcast or a file of the phone.
class UserLibrary extends ChangeNotifier {
  static const String prefix = 'my_';
  static const String favoritesId = '${prefix}favorites';
  static const String _playlistPrefix = '${prefix}list_';

  /// Whether a playlist is one of the user.
  static bool owns(String? id) => id?.startsWith(prefix) ?? false;

  JsonFile? _file;

  /// Latest first
  final Map<LibraryKind, List<Map<String, dynamic>>> _items = {
    for (final LibraryKind kind in LibraryKind.values) kind: [],
  };
  final Map<LibraryKind, Set<String>> _ids = {
    for (final LibraryKind kind in LibraryKind.values) kind: {},
  };
  List<_OwnPlaylist> _playlists = [];

  /// What was found on YouTube Music, by the id it had while it was waited for
  final Map<String, Map<String, dynamic>> _found = {};

  Future<void> open(JsonFile file) async {
    _file = file;
    final Object? saved = await file.read();
    if (saved is Map<String, dynamic>) _read(saved);
    notifyListeners();
  }

  /// What was looked for and could not be found.
  final Set<String> missingIds = {};

  static List<Map<String, dynamic>> _maps(Object? list) => [
        for (final Object? item in list as List? ?? const [])
          if (item is Map) Map<String, dynamic>.from(item),
      ];

  void _read(Map<String, dynamic> saved) {
    for (final LibraryKind kind in LibraryKind.values) {
      _items[kind] = _maps(saved[kind.name]);
    }
    _playlists = [
      for (final Map<String, dynamic> list in _maps(saved['ownPlaylists']))
        _OwnPlaylist(
          id: list['id'] as String,
          title: list['title'] as String? ?? '',
          created: list['created'] as int? ?? 0,
          source: list['source'] as String?,
          tracks: _maps(list['tracks']),
        ),
    ];
    _index();
  }

  void _index() {
    _found.clear();
    missingIds.clear();
    for (final Map<String, dynamic> item in _all) {
      if (item['from'] case final String from) _found[from] = item;
      if (item['missing'] == true) missingIds.add('${item['id']}');
    }
    for (final LibraryKind kind in LibraryKind.values) {
      _ids[kind] = {for (final item in _items[kind]!) '${item['id']}'};
    }
  }

  Iterable<Map<String, dynamic>> get _all => [
        for (final LibraryKind kind in LibraryKind.values) ..._items[kind]!,
        for (final _OwnPlaylist list in _playlists) ...list.tracks,
      ];

  Map<String, dynamic> toJson() => {
        for (final LibraryKind kind in LibraryKind.values)
          kind.name: _items[kind],
        'ownPlaylists': [
          for (final _OwnPlaylist list in _playlists)
            {
              'id': list.id,
              'title': list.title,
              'created': list.created,
              if (list.source != null) 'source': list.source,
              'tracks': list.tracks,
            },
        ],
      };

  Timer? _saving;

  Future<void> _save() {
    notifyListeners();
    return _write();
  }

  Future<void> _write() async {
    _saving?.cancel();
    _saving = null;
    await _file?.write(toJson());
  }

  /// Items are found one after the other: written once for all of them. Nobody is
  /// told: the lists are the same, and their rows listen to [Waiting].
  void _saveSoon() => _saving ??= Timer(const Duration(seconds: 3), _write);

  /// Writes now what is not yet: the app may be closing.
  Future<void> flush() async {
    if (_saving != null) await _write();
  }

  /// Adds what a copy of the library holds. Nothing is removed.
  Future<void> merge(Map<String, dynamic> copy) async {
    final UserLibrary other = UserLibrary().._read(copy);
    // It may have found what still waits here, and the other way round
    other._found.forEach(_put);
    Map<String, dynamic> known(Map<String, dynamic> item) =>
        _found[item['id']] ?? item;
    for (final LibraryKind kind in LibraryKind.values) {
      _items[kind]!.addAll(other._items[kind]!
          .map(known)
          .where((item) => _ids[kind]!.add('${item['id']}'))
          .toList());
    }
    final Set<String> ids = {for (final list in _playlists) list.id};
    _playlists.addAll(other._playlists.where((l) => !ids.contains(l.id)));
    _index();
    await _save();
  }

  // ---- From another service ----

  /// Adds what another service gave, as it is: each item is looked for later,
  /// when it is needed. Returns the ids of the playlists.
  ///
  /// The same file can come twice: only what is new is added.
  Future<List<String>> addForeign(ForeignLibrary from) async {
    // Thousands of items to recognize: not on the UI thread
    final _PlainLibrary plain = await _readForeign(from);
    Map<String, dynamic> known(Map<String, dynamic> item) =>
        _found[item['id']] ?? item;

    for (final MapEntry(key: kind, value: items) in plain.items.entries) {
      _items[kind]!.addAll(items
          .map(known)
          .where((item) => _ids[kind]!.add('${item['id']}'))
          .toList());
    }
    final List<String> ids = [];
    final Map<String, int> names = {};
    int now = DateTime.now().millisecondsSinceEpoch;
    // The first one of the service stays the first one
    for (final (String title, List<Map<String, dynamic>> tracks)
        in plain.playlists.reversed) {
      final int number = names[title] = (names[title] ?? 0) + 1;
      final String source = '${from.service.name}:$title:$number';
      _OwnPlaylist? list =
          _playlists.where((l) => l.source == source).firstOrNull;
      if (list == null) {
        while (_own('$_playlistPrefix$now') != null) {
          now++;
        }
        list = _OwnPlaylist(
          id: '$_playlistPrefix$now',
          title: title,
          created: now,
          source: source,
          tracks: [],
        );
        _playlists.insert(0, list);
      }
      final Set<String> there = {for (final t in list.tracks) '${t['id']}'};
      list.tracks.addAll(
          tracks.map(known).where((t) => there.add('${t['id']}')).toList());
      ids.insert(0, list.id);
    }
    _index();
    await _save();
    return ids;
  }

  /// Apart: what is sent to the isolate must not hold the library with it.
  static Future<_PlainLibrary> _readForeign(ForeignLibrary from) =>
      Isolate.run(() => _plainForeign(from));

  static _PlainLibrary _plainForeign(ForeignLibrary from) => (
        items: {
          LibraryKind.tracks: [for (final t in from.tracks) _plainWanted(t)],
          LibraryKind.albums: [
            for (final MusicMatch album in from.albums)
              {
                'id': Waiting.idFor(LibraryKind.albums, album),
                'title': album.title,
                'artists': [
                  for (final String name in album.artists) {'name': name},
                ],
              },
          ],
          LibraryKind.artists: [
            for (final String name in from.artists)
              {
                'id': Waiting.idFor(
                    LibraryKind.artists, MusicMatch(title: name)),
                'name': name,
              },
          ],
          LibraryKind.shows: [
            for (final MusicMatch show in from.shows)
              {
                'id': Waiting.idFor(LibraryKind.shows, show),
                'name': show.title,
                'authors': show.artists.firstOrNull,
              },
          ],
        },
        playlists: [
          for (final ForeignPlaylist list in from.playlists)
            (list.title, [for (final t in list.tracks) _plainWanted(t)]),
        ],
      );

  static Map<String, dynamic> _plainWanted(MusicMatch track) => {
        'id': Waiting.idOfTrack(track),
        'title': track.title,
        'duration': track.duration?.inMicroseconds ?? 0,
        'album': {'title': track.album},
        'artists': [
          for (final String name in track.artists) {'name': name},
        ],
        if (track.isrc != null) 'isrc': track.isrc,
      };

  /// What is known about an item that waits, to look for it.
  MusicMatch? wanted(String id) {
    final Map<String, dynamic>? item =
        _all.where((item) => item['id'] == id).firstOrNull;
    if (item == null) return null;
    const String video = '${Waiting.prefix}v_';
    final int length = item['duration'] as int? ?? 0;
    return MusicMatch(
      id: id.startsWith(video) ? id.substring(video.length) : null,
      title: (item['title'] ?? item['name']) as String? ?? '',
      artists: [
        for (final Object? a in item['artists'] as List? ?? const [])
          if (a is Map && a['name'] != null) '${a['name']}',
      ],
      album: (item['album'] as Map?)?['title'] as String?,
      isrc: item['isrc'] as String?,
      duration: length == 0 ? null : Duration(microseconds: length),
    );
  }

  /// A track of the favorites or of a playlist, or null.
  Track? track(String id) {
    final Map<String, dynamic>? saved = [
      ..._items[LibraryKind.tracks]!,
      for (final _OwnPlaylist list in _playlists) ...list.tracks,
    ].where((t) => t['id'] == id).firstOrNull;
    return saved == null ? null : _track(saved);
  }

  /// An item that waited was found.
  Future<void> replace(LibraryKind kind, String id, Object item) async {
    if (_put(id, {..._plain(item), 'from': id})) _saveSoon();
  }

  /// Whether a track is in the favorites or in a playlist of the user.
  bool hasTrack(String? id) =>
      isLoved(LibraryKind.tracks, id) ||
      _playlists.any((list) => list.tracks.any((t) => t['id'] == id));

  /// Another version takes the place of a track, everywhere.
  Future<void> swap(String id, Track track) async {
    final String? from = _all
        .where((item) => item['id'] == id)
        .map((item) => item['from'] as String?)
        .firstOrNull;
    final Map<String, dynamic> plain = {
      ...plainTrack(track),
      if (from != null) 'from': from,
    };
    _put(id, plain);
    _index();
    await _save();
  }

  bool _put(String id, Map<String, dynamic> found) {
    _found[id] = found;
    missingIds.remove(id);
    bool hasChanged = false;
    void put(List<Map<String, dynamic>> list) {
      final int at = list.indexWhere((item) => item['id'] == id);
      if (at < 0) return;
      hasChanged = true;
      // Two services, or two versions, can lead to the same track
      final bool isThere = list.any((item) => item['id'] == found['id']);
      isThere ? list.removeAt(at) : list[at] = found;
    }

    for (final LibraryKind kind in LibraryKind.values) {
      if (!_ids[kind]!.contains(id)) continue;
      put(_items[kind]!);
      _ids[kind]!
        ..remove(id)
        ..add('${found['id']}');
    }
    for (final _OwnPlaylist list in _playlists) {
      put(list.tracks);
    }
    return hasChanged;
  }

  /// It is not on YouTube Music, or under another name.
  Future<void> setMissing(LibraryKind kind, String id, [bool value = true]) async {
    bool hasChanged = false;
    for (final Map<String, dynamic> item in _all) {
      if (item['id'] != id || (item['missing'] == true) == value) continue;
      value ? item['missing'] = true : item.remove('missing');
      hasChanged = true;
    }
    if (!hasChanged) return;
    value ? missingIds.add(id) : missingIds.remove(id);
    _saveSoon();
  }

  /// Tracks that could not be found, once each.
  List<Track> get missingTracks {
    if (missingIds.isEmpty) return const [];
    final Map<String, Track> tracks = {};
    for (final Map<String, dynamic> item in [
      ..._items[LibraryKind.tracks]!,
      for (final _OwnPlaylist list in _playlists) ...list.tracks,
    ]) {
      if (item['missing'] == true) {
        tracks['${item['id']}'] ??= Track.fromJson(item);
      }
    }
    return tracks.values.toList();
  }

  /// How many tracks are still to be found.
  int get waitingCount => {
        for (final Map<String, dynamic> item in _all)
          if (Waiting.owns('${item['id']}') && item['missing'] != true)
            item['id'],
      }.length;

  /// Takes a track out of everything.
  Future<void> forget(String id) async {
    _items[LibraryKind.tracks]!.removeWhere((t) => t['id'] == id);
    for (final _OwnPlaylist list in _playlists) {
      list.tracks.removeWhere((t) => t['id'] == id);
    }
    _index();
    await _save();
  }

  // ---- What is kept of each item ----

  static List<Map<String, dynamic>> _names(List<Artist>? artists) => [
        for (final Artist a in artists ?? const [])
          {'id': a.id, 'name': a.name},
      ];

  static Map<String, dynamic> plainTrack(Track track) =>
      _plainTrack(Waiting.videoOf(track));

  static Map<String, dynamic> _plainTrack(Track track) => {
        'id': track.id,
        'title': track.title,
        'duration': track.duration.inMicroseconds,
        'album': {'id': track.album?.id, 'title': track.album?.title},
        'artists': _names(track.artists),
        'image': track.image?.toJson(),
        'explicit': track.explicit,
        'trackNumber': track.trackNumber,
        'diskNumber': track.diskNumber,
        if (track.uri != null) 'uri': track.uri,
      };

  static Map<String, dynamic> _plain(Object item) => switch (item) {
        Track() => plainTrack(item),
        Album() => {
            'id': item.id,
            'title': item.title,
            'artists': _names(item.artists),
            'image': item.image?.toJson(),
            'releaseDate': item.releaseDate,
            'type': item.type?.name,
          },
        Artist() => {
            'id': item.id,
            'name': item.name,
            'image': item.image?.toJson(),
            'fans': item.fans,
          },
        Playlist() => {
            'id': item.id,
            'title': item.title,
            'image': item.image?.toJson(),
            'trackCount': item.trackCount,
            'user': {'id': item.user?.id, 'name': item.user?.name},
            'addedDate': '${DateTime.now()}',
          },
        Show() => {
            'id': item.id,
            'name': item.name,
            'authors': item.authors,
            'description': item.description,
            'feed': item.feed,
            'image': item.image?.toJson(),
          },
        _ => throw ArgumentError('Not for the library: $item'),
      };

  // ---- Favorites ----

  bool isLoved(LibraryKind kind, String? id) => _ids[kind]!.contains(id);

  int count(LibraryKind kind) => _items[kind]!.length;

  Future<void> setLoved(LibraryKind kind, Object item, bool isLoved) async {
    final Map<String, dynamic> plain = _plain(item);
    final String id = '${plain['id']}';
    _items[kind]!.removeWhere((f) => f['id'] == id);
    if (isLoved) _items[kind]!.insert(0, plain);
    isLoved ? _ids[kind]!.add(id) : _ids[kind]!.remove(id);
    await _save();
  }

  /// The track as it is now for a file of the phone, or as it was saved.
  static Track _track(Map<String, dynamic> saved) =>
      phoneLibrary.track('${saved['id']}') ?? Track.fromJson(saved);

  List<Track> get lovedTracks =>
      [for (final saved in _items[LibraryKind.tracks]!) _track(saved)];
  List<Album> get albums =>
      [for (final a in _items[LibraryKind.albums]!) Album.fromJson(a)];
  List<Artist> get artists =>
      [for (final a in _items[LibraryKind.artists]!) Artist.fromJson(a)];

  /// Those of others, added to the library. See also [playlists].
  List<Playlist> get lovedPlaylists =>
      [for (final p in _items[LibraryKind.playlists]!) Playlist.fromJson(p)];
  List<Show> get shows =>
      [for (final s in _items[LibraryKind.shows]!) Show.fromJson(s)];

  Playlist get favorites => _asPlaylist(
      favoritesId, 'Favorites'.i18n, _items[LibraryKind.tracks]!);

  Playlist _asPlaylist(
      String id, String title, List<Map<String, dynamic>> saved) {
    final List<Track> tracks = [for (final t in saved) _track(t)];
    return Playlist(
      id: id,
      title: title,
      tracks: tracks,
      trackCount: tracks.length,
      image: coverOf(tracks),
      duration: lengthOf(tracks),
      library: true,
    );
  }

  /// Null as long as one of them is unknown: it waits to be found.
  static Duration? lengthOf(List<Track> tracks) =>
      tracks.any((t) => t.duration == Duration.zero)
          ? null
          : tracks.fold<Duration>(
              Duration.zero, (length, t) => length + t.duration);

  // ---- Playlists of the user ----

  /// Latest first.
  List<Playlist> get playlists => [
        for (final _OwnPlaylist list in _playlists)
          _asPlaylist(list.id, list.title, list.tracks),
      ];

  List<Playlist> searchPlaylists(String text) {
    final String query = normalizeText(text);
    return [
      for (final Playlist list in [...playlists, ...lovedPlaylists])
        if (matchScore(query, normalizeText(list.title ?? ''), '') >= 35) list,
    ];
  }

  Playlist? playlist(String id) {
    if (id == favoritesId) return favorites;
    final _OwnPlaylist? list = _own(id);
    return list == null ? null : _asPlaylist(id, list.title, list.tracks);
  }

  _OwnPlaylist? _own(String? id) =>
      _playlists.where((list) => list.id == id).firstOrNull;

  Future<String> createPlaylist(String title, List<Track> tracks) async {
    int now = DateTime.now().millisecondsSinceEpoch;
    // Several can be imported within the same millisecond
    while (_own('$_playlistPrefix$now') != null) {
      now++;
    }
    final String id = '$_playlistPrefix$now';
    _playlists.insert(
      0,
      _OwnPlaylist(
        id: id,
        title: title,
        created: now,
        tracks: [for (final Track t in tracks) plainTrack(t)],
      ),
    );
    await _save();
    return id;
  }

  Future<void> renamePlaylist(String id, String title) async {
    _own(id)?.title = title;
    await _save();
  }

  Future<void> deletePlaylist(String id) async {
    _playlists.removeWhere((list) => list.id == id);
    await _save();
  }

  Future<void> addToPlaylist(String id, List<Track> tracks) async {
    final _OwnPlaylist? list = _own(id);
    if (list == null) return;
    final Set<String?> ids = {for (final Track t in tracks) t.id};
    list.tracks
      ..removeWhere((t) => ids.contains(t['id']))
      ..addAll([for (final Track t in tracks) plainTrack(t)]);
    await _save();
  }

  Future<void> removeFromPlaylist(String id, String trackId) async {
    _own(id)?.tracks.removeWhere((t) => t['id'] == trackId);
    await _save();
  }

  // ---- Files that moved ----

  /// Finds the files of the phone again after they were moved or renamed: same
  /// title, same artist, same length.
  Future<void> followFiles(PhoneLibrary phone) async {
    if (phone.isEmpty) return;
    bool isLost(Map<String, dynamic> saved) =>
        PhoneLibrary.owns('${saved['id']}') &&
        phone.track('${saved['id']}') == null;
    final List<Map<String, dynamic>> lost = [
      ..._items[LibraryKind.tracks]!.where(isLost),
      for (final _OwnPlaylist list in _playlists) ...list.tracks.where(isLost),
    ];
    if (lost.isEmpty) return;
    final Map<String, Track> files = {
      for (final Track t in phone.tracks) _signature(plainTrack(t)): t,
    };
    bool hasChanged = false;
    for (final Map<String, dynamic> saved in lost) {
      final Track? now = files[_signature(saved)];
      if (now == null) continue;
      saved.addAll(plainTrack(now));
      hasChanged = true;
    }
    if (!hasChanged) return;
    _index();
    await _save();
  }

  static String _signature(Map<String, dynamic> track) {
    final String artists = [
      for (final Object? a in track['artists'] as List? ?? const [])
        PhoneLibrary.keyOf('${(a as Map)['name'] ?? ''}'),
    ].join(',');
    final int seconds = ((track['duration'] as num? ?? 0) / 1000000).round();
    return '${PhoneLibrary.keyOf(track['title'] as String?)}|$artists|$seconds';
  }
}

/// Items as they are saved.
typedef _PlainLibrary = ({
  Map<LibraryKind, List<Map<String, dynamic>>> items,
  List<(String title, List<Map<String, dynamic>> tracks)> playlists,
});

class _OwnPlaylist {
  _OwnPlaylist({
    required this.id,
    required this.title,
    required this.created,
    required this.tracks,
    this.source,
  });

  final String id;
  String title;
  final int created;

  /// The service it comes from, and its name there
  final String? source;
  final List<Map<String, dynamic>> tracks;
}
