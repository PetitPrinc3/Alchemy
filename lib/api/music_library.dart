import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../translations.i18n.dart';
import '../utils/connectivity.dart';
import '../utils/json_file.dart';
import '../utils/network.dart';
import 'cache.dart';
import 'deezer.dart';
import 'definitions.dart';
import 'download.dart';
import 'offline_library.dart';
import 'offline_mix.dart';
import 'page_cache.dart';
import 'pending_actions.dart';
import 'phone_library.dart';

final MusicLibrary musicLibrary = MusicLibrary();

/// Nothing to show: never seen before, and no network to get it.
class PageUnavailable implements Exception {
  const PageUnavailable();
}

/// Single way in to albums, playlists, artists... with or without a network.
///
/// Pages are streams: first what is already known, right away, then the fresh
/// version if the account can be reached. What the user changes is applied at
/// once, and sent when possible.
class MusicLibrary extends ChangeNotifier {
  late final PendingActions pending;

  /// Sends a listen to Last.fm. Set by the player once signed in there.
  Future<void> Function(Map<String, dynamic> data, DateTime date)? scrobbler;

  final Map<PendingKind, Set<String>> _loved = {
    for (final PendingKind kind in _pages.keys) kind: {},
  };

  static const Map<PendingKind, String> _pages = {
    PendingKind.favoriteAlbum: 'albums',
    PendingKind.favoriteArtist: 'artists',
    PendingKind.favoritePlaylist: 'playlists',
    PendingKind.favoriteShow: 'shows',
  };

  Future<void> init() async {
    final String folder = (await getApplicationDocumentsDirectory()).path;
    pending = PendingActions(
      JsonFile(p.join(folder, 'pending_actions.json')),
      _send,
    );
    await pending.load();
    for (final MapEntry(key: kind, value: page) in _pages.entries) {
      final Object? items = await pageCache.read(page);
      if (items is List) {
        _loved[kind]!.addAll(items.map((i) => '${(i as Map)['id']}'));
      }
    }
    network.onOnline.addAll([_sendPending, downloadManager.repair]);
    phoneLibrary.addListener(notifyListeners);
    unawaited(pageCache.trim());
  }

  Future<void> _sendPending() async {
    await pending.flush();
    await refreshLovedTracks();
    notifyListeners();
  }

  // ---- Pages ----

  Stream<T> _page<T extends Object>({
    required String key,
    required T Function(Object json) decode,
    required Future<T?> Function() fromDevice,
    required Stream<T?> Function() online,
    T Function(T page)? adjust,
  }) async* {
    T show(T page) => adjust?.call(page) ?? page;
    bool isShown = false;
    try {
      final Object? saved = await pageCache.read(key);
      if (saved != null) {
        yield show(decode(saved));
        isShown = true;
      }
    } catch (e) {
      Logger.root.warning('Unreadable page $key: $e');
    }

    await network.ready;
    if (network.isOnline) {
      T? latest;
      try {
        await for (final T? page in online()) {
          if (page == null) continue;
          latest = page;
          yield show(page);
          isShown = true;
        }
      } catch (e) {
        Logger.root.warning('Could not load $key: $e');
      }
      if (latest != null) {
        await pageCache.write(key, latest);
        return;
      }
    }
    if (isShown) return;

    final T? local = await fromDevice();
    if (local == null) throw const PageUnavailable();
    yield show(local);
  }

  static Stream<T?> _once<T>(Future<T?> page) => Stream.fromFuture(page);

  static T Function(Object) _object<T>(T Function(Map<String, dynamic>) f) =>
      (json) => f(json as Map<String, dynamic>);

  static List<T> Function(Object) _list<T>(
          T Function(Map<String, dynamic>) f) =>
      (json) =>
          [for (final Object? i in json as List) f(i as Map<String, dynamic>)];

