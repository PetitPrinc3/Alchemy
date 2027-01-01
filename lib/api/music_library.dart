import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../settings.dart';
import '../utils/connectivity.dart';
import '../utils/json_file.dart';
import 'cache.dart';
import 'catalog.dart';
import 'clips.dart';
import 'definitions.dart';
import 'download.dart';
import 'episode_progress.dart';
import 'http_client.dart';
import 'library_finder.dart';
import 'listening.dart';
import 'lyrics_finder.dart';
import 'made_lists.dart';
import 'offline_library.dart';
import 'offline_mix.dart';
import 'page_cache.dart';
import 'phone_library.dart';
import 'podcast_news.dart';
import 'scrobbles.dart';
import 'tastes.dart';
import 'user_library.dart';
import 'version_finder.dart';
import 'waiting.dart';
import 'youtube_podcasts.dart';

final MusicLibrary musicLibrary = MusicLibrary();

final PodcastNews podcastNews = PodcastNews(
  followed: () => userLibrary.shows,
  find: (show) async {
    waiting.now(show);
    return await waiting.find(show.id!) as Show?;
  },
  read: catalog.podcasts.news,
  progress: episodeProgress,
);

/// Nothing to show: never seen before, and no network to get it.
class PageUnavailable implements Exception {
  const PageUnavailable();
}

/// Single way in to albums, playlists, artists... with or without a network.
///
/// Pages are streams: first what is already known, right away, then the fresh
/// version if there is a network. The library itself is on the phone: what the
/// user changes there is saved at once.
class MusicLibrary extends ChangeNotifier {
  late final Scrobbles scrobbles;

  Future<void> init() async {
    final String folder = (await getApplicationDocumentsDirectory()).path;
    userLibrary.isLatestFirst = () => settings.latestFavoritesFirst;
    await userLibrary.open(JsonFile(p.join(folder, 'library.json')));
    waiting.addMissing(userLibrary.missingIds);
    // Up to a hundred thousand tracks: the app does not wait for them
    final Future<void> opening = listening.open(
      JsonFile(p.join(folder, 'listening.json')),
      JsonFile(p.join(folder, 'listening_elsewhere.json')),
    );
    unawaited(opening.catchError((Object e, StackTrace st) {
      Logger.root.severe('History not read', e, st);
    }));
    await podcastNews.open(JsonFile(p.join(folder, 'podcasts.json')));
    await clipSongs.open();
    await otherVersions.open(JsonFile(p.join(folder, 'refused.json')));
    scrobbles = Scrobbles(JsonFile(p.join(folder, 'scrobbles.json')));
    await scrobbles.load();
    network.onOnline.addAll([scrobbles.flush, downloadManager.repair]);
    userLibrary.addListener(notifyListeners);
    phoneLibrary.addListener(() {
      unawaited(userLibrary.followFiles(phoneLibrary));
      notifyListeners();
    });
    unawaited(pageCache.trim());
  }

  // ---- Pages ----

  Stream<T> _page<T extends Object>({
    required String key,
    required T Function(Map<String, dynamic> json) decode,
    required Future<T?> Function() fromDevice,
    required Stream<T> Function(T? known) online,
  }) async* {
    T? known;
    try {
      final Object? saved = await pageCache.read(key);
      if (saved is Map<String, dynamic>) {
        known = decode(saved);
        yield known;
      }
    } catch (e) {
      Logger.root.warning('Unreadable page $key: $e');
    }

    if (await isConnected()) {
      T? latest;
      try {
        await for (final T page in online(known)) {
          latest = page;
          yield page;
        }
      } catch (e) {
        Logger.root.warning('Could not load $key: $e');
      }
      if (latest != null) {
        await pageCache.write(key, latest);
        return;
      }
    }
    if (known != null) return;

    final T? local = await fromDevice();
    if (local == null) throw const PageUnavailable();
    yield local;
  }

  /// The episodes of a podcast, as they were last seen: to play one of them at
  /// once, and those that go with it.
  Future<List<ShowEpisode>> knownEpisodes(String showId, String episodeId) async {
    bool isThere(List<ShowEpisode>? list) =>
        list?.any((e) => e.id == episodeId) ?? false;
    try {
      final Object? saved = await pageCache.read('show_$showId');
      if (saved is Map<String, dynamic>) {
        final List<ShowEpisode>? page = Show.fromJson(saved).episodes;
        if (isThere(page)) return page!;
      }
    } catch (e) {
      Logger.root.warning('Unreadable podcast $showId: $e');
    }
    final List<ShowEpisode> latest = podcastNews.episodesOf(showId);
    return isThere(latest) ? latest : const [];
  }