  /// Files of the phone: there is nothing to download, or to keep.
  Stream<T> _phone<T extends Object>(T? Function() read) async* {
    await phoneLibrary.ready;
    final T? page = read();
    if (page == null) throw const PageUnavailable();
    yield page;
  }

  Stream<Album> album(String id) => PhoneLibrary.owns(id)
      ? _phone(() => phoneLibrary.album(id))
      : _page(
        key: 'album_$id',
        decode: _object(Album.fromJson),
        fromDevice: () => offlineLibrary.album(id),
        online: () => _once(deezerAPI
            .album(id)
            .then((album) => album.id == null ? null : album)),
      );

  Stream<Artist> artist(String id) => PhoneLibrary.owns(id)
      ? _phone(() => phoneLibrary.artist(id))
      : _page(
        key: 'artist_$id',
        decode: _object(Artist.fromJson),
        fromDevice: () => offlineLibrary.artist(id),
        online: () => _once(deezerAPI
            .completeArtist(id)
            .then((artist) => artist.id == null ? null : artist)),
      );

  Stream<Show> show(String id) => _page(
        key: 'show_$id',
        decode: _object(Show.fromJson),
        fromDevice: () => offlineLibrary.show(id),
        online: () => _once(deezerAPI
            .show(id)
            .then((show) => show.id == null ? null : show)),
      );

  static const int _firstTracks = 100;

  /// A playlist made in Alchemy. What it holds from Deezer is brought up to date.
  Stream<Playlist> _ownPlaylist(String id) async* {
    yield* _phone(() => phoneLibrary.playlist(id));
    final List<Track> others = [
      for (final Track t in phoneLibrary.playlist(id)?.tracks ?? const [])
        if (!PhoneLibrary.owns(t.id)) t,
    ];
    if (others.isEmpty || !await isConnected()) return;
    try {
      await phoneLibrary.updateTracks(
          id, await deezerAPI.completeTracks(others));
    } catch (e) {
      Logger.root.info('Tracks of $id not refreshed: $e');
      return;
    }
    yield* _phone(() => phoneLibrary.playlist(id));
  }

  Stream<Playlist> playlist(String id) => PhoneLibrary.owns(id)
      ? _ownPlaylist(id)
      : _page(
        key: 'playlist_$id',
        decode: _object(Playlist.fromJson),
        fromDevice: () => id == cache.favoritesPlaylistId
            ? _lovedOnDevice()
            : offlineLibrary.playlist(id),
        online: () async* {
          if (isLocalPlaylist(id)) return;
          // The top of the list does not wait for the rest
          final Playlist first =
              await deezerAPI.playlist(id, nb: _firstTracks);
          if (first.id == null) return;
          yield first;
          Playlist whole = first;
          if ((first.trackCount ?? 0) > (first.tracks?.length ?? 0)) {
            whole = await deezerAPI.fullPlaylist(id);
            yield whole;
          }
          if (id == cache.favoritesPlaylistId) {
            await _setLovedTracks(whole.tracks?.map((t) => t.id));
          }
        },
        adjust: _withWishes,
      );

  /// Without an account, the favorites are those kept on the phone.
  Stream<Playlist> lovedTracks() =>
      playlist(network.reason == OfflineReason.noAccount
          ? PhoneLibrary.favoritesId
          : cache.favoritesPlaylistId);

  Future<Playlist?> _lovedOnDevice() async {
    final String id = cache.favoritesPlaylistId;
    final Playlist? downloaded = await offlineLibrary.playlist(id);
    if (downloaded != null) return downloaded;
    final List<Track> tracks = (await offlineLibrary.tracks())
        .where(cache.checkTrackFavorite)
        .toList();
    if (tracks.isEmpty) return null;
    return Playlist(
      id: id,
      title: 'Favorites'.i18n,
      tracks: tracks,
      trackCount: tracks.length,
      duration: Duration.zero,
    );
  }

  /// Adds or removes the tracks that the account does not know about yet.
  Playlist _withWishes(Playlist playlist) {
    final bool isLoved = playlist.id == cache.favoritesPlaylistId;
    for (final PendingAction action in pending.all) {
      final bool isForIt = action.kind == PendingKind.favoriteTrack
          ? isLoved
          : action.kind == PendingKind.playlistTrack &&
              action.playlist == playlist.id;
      if (!isForIt) continue;
      _changeTracks(playlist, action.target, action.add, action.data['track']);
    }
    for (final Track track in playlist.tracks ?? const []) {
      if (isLoved) track.favorite = true;
    }
    return playlist;
  }

  static void _changeTracks(
      Playlist playlist, String id, bool add, Object? json) {
    final List<Track> tracks = List.of(playlist.tracks ?? const []);
    final int before = tracks.length;
    tracks.removeWhere((t) => t.id == id);
    if (add && json is Map<String, dynamic>) {
      tracks.insert(0, Track.fromJson(json));
    }
    playlist
      ..tracks = tracks
      ..trackCount =
          (playlist.trackCount ?? before) + tracks.length - before;
  }

  Stream<List<Playlist>> playlists() => _library(
        PendingKind.favoritePlaylist,
        decode: Playlist.fromJson,
        idOf: (list) => list.id,
        fromDevice: () =>
            offlineLibrary.playlists(except: cache.favoritesPlaylistId),
        online: deezerAPI.getPlaylists,
      ).map((list) => [...phoneLibrary.playlists, ...list]);

  /// Without an account, the library is the music of the phone.
  static List<T> _orPhone<T>(List<T> items, List<T> Function() onPhone) =>
      network.reason == OfflineReason.noAccount
          ? [...onPhone(), ...items]
          : items;

  Stream<List<Album>> albums() => _library(
        PendingKind.favoriteAlbum,
        decode: Album.fromJson,
        idOf: (album) => album.id,
        fromDevice: () => offlineLibrary.albums(withPartial: true),
        online: deezerAPI.getAlbums,
      ).map((list) => _orPhone(list, () => phoneLibrary.albums));

  Stream<List<Artist>> artists() => _library(
        PendingKind.favoriteArtist,
        decode: Artist.fromJson,
        idOf: (artist) => artist.id,
        fromDevice: offlineLibrary.artists,
        online: deezerAPI.getArtists,
      ).map((list) => _orPhone(list, () => phoneLibrary.artists));

  Stream<List<Show>> shows() => _library(
        PendingKind.favoriteShow,
        decode: Show.fromJson,
        idOf: (show) => show.id,
        fromDevice: offlineLibrary.shows,
        online: deezerAPI.getUserShows,
      );

  Stream<List<T>> _library<T>(
    PendingKind kind, {
    required T Function(Map<String, dynamic>) decode,
    required String? Function(T item) idOf,
    required Future<List<T>> Function() fromDevice,
    required Future<List<T>> Function() online,
  }) =>
      _page<List<T>>(
        key: _pages[kind]!,
        decode: _list(decode),
        fromDevice: fromDevice,
        online: () => _once(online().then((items) {
          // An error also gives an empty list: do not forget everything for it
          if (items.isEmpty && _loved[kind]!.isNotEmpty) return null;
          return items;
        })),
        adjust: (items) {
          final List<T> out = List.of(items)
            ..removeWhere((i) => pending.wish(kind, idOf(i) ?? '') == false);
          final Set<String?> known = out.map(idOf).toSet();
          for (final PendingAction action in pending.all) {
            final Object? json = action.data['item'];
            if (action.kind == kind &&
                action.add &&
                !known.contains(action.target) &&
                json is Map<String, dynamic>) {
              out.insert(0, decode(json));
            }
            if (kind == PendingKind.favoritePlaylist &&
                action.kind == PendingKind.createPlaylist &&
                !known.contains(action.target)) {
              out.insert(0, decode(_localPlaylist(action).toJson()));
            }
          }
          _loved[kind]!
            ..clear()
            ..addAll(out.map(idOf).whereType<String>());
          return out;
        },
      );