  /// All that is said about an episode. The lists of YouTube only have its first
  /// words, and the end is cut in what is left unfinished.
  Future<String> episodeNotes(ShowEpisode episode, Show show) async {
    final String known = episode.description?.trim() ?? '';
    String? whole;
    try {
      final String? video = YouTubePodcasts.videoOf(episode.url);
      if (video == null) {
        final List<ShowEpisode> feed =
            await knownEpisodes(show.id ?? '', episode.id ?? '');
        whole = feed.where((e) => e.id == episode.id).firstOrNull?.description;
      } else {
        final String key = 'notes_$video';
        final Object? saved = await pageCache.read(key);
        if (saved is Map) {
          whole = saved['text'] as String?;
        } else if (network.isOnline) {
          whole = await catalog.podcasts.youtube?.notes(video);
          if (whole != null) await pageCache.write(key, {'text': whole});
        }
      }
    } catch (e) {
      Logger.root.info('Notes of ${episode.title} not read: $e');
    }
    return (whole?.trim().length ?? 0) > known.length ? whole!.trim() : known;
  }

  /// Files of the phone: there is nothing to download, or to keep.
  Stream<T> _phone<T extends Object>(T? Function() read) async* {
    await phoneLibrary.ready;
    yield* _own(read);
  }

  Stream<T> _own<T extends Object>(T? Function() read) async* {
    final T? page = read();
    if (page == null) throw const PageUnavailable();
    yield page;
  }

  /// Still under the name it has on another service: found first.
  Stream<T> _found<T extends Object>(
      String id, Stream<T> Function(String id) open) async* {
    Object? found;
    try {
      found = await waiting.find(id);
    } catch (e) {
      Logger.root.info('$id not found yet: $e');
    }
    final String? real = found == null ? null : waiting.idNow(id);
    if (real == null) throw const PageUnavailable();
    yield* open(real);
  }

  Stream<Album> album(String id) => PhoneLibrary.owns(id)
      ? _phone(() => phoneLibrary.album(id))
      : Waiting.owns(id)
      ? _found(id, album)
      : _page(
          key: 'album_$id',
          decode: Album.fromJson,
          fromDevice: () => offlineLibrary.album(id),
          online: (_) => Stream.fromFuture(catalog.album(id)),
        );

  Stream<Artist> artist(String id) => PhoneLibrary.owns(id)
      ? _phone(() => phoneLibrary.artist(id))
      : Waiting.owns(id)
      ? _found(id, artist)
      : _page(
          key: 'artist_$id',
          decode: Artist.fromJson,
          fromDevice: () => offlineLibrary.artist(id),
          online: (_) => Stream.fromFuture(catalog.artist(id)),
        );

  Stream<Show> show(String id, {Show? known}) => Waiting.owns(id)
      ? _found(id, (id) => show(id, known: waiting.now(known ?? Show(id: id))))
      : _page(
        key: 'show_$id',
        decode: Show.fromJson,
        fromDevice: () => offlineLibrary.show(id),
        online: (saved) =>
            catalog.show(id, known: known ?? saved),
      );

  /// Made here, with what the network gives. Offline, as it was downloaded.
  Stream<Playlist> _made(String id) async* {
    final Playlist? saved =
        network.isOffline ? await offlineLibrary.playlist(id) : null;
    yield saved ?? await madeLists.open(id);
  }

  Stream<Playlist> playlist(String id) => UserLibrary.owns(id)
      ? _own(() => userLibrary.playlist(id))
      : MadeLists.owns(id)
      ? _made(id)
      : _page(
          key: 'playlist_$id',
          decode: Playlist.fromJson,
          fromDevice: () => offlineLibrary.playlist(id),
          online: (_) async* {
            // The top of the list does not wait for the rest
            final Playlist first = await catalog.playlist(id);
            yield first;
            if ((first.trackCount ?? 0) > (first.tracks?.length ?? 0) &&
                !Catalog.isMix(id)) {
              yield await catalog.wholePlaylist(id);
            }
          },
        );

  Stream<Playlist> lovedTracks() => playlist(UserLibrary.favoritesId);

  /// Those of the user, then those they added.
  Stream<List<Playlist>> playlists() => Stream.value(
      [...userLibrary.playlists, ...userLibrary.lovedPlaylists]);

  Stream<List<Album>> albums() => Stream.value(userLibrary.albums);
  Stream<List<Artist>> artists() => Stream.value(userLibrary.artists);
  Stream<List<Show>> shows() => Stream.value(userLibrary.shows);

  /// Found on the phone: its files, and the playlists of the user.
  SearchResults searchPhone(String query, {int limit = 100}) =>
      phoneLibrary.search(query, limit: limit)
        ..playlists = userLibrary.searchPlaylists(query);