  // ---- Playable ----

  bool isPlayable(String? trackId) => PhoneLibrary.owns(trackId)
      ? phoneLibrary.has(trackId)
      : network.isOnline || !network.isKnown || offlineLibrary.hasTrack(trackId);

  /// Downloaded, or a file of the phone: plays without a network.
  bool isOnDevice(String? trackId) => PhoneLibrary.owns(trackId)
      ? phoneLibrary.has(trackId)
      : offlineLibrary.hasTrack(trackId);

  int countOnDevice(Iterable<Track>? tracks) =>
      tracks?.where((t) => isOnDevice(t.id)).length ?? 0;

  /// Endless mix made from the device, for when Flow cannot be reached: the
  /// downloads, or the music of the phone if there are none.
  Future<List<Track>> offlineFlow({int length = 100}) async {
    final List<Track> downloads = await offlineLibrary.tracks();
    return _mix().build(
        downloads.isEmpty ? phoneLibrary.tracks : downloads,
        length: length);
  }

  Future<List<Track>> offlineMixAround(Artist artist) async =>
      PhoneLibrary.owns(artist.id)
          ? _mix().around(
              phoneLibrary.artist(artist.id!) ?? artist, phoneLibrary.tracks)
          : _mix().around(artist, await offlineLibrary.tracks());

  OfflineMix _mix() => OfflineMix(
        isLoved: cache.checkTrackFavorite,
        history: [for (final Track t in cache.history) t.id ?? ''],
      );

  // ---- Lyrics ----

  Future<LyricsFull?> lyrics(Track track) async {
    final String id = track.id ?? '';
    final LyricsFull? saved = await offlineLibrary.lyrics(id);
    if (saved != null) return saved;
    final Object? seen = await pageCache.read('lyrics_$id');
    if (seen is Map<String, dynamic>) return LyricsFull.fromJson(seen);
    if (!await isConnected() &&
        !(PhoneLibrary.owns(id) &&
            network.reason == OfflineReason.noAccount)) {
      return null;
    }
    try {
      final LyricsFull lyrics = await deezerAPI.lyrics(track);
      if (!lyrics.isLoaded() || lyrics.errorMessage != null) return null;
      unawaited(pageCache.write('lyrics_$id', lyrics));
      return lyrics;
    } catch (e) {
      Logger.root.info('No lyrics for $id: $e');
      return null;
    }
  }

  // ---- Changes ----

  bool isLoved(PendingKind kind, String? id) =>
      pending.wish(kind, id ?? '') ?? _loved[kind]?.contains(id) ?? false;

  Future<void> _do(PendingAction action) async {
    await pending.add(action);
    notifyListeners();
    if (network.isOnline) unawaited(pending.flush().then((_) => notifyListeners()));
  }

  Future<void> loveTrack(Track track, bool isLoved) async {
    final String? id = track.id;
    if (id == null) return;
    if (PhoneLibrary.owns(id)) return phoneLibrary.setLoved(track, isLoved);
    track.favorite = isLoved;
    cache.setTrackFavorite(id, isLoved);
    unawaited(cache.save());
    unawaited(offlineLibrary.setFavorite(id, isLoved));
    await _do(PendingAction(
      PendingKind.favoriteTrack,
      id,
      add: isLoved,
      data: isLoved ? {'track': _plain(track)} : const {},
    ));
    await _updatePlaylistPage(
        cache.favoritesPlaylistId, id, isLoved, _plain(track));
  }

  /// JSON without objects inside, as read back from a file
  static Map<String, dynamic> _plain(Track track) => {
        'id': track.id,
        'title': track.title,
        'duration': track.duration.inMicroseconds,
        'album': {
          'id': track.album?.id,
          'title': track.album?.title,
        },
        'artists': [
          for (final Artist a in track.artists ?? const [])
            {'id': a.id, 'name': a.name},
        ],
        'image': track.image?.toJson(),
        'explicit': track.explicit,
        'trackNumber': track.trackNumber,
        'diskNumber': track.diskNumber,
        'playbackDetails': track.playbackDetails,
        'favorite': track.favorite,
      };

  Future<void> _updatePlaylistPage(
      String id, String trackId, bool add, Map<String, dynamic> json) async {
    final Object? saved = await pageCache.read('playlist_$id');
    if (saved is! Map<String, dynamic>) return;
    final Playlist page = Playlist.fromJson(saved);
    _changeTracks(page, trackId, add, json);
    await pageCache.write('playlist_$id', page);
  }

  Future<void> loveAlbum(Album album, bool isLoved) =>
      _love(PendingKind.favoriteAlbum, album.id, isLoved, {
        'id': album.id,
        'title': album.title,
        'artists': [
          for (final Artist a in album.artists ?? const [])
            {'id': a.id, 'name': a.name},
        ],
        'image': album.image?.toJson(),
        'releaseDate': album.releaseDate,
      });

  Future<void> loveArtist(Artist artist, bool isLoved) =>
      _love(PendingKind.favoriteArtist, artist.id, isLoved, {
        'id': artist.id,
        'name': artist.name,
        'albums': const <Object>[],
        'topTracks': const <Object>[],
        'image': artist.image?.toJson(),
        'fans': artist.fans,
      });

  Future<void> lovePlaylist(Playlist playlist, bool isLoved) =>
      _love(PendingKind.favoritePlaylist, playlist.id, isLoved, {
        'id': playlist.id,
        'title': playlist.title,
        'image': playlist.image?.toJson(),
        'trackCount': playlist.trackCount,
        'user': playlist.user?.toJson(),
        'addedDate': '${DateTime.now()}',
      });

  Future<void> loveShow(Show show, bool isLoved) =>
      _love(PendingKind.favoriteShow, show.id, isLoved, {
        'id': show.id,
        'name': show.name,
        'description': show.description,
        'image': show.image?.toJson(),
      });

  Future<void> _love(PendingKind kind, String? id, bool isLoved,
      Map<String, dynamic> item) async {
    if (id == null) return;
    isLoved ? _loved[kind]!.add(id) : _loved[kind]!.remove(id);
    final Object? saved = await pageCache.read(_pages[kind]!);
    if (saved is List) {
      await pageCache.write(_pages[kind]!, [
        if (isLoved) item,
        for (final Object? i in saved)
          if ((i as Map)['id'] != id) i,
      ]);
    }
    await _do(PendingAction(kind, id,
        add: isLoved, data: isLoved ? {'item': item} : const {}));
  }

  static bool isLocalPlaylist(String? id) => id?.startsWith('local_') ?? false;

  Playlist _localPlaylist(PendingAction action) => Playlist(
        id: action.target,
        title: action.data['title'] as String?,
        trackCount: (action.data['tracks'] as List?)?.length ?? 0,
        user: User(id: deezerAPI.userId, name: cache.userName),
        library: true,
        duration: Duration.zero,
        addedDate: '${action.date}',
      );