  /// The most played this year, or lately, the first one first.
  List<Track> topTracks({int count = 50}) {
    final List<PlayedTrack> year =
        listening.top(year: DateTime.now().year, count: count);
    if (year.length >= 10) return [for (final PlayedTrack t in year) t.toTrack()];
    final Map<String?, (Track, int)> plays = {};
    for (final Track track in cache.history) {
      plays[track.id] = (track, (plays[track.id]?.$2 ?? 0) + 1);
    }
    final List<(Track, int)> often =
        plays.values.where((p) => p.$2 > 1).toList()
          ..sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final (Track track, _) in often.take(count)) track];
  }

  // ---- Playable ----

  bool isPlayable(String? trackId) => PhoneLibrary.owns(trackId)
      ? phoneLibrary.has(trackId)
      : !waiting.isMissing(trackId) &&
          (network.isOnline ||
              !network.isKnown ||
              offlineLibrary.hasTrack(trackId));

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
        isLoved: isTrackLoved,
        taste: Tastes.now().of,
        history: [for (final Track t in cache.history) t.id ?? ''],
      );

  // ---- Lyrics ----

  final Map<String, Future<Lyrics?>> _lyricsAsked = {};

  /// The player and the notification ask for the same ones at the same time.
  Future<Lyrics?> lyrics(Track track) {
    final String id = track.id ?? '';
    return _lyricsAsked[id] ??= _findLyrics(track)
        .whenComplete(() => unawaited(_lyricsAsked.remove(id)));
  }

  Future<Lyrics?> _findLyrics(Track track) async {
    final String id = track.id ?? '';
    final Lyrics? saved = await offlineLibrary.lyrics(id);
    if (saved != null) return saved;
    final Object? seen = await pageCache.read('lyrics_$id');
    if (seen is Map<String, dynamic>) return Lyrics.fromJson(seen);
    if (!settings.showLyrics || !await isConnected()) return null;
    try {
      final Lyrics? lyrics = await LyricsFinder(httpClient).find(track);
      if (lyrics == null) return null;
      unawaited(pageCache.write('lyrics_$id', lyrics));
      return lyrics;
    } catch (e) {
      Logger.root.info('No lyrics for $id: $e');
      return null;
    }
  }

  // ---- Changes ----

  bool isLoved(LibraryKind kind, String? id) => userLibrary.isLoved(kind, id);
  bool isTrackLoved(Track track) => isLoved(LibraryKind.tracks, track.id);

  /// The library keeps the song of a clip, not one that waits for it.
  Future<Track> _settled(Track track) async {
    final Track now = waiting.now(track);
    if (!Waiting.isClip(now.id)) return now;
    try {
      return await waiting.findTrack(now) ?? Waiting.videoOf(now);
    } catch (e) {
      Logger.root.info('${now.title} kept as a video: $e');
      return Waiting.videoOf(now);
    }
  }

  Future<void> loveTrack(Track track, bool isLoved) async {
    track = await _settled(track);
    if (track.id == null) return;
    track.favorite = isLoved;
    unawaited(offlineLibrary.setFavorite(track.id!, isLoved));
    await userLibrary.setLoved(LibraryKind.tracks, track, isLoved);
  }

  Future<void> loveAlbum(Album album, bool isLoved) =>
      userLibrary.setLoved(
          LibraryKind.albums, waiting.now(album), isLoved);
  Future<void> loveArtist(Artist artist, bool isLoved) =>
      userLibrary.setLoved(
          LibraryKind.artists, waiting.now(artist), isLoved);
  Future<void> lovePlaylist(Playlist playlist, bool isLoved) =>
      userLibrary.setLoved(LibraryKind.playlists, playlist, isLoved);
  Future<void> loveShow(Show show, bool isLoved) =>
      userLibrary.setLoved(
          LibraryKind.shows, waiting.now(show), isLoved);

  /// Returns its id.
  Future<String> createPlaylist(String title,
          {List<Track> tracks = const []}) =>
      userLibrary.createPlaylist(title, tracks.map(waiting.now).toList());

  Future<void> addToPlaylist(Track track, Playlist playlist) async =>
      userLibrary.addToPlaylist(playlist.id!, [await _settled(track)]);

  Future<void> removeFromPlaylist(Track track, Playlist playlist) =>
      userLibrary.removeFromPlaylist(playlist.id!, waiting.now(track).id!);

  /// Deletes a playlist of the user, and its downloads.
  Future<void> deletePlaylist(Playlist playlist) async {
    await userLibrary.deletePlaylist(playlist.id!);
    await downloadManager.removePlaylist(playlist.id!);
  }

  /// Tells Last.fm about a listen, later if needed.
  Future<void> scrobble(Map<String, dynamic> track) async {
    await scrobbles.add(track);
    if (network.isOnline) unawaited(scrobbles.flush());
  }
}