  /// Creates a playlist now, or as soon as there is a network. Returns its id,
  /// temporary in the second case.
  ///
  /// [isOnPhone] keeps it in Alchemy: it can then mix files of the phone and
  /// tracks from Deezer.
  Future<String?> createPlaylist({
    required String title,
    bool isOnPhone = false,
    bool isPrivate = true,
    bool isCollaborative = false,
    List<int>? picture,
    List<Track> tracks = const [],
  }) async {
    if (isOnPhone) return phoneLibrary.createPlaylist(title, tracks);
    if (await isConnected()) {
      final String id = await deezerAPI.createPlaylist(
        title: title,
        isPrivate: isPrivate,
        isCollaborative: isCollaborative,
        pictureData: picture,
        trackIds: [for (final Track t in tracks) t.id!],
      );
      notifyListeners();
      return id.isEmpty ? null : id;
    }
    final String id = 'local_${DateTime.now().millisecondsSinceEpoch}';
    final PendingAction action =
        PendingAction(PendingKind.createPlaylist, id, data: {
      'title': title,
      'isPrivate': isPrivate,
      'isCollaborative': isCollaborative,
      'tracks': [for (final Track t in tracks) t.id],
    });
    await pageCache.write(
        'playlist_$id', _localPlaylist(action)..tracks = List.of(tracks));
    await _do(action);
    return id;
  }

  Future<void> addToPlaylist(Track track, Playlist playlist) =>
      _changePlaylist(track, playlist, true);

  Future<void> removeFromPlaylist(Track track, Playlist playlist) =>
      _changePlaylist(track, playlist, false);

  Future<void> _changePlaylist(
      Track track, Playlist playlist, bool add) async {
    final String listId = playlist.id!;
    if (PhoneLibrary.owns(listId)) {
      return add
          ? phoneLibrary.addToPlaylist(listId, track)
          : phoneLibrary.removeFromPlaylist(listId, track.id!);
    }
    if (PhoneLibrary.owns(track.id)) {
      throw ArgumentError('A file of the phone cannot go to Deezer');
    }
    final Map<String, dynamic> json = _plain(track);
    await _updatePlaylistPage(listId, track.id!, add, json);
    final PendingAction? creation =
        pending.find(PendingKind.createPlaylist, listId);
    if (creation != null) {
      // Not created yet: it will be, with the right tracks
      final List<Object?> tracks = creation.data['tracks'] as List<Object?>;
      tracks.remove(track.id);
      if (add) tracks.add(track.id);
      await pending.save();
      notifyListeners();
      return;
    }
    await _do(PendingAction(
      PendingKind.playlistTrack,
      track.id!,
      playlist: listId,
      add: add,
      data: add ? {'track': json} : const {},
    ));
  }

  /// Deletes a playlist of the user. Asks the account at once: this one cannot
  /// be taken back.
  Future<void> deletePlaylist(Playlist playlist) async {
    final String id = playlist.id!;
    if (PhoneLibrary.owns(id)) return phoneLibrary.deletePlaylist(id);
    if (isLocalPlaylist(id)) {
      await pending.removeWhere((a) => a.target == id || a.playlist == id);
    } else {
      await deezerAPI.deletePlaylist(id);
    }
    _loved[PendingKind.favoritePlaylist]!.remove(id);
    await pageCache.delete('playlist_$id');
    final Object? saved = await pageCache.read('playlists');
    if (saved is List) {
      await pageCache.write('playlists', [
        for (final Object? i in saved)
          if ((i as Map)['id'] != id) i,
      ]);
    }
    await offlineLibrary.removePlaylist(id);
    notifyListeners();
  }

  /// Tells Deezer and Last.fm about a listen, later if needed.
  Future<void> logListen(String trackId) =>
      _do(PendingAction(PendingKind.listen, trackId));

  Future<void> scrobble(Map<String, dynamic> data) =>
      _do(PendingAction(PendingKind.scrobble, data['track'] as String,
          data: data));

  Future<PendingResult> _send(PendingAction action) async {
    // Failures are thrown, except by the calls that swallow them
    if (network.isOffline) return PendingResult.failed;
    PendingResult result(bool isDone) => isDone
        ? PendingResult.done
        : network.isOffline
            ? PendingResult.failed
            : PendingResult.refused;
    final String id = action.target;
    switch (action.kind) {
      case PendingKind.favoriteTrack:
        return result(action.add
            ? await deezerAPI.addFavoriteTrack(id)
            : await deezerAPI.removeFavorite(id));
      case PendingKind.favoriteAlbum:
        return result(action.add
            ? await deezerAPI.addFavoriteAlbum(id)
            : await deezerAPI.removeAlbum(id));
      case PendingKind.favoriteArtist:
        return result(action.add
            ? await deezerAPI.addFavoriteArtist(id)
            : await deezerAPI.removeArtist(id));
      case PendingKind.favoritePlaylist:
        return result(action.add
            ? await deezerAPI.addPlaylist(id)
            : await deezerAPI.removePlaylist(id));
      case PendingKind.favoriteShow:
        return result(action.add
            ? await deezerAPI.addShow(id)
            : await deezerAPI.removeShow(id));
      case PendingKind.playlistTrack:
        return result(action.add
            ? await deezerAPI.addToPlaylist(id, action.playlist!)
            : await deezerAPI.removeFromPlaylist(id, action.playlist!));
      case PendingKind.createPlaylist:
        final String created = await deezerAPI.createPlaylist(
          title: action.data['title'] as String,
          isPrivate: action.data['isPrivate'] as bool? ?? true,
          isCollaborative: action.data['isCollaborative'] as bool? ?? false,
          trackIds: List<String>.from(action.data['tracks'] as List),
        );
        if (created.isEmpty) return result(false);
        await _replaceLocalPlaylist(id, created);
        return PendingResult.done;
      case PendingKind.listen:
        return result(await deezerAPI.logListen(id, date: action.date));
      case PendingKind.scrobble:
        // Last.fm ignores what is older than two weeks
        if (DateTime.now().difference(action.date).inDays >= 14) {
          return PendingResult.done;
        }
        final Future<void> Function(Map<String, dynamic>, DateTime)? send =
            scrobbler;
        if (send == null) return PendingResult.refused;
        await send(action.data, action.date);
        return PendingResult.done;
    }
  }

  Future<void> _replaceLocalPlaylist(String localId, String id) async {
    final Object? saved = await pageCache.read('playlist_$localId');
    if (saved is Map<String, dynamic>) {
      await pageCache.write('playlist_$id', {...saved, 'id': id});
      await pageCache.delete('playlist_$localId');
    }
  }

  /// Hearts of every track, as the account knows them.
  Future<void> refreshLovedTracks() async {
    if (!await isConnected()) return;
    List<String>? ids;
    try {
      ids = await deezerAPI.getFavoriteTrackIds();
    } catch (e) {
      Logger.root.info('Favorite tracks not listed: $e');
    }
    // This list can come back empty or cut. The playlist of the favorites says
    // how many there are.
    final String playlistId = cache.favoritesPlaylistId;
    if (playlistId.isNotEmpty) {
      final int count =
          (await deezerAPI.playlist(playlistId, nb: 1)).trackCount ?? 0;
      if ((ids?.length ?? 0) < count) {
        final Playlist playlist = await deezerAPI.fullPlaylist(playlistId);
        ids = [for (final Track t in playlist.tracks ?? []) t.id ?? ''];
      }
    }
    await _setLovedTracks(ids);
  }

  Future<void> _setLovedTracks(Iterable<String?>? ids) async {
    if (ids == null) return;
    final Set<String> loved = {...ids.nonNulls}..remove('');
    for (final PendingAction action in pending.all) {
      if (action.kind != PendingKind.favoriteTrack) continue;
      action.add ? loved.add(action.target) : loved.remove(action.target);
    }
    if (setEquals(loved, cache.libraryTracks?.toSet())) return;
    cache.libraryTracks = loved.toList();
    notifyListeners();
    await cache.save();
  }

  /// Forgets everything about the account, when logging out.
  Future<void> clear() async {
    await pending.removeWhere((_) => true);
    for (final Set<String> ids in _loved.values) {
      ids.clear();
    }
    await pageCache.clear();
    notifyListeners();
  }
}
