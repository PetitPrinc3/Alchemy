import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import '../settings.dart';
import '../translations.i18n.dart';
import '../ui/cached_image.dart';
import '../utils/connectivity.dart';
import '../utils/cover_url.dart';
import '../utils/export_names.dart';
import '../utils/file_utils.dart';
import '../utils/navigator_keys.dart';
import 'catalog.dart';
import 'definitions.dart';
import 'http_client.dart';
import 'library_finder.dart';
import 'lyrics_finder.dart';
import 'made_lists.dart';
import 'offline_library.dart';
import 'phone_library.dart';
import 'user_library.dart';
import 'waiting.dart';
import 'youtube_podcasts.dart';

DownloadManager downloadManager = DownloadManager();

class DownloadManager {
  //Platform channels
  static MethodChannel get platform =>
      MethodChannel('io.github.petitprinc3.alchemy/native');
  static EventChannel get eventChannel =>
      EventChannel('io.github.petitprinc3.alchemy/events');

  bool running = false;
  int queueSize = 0;

  StreamController serviceEvents = StreamController.broadcast();
  String? offlinePath;

  //Start/Resume downloads
  Future start() async {
    //Returns whether service is bound or not, the delay is really shitty/hacky way, until i find a real solution
    await updateServiceSettings();
    await platform.invokeMethod('start');
  }

  //Stop/Pause downloads
  Future stop() async {
    await platform.invokeMethod('stop');
  }

  Future<void>? _opening;

  /// Opens the offline library. Needs no activity: Android Auto and the widgets
  /// use it while the app itself is closed.
  Future<void> openLibrary() => _opening ??= _openLibrary();

  Future<void> _openLibrary() async {
    final Directory storage = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    offlinePath = p.join(storage.path, 'offline/');
    await Directory(offlinePath!).create(recursive: true);
    await offlineLibrary.open(
      p.join(await getDatabasesPath(), 'offline.db'),
      offlinePath!,
    );
  }

  bool _isListening = false;

  /// Connects to the download service. Needs the activity.
  Future init() async {
    await openLibrary();
    if (!_isListening) {
      _isListening = true;
      eventChannel.receiveBroadcastStream().listen(_onServiceEvent);
    }
    await updateServiceSettings();
    await platform.invokeMethod('loadDownloads');
    await repair();
  }

  void _onServiceEvent(dynamic e) {
    final event = e as Map<dynamic, dynamic>;
    switch (event['eventType'] as String?) {
      case 'downloadState':
        final data = event['data'] as Map<dynamic, dynamic>;
        running = data['running'] as bool;
        queueSize = data['queueSize'] as int;
        serviceEvents.add({
          'action': 'onStateChange',
          'running': running,
          'queueSize': queueSize
        });
      case 'downloadProgress':
        final Map<String, double> running = Map.of(progress.value);
        for (final update in event['data'] as List<dynamic>) {
          _onProgress(update as Map<dynamic, dynamic>, running);
        }
        progress.value = running;
        serviceEvents.add({'action': 'onProgress', 'data': event['data']});
      default:
        //Forward other/unknown events
        serviceEvents.add(e);
    }
  }

  // ---- Description of what was downloaded ----

  /// Tracks sent to the service. Once downloaded, their description is saved
  /// from here instead of being asked again.
  final Map<String, Track> _requested = {};
  final Map<String, (ShowEpisode, Show?)> _requestedEpisodes = {};
  final Map<String, Completer<bool>> _waiting = {};
  final Set<String> _saving = {};

  /// Downloads in progress, by track: between 0 and 1
  final ValueNotifier<Map<String, double>> progress = ValueNotifier(const {});

  /// The service reports the same state several times, for each running download.
  void _onProgress(
      Map<dynamic, dynamic> update, Map<String, double> running) {
    final String? id = update['trackId'] as String?;
    if (id == null) return;
    final DownloadState state = DownloadState.values[update['state'] as int];
    if (state == DownloadState.DOWNLOADING || state == DownloadState.POST) {
      final int total = update['size'] as int? ?? 0;
      running[id] = total <= 0
          ? 0
          : ((update['received'] as int? ?? 0) / total).clamp(0.0, 1.0);
    } else {
      running.remove(id);
    }
    if (state == DownloadState.DONE) {
      if (update['private'] == true &&
          !offlineLibrary.hasTrack(id) &&
          _saving.add(id)) {
        _describe(id, isEpisode: update['isEpisode'] == true)
            .whenComplete(() => _saving.remove(id));
      }
      _waiting.remove(id)?.complete(true);
    } else if (state == DownloadState.ERROR ||
        state == DownloadState.UNAVAILABLE) {
      _waiting.remove(id)?.complete(false);
    }
  }

  /// Saves title, cover, artists and lyrics of a file that is on the device.
  Future<void> _describe(String id, {bool isEpisode = false}) async {
    try {
      if (isEpisode) {
        final (ShowEpisode, Show?)? known = _requestedEpisodes.remove(id);
        // Downloaded while the app was closed: nothing tells what it is
        if (known == null) return;
        final ShowEpisode episode = known.$1;
        final Show show = known.$2 ?? episode.show ?? Show();
        await offlineLibrary.saveEpisode(episode, show);
        await _saveImage(episode.image);
        await _saveImage(show.image);
        return;
      }
      final Track track = _requested.remove(id) ?? await catalog.track(id);
      if (track.id == null) return;
      track.favorite = userLibrary.isLoved(LibraryKind.tracks, id);
      // Visible at once, then completed with what takes more time
      await offlineLibrary.saveTrack(track);
      await _saveImage(track.image);
      if (settings.downloadLyrics &&
          settings.showLyrics &&
          await _addLyrics(track)) {
        await offlineLibrary.saveTrack(track);
      }
      for (final Artist artist in track.artists ?? const []) {
        await _completeArtist(artist);
      }
    } catch (e, st) {
      // [repair] will try again
      Logger.root.severe('Could not describe the download $id', e, st);
    }
  }

  Future<bool> _addLyrics(Track track) async {
    try {
      track.lyrics = await LyricsFinder(httpClient).find(track);
      return track.lyrics != null;
    } catch (e) {
      Logger.root.info('No lyrics for ${track.id}: $e');
      return false;
    }
  }

  final Set<String> _completedArtists = {};
  Future<void> _completeArtist(Artist artist) async {
    final String? id = artist.id;
    if (id == null || !_completedArtists.add(id)) return;
    try {
      final Artist full = await catalog.artist(id);
      if (full.id == null) return;
      await offlineLibrary.saveArtist(full);
      if (settings.downloadArtistImages) await _saveImage(full.image);
    } catch (e) {
      _completedArtists.remove(id);
      Logger.root.info('Could not complete the artist $id: $e');
    }
  }

  Future<void>? _repairing;

  /// Puts the library back in line with the files: some may have been deleted,
  /// or downloaded while the app was closed.
  Future<void> repair() =>
      _repairing ??= _repair().whenComplete(() => _repairing = null);

  Future<void> _repair() async {
    final List<String> unknown = await offlineLibrary.reconcile();
    if (unknown.isEmpty || !await isConnected()) return;
    Logger.root.info('Describing ${unknown.length} downloads');
    for (final String id in unknown) {
      if (network.isOffline) return;
      if (_saving.add(id)) {
        await _describe(id, isEpisode: id.startsWith('ep_'));
        _saving.remove(id);
      }
    }
  }

  Future<void> _saveImage(ImageDetails? image) async {
    final String? url = image?.full;
    if (url == null || !url.startsWith('http') || offlinePath == null) return;
    final String hash = CoverUrl.keyOf(url);
    final File file = File(p.join(offlinePath!, 'images', '$hash.jpg'));
    try {
      if (!await file.exists()) {
        final http.Response response =
            await httpClient.get(Uri.parse(CoverUrl.sized(url, 1000)));
        if (response.statusCode != 200) return;
        await file.parent.create(recursive: true);
        // Never leaves half a cover behind
        final File temporary = File('${file.path}.tmp');
        await temporary.writeAsBytes(response.bodyBytes);
        await temporary.rename(file.path);
      }
      imagesDatabase.registerOfflineImage(hash);
    } catch (e) {
      Logger.root.warning('Could not save the image $hash: $e');
    }
  }

  //Get all downloads from db
  Future<List<Download>> getDownloads() async {
    List raw = await platform.invokeMethod('getDownloads');
    return raw.map((d) => Download.fromJson(d)).toList();
  }

  Future<bool> openStoragePermissionSettingsDialog() async {
    Completer<bool> completer = Completer<bool>();

    await showDialog(
      context: mainNavigatorKey.currentContext!,
      builder: (context) {
        return AlertDialog(
          title: Text('Storage Permission Required'.i18n),
          content: Text(
              'Storage permission is required to download content.\nPlease open system settings and grant storage permission to Alchemy.'
                  .i18n),
          actions: <Widget>[
            TextButton(
              child: Text('Cancel'.i18n),
              onPressed: () {
                Navigator.of(context).pop();
                completer.complete(false);
              },
            ),
            TextButton(
              child: Text('Open system settings'.i18n),
              onPressed: () {
                Navigator.of(context).pop();
                completer.complete(true);
              },
            ),
          ],
        );
      },
    );

    return completer.future;
  }

  Future<bool> openSAFPermissionDialog() async {
    Completer<bool> completer = Completer<bool>();

    await showDialog(
      context: mainNavigatorKey.currentContext!,
      builder: (context) {
        return AlertDialog(
          title: Text('External Storage Access Required'.i18n),
          content: Text(
              'To download files to the external storage, please grant access to the SD card or USB root directory in the following screen.'
                  .i18n),
          actions: <Widget>[
            TextButton(
              child: Text('Cancel'.i18n),
              onPressed: () {
                Navigator.of(context).pop();
                completer.complete(false);
              },
            ),
            TextButton(
              child: Text('Continue'.i18n),
              onPressed: () {
                Navigator.of(context).pop();
                completer.complete(true);
              },
            ),
          ],
        );
      },
    );

    return completer.future;
  }

  /// Downloads a track, for the offline mode or as a file of the user. True once
  /// it is there.
  Future<bool> addOfflineTrack(Track track, {bool private = true}) async {
    if (!private && !await checkPermission()) return false;
    final Track? found = await waiting.findTrack(track);
    if (found == null) return false;
    track = found;
    if (track.artists?.isEmpty ?? true) track = await catalog.track(track.id!);

    final Map<String, Object?> request =
        await _requestOf(track, isPrivate: private);
    if (await _isThere(request)) {
      if (private && !offlineLibrary.hasTrack(track.id)) {
        await offlineLibrary.saveTrack(track);
      }
      return true;
    }
    final Future<bool> isDone = _waitFor(track.id!);
    await platform.invokeMethod('addDownloads', [request]);
    await start();
    return isDone;
  }

  /// Completes when the service is done with this track. One listener for all
  /// downloads: with one each, long playlists made the app crawl.
  Future<bool> _waitFor(String trackId) =>
      (_waiting[trackId] ??= Completer<bool>()).future;

  Future<bool> addOfflineEpisode(ShowEpisode episode,
      {bool private = true, Show? show}) async {
    if (!private && !await checkPermission()) return false;
    final String? video = YouTubePodcasts.videoOf(episode.url);
    // The service adds its own to the audio of a video
    final String extension = video != null
        ? ''
        : p.extension(Uri.parse(episode.url ?? '').path);
    final String path = private
        ? p.join(offlinePath!, episode.id)
        : p.join(
            settings.downloadPath ?? '',
            sanitize(show?.name ?? ''),
            '${sanitize(episode.title ?? '')}'
            '${extension.isEmpty && video == null ? '.mp3' : extension}');
    if (await _isThere({'private': private || video == null, 'path': path})) {
      return true;
    }
    if (private) _requestedEpisodes[episode.id!] = (episode, show);
    final Future<bool> isDone = _waitFor(episode.id!);
    await platform.invokeMethod('addDownloads', [
      {
        'private': private,
        'trackId': episode.id,
        'url': episode.url,
        'title': episode.title,
        'path': path,
        'image': episode.image?.thumb,
        if (video != null && !private)
          'meta': jsonEncode({
            'title': episode.title,
            'album': show?.name,
            'artist': show?.authors ?? show?.name,
            'cover': ?(show?.image ?? episode.image)?.full,
          }),
      }
    ]);
    await start();
    return isDone;
  }

  Future<void> addOfflineAlbum(Album album, {bool private = true}) async {
    if (!private && !await checkPermission()) return;
    if (Waiting.owns(album.id)) {
      final Object? found = await waiting.find(waiting.now(album).id!);
      if (found is! Album) return;
      album = found;
    }
    if (album.tracks?.isEmpty ?? true) album = await catalog.album(album.id!);
    if (private) {
      await _saveImage(album.image);
      await offlineLibrary.saveAlbum(album);
    }
    _albums[album.id] = Future.value(album);
    await _addAll(album.tracks ?? const [], isPrivate: private);
  }

  Future<void> addOfflinePlaylist(Playlist playlist,
      {bool private = true}) async {
    if (!private && !await checkPermission()) return;
    if ((playlist.tracks?.length ?? 0) < (playlist.trackCount ?? 1)) {
      playlist = await _whole(playlist);
    }
    if (playlist.tracks?.any((t) => Waiting.owns(t.id)) ?? false) {
      final List<Track> found = await waiting.findAll(playlist.tracks!);
      playlist = Playlist(
        id: playlist.id,
        title: playlist.title,
        tracks: found,
        trackCount: found.length,
        image: playlist.image ?? found.firstOrNull?.image,
        library: playlist.library,
      );
    }
    if (private) {
      await _saveImage(playlist.image);
      await offlineLibrary.savePlaylist(playlist);
    }
    await _addAll(playlist.tracks ?? const [],
        isPrivate: private, playlist: playlist.title);
  }

  /// Tracks that go with no album or playlist.
  Future<void> addOfflineTracks(List<Track> tracks) =>
      _addAll(tracks, isPrivate: true);

  /// Saves as files of the user, with their tags, tracks that may come from
  /// anywhere.
  Future<void> exportTracks(List<Track> tracks) async {
    if (await checkPermission()) await _addAll(tracks, isPrivate: false);
  }

  Future<Playlist> _whole(Playlist playlist) async =>
      UserLibrary.owns(playlist.id)
          ? userLibrary.playlist(playlist.id!) ?? playlist
          : MadeLists.owns(playlist.id)
          ? await madeLists.open(playlist.id!)
          : await catalog.wholePlaylist(playlist.id!);

  Future<void> _addAll(List<Track> tracks,
      {required bool isPrivate, String? playlist}) async {
    final List<Map<String, Object?>> requests = [];
    for (final (int i, Track track) in tracks.indexed) {
      // Already a file of the phone
      if (track.id == null ||
          PhoneLibrary.owns(track.id) ||
          Waiting.owns(track.id)) {
        continue;
      }
      final Map<String, Object?> request = await _requestOf(track,
          isPrivate: isPrivate, playlist: playlist, position: i + 1);
      if (!await _isThere(request)) requests.add(request);
      // The first ones do not wait for a long playlist to be read
      if (requests.length == 10) {
        await platform.invokeMethod('addDownloads', List.of(requests));
        requests.clear();
        await start();
      }
    }
    if (requests.isNotEmpty) {
      await platform.invokeMethod('addDownloads', requests);
    }
    await start();
  }

  Future<bool> _isThere(Map<String, Object?> request) async {
    final String path = request['path'] as String;
    if (request['private'] == true) return File(path).exists();
    return !settings.overwriteDownload && await File('$path.m4a').exists();
  }

  /// What the service needs to know of a track.
  Future<Map<String, Object?>> _requestOf(
    Track track, {
    required bool isPrivate,
    String? playlist,
    int? position,
  }) async {
    if (isPrivate) _requested[track.id!] = track;
    final Album? album = isPrivate ? null : await _albumOf(track);
    if (album != null) {
      // Lists do not tell the place of a track on its album
      track.trackNumber = album.tracks
              ?.where((t) => t.id == track.id || t.title == track.title)
              .firstOrNull
              ?.trackNumber ??
          track.trackNumber;
    }
    final String? cover = (album?.image ?? track.image)?.full;
    return {
      'private': isPrivate,
      'trackId': track.id,
      'title': track.title,
      'image': track.image?.thumb,
      'path': isPrivate
          ? p.join(offlinePath!, track.id)
          : ExportNames(
              folder: settings.downloadPath ?? '',
              pattern: settings.downloadFilename,
              hasArtistFolder: settings.artistFolder,
              hasAlbumFolder: settings.albumFolder,
              hasPlaylistFolder: settings.playlistFolder,
              separator: settings.artistSeparator,
            ).pathOf(track,
              album: album, playlist: playlist, position: position),
      if (!isPrivate)
        'meta': jsonEncode({
          'title': track.title,
          'album': album?.title ?? track.album?.title,
          'artist': [for (final Artist a in track.artists ?? []) a.name]
              .nonNulls
              .join(settings.artistSeparator),
          'mainArtist': track.artists?.firstOrNull?.name,
          'albumArtist': (album?.artists ?? track.artists)?.firstOrNull?.name,
          'track': track.trackNumber,
          'trackTotal': album?.tracks?.length,
          'disc': track.diskNumber,
          'year': album?.releaseDate,
          'duration': track.duration.inSeconds,
          'cover': cover == null
              ? null
              : CoverUrl.sized(cover, settings.albumArtResolution),
          'isInAlbumFolder': settings.albumFolder,
        }..removeWhere((_, value) => value == null)),
    };
  }

  final Map<String?, Future<Album?>> _albums = {};

  /// Known once: the tracks of an album ask for the same one.
  Future<Album?> _albumOf(Track track) async {
    final String? id = track.album?.id;
    if (id == null) return null;
    return _albums[id] ??= catalog.album(id).then<Album?>((album) => album,
        onError: (Object e) {
      Logger.root.info('Album $id not read for the tags: $e');
      return null;
    });
  }

  /// Follows the changes made to a downloaded playlist.
  Future<void> updateOfflinePlaylist(Playlist playlist) async {
    final String? id = playlist.id;
    if (id == null || !offlineLibrary.hasPlaylist(id)) return;
    if (!await isConnected()) return;
    final Playlist latest = await _whole(playlist);
    if (latest.tracks == null) return;

    final List<Playlist> saved = await offlineLibrary.playlists();
    final List<String?> before = [
      for (final Track t in saved
              .where((list) => list.id == id)
              .firstOrNull
              ?.tracks ??
          const []) t.id
    ];
    final List<String?> after = [for (final Track t in latest.tracks!) t.id];
    if (listEquals(before, after)) return;

    // Also downloads what is new
    await addOfflinePlaylist(latest);
    await offlineLibrary.removeTracks(
        before.whereType<String>().where((t) => !after.contains(t)));
  }

  //Send settings to download service
  Future updateServiceSettings() async {
    await platform.invokeMethod(
        'updateSettings', settings.getServiceSettings());
  }

  //Check storage permission
  Future<bool> checkPermission() async {
    //if (await FileUtils.checkManageStoragePermission(
    //    openStoragePermissionSettingsDialog)) {
    if (await FileUtils.checkExternalStoragePermissions(
      openStoragePermissionSettingsDialog,
    )) {
      return true;
    } else {
      Fluttertoast.showToast(
          msg: 'Storage permission denied!'.i18n,
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.BOTTOM);
      return false;
    }
  }

  //Remove download from queue/finished
  Future removeDownload(int id) async {
    await platform.invokeMethod('removeDownload', {'id': id});
  }

  //Restart failed downloads
  Future retryDownloads() async {
    //Permission
    if (!(await checkPermission())) return;
    await platform.invokeMethod('retryDownloads');
  }

  //Delete downloads by state
  Future removeDownloads(DownloadState state) async {
    await platform.invokeMethod(
        'removeDownloads', {'state': DownloadState.values.indexOf(state)});
  }
}

/// One line of the queue of the download service.
class Download {
  Download({
    this.id,
    this.isPrivate = true,
    this.trackId,
    this.title,
    this.image,
    this.isEpisode = false,
    this.state = DownloadState.NONE,
  });

  factory Download.fromJson(Map<dynamic, dynamic> data) => Download(
        id: data['id'] as int?,
        isPrivate: data['private'] as bool? ?? true,
        trackId: data['trackId'] as String?,
        title: data['title'] as String?,
        image: data['image'] as String?,
        isEpisode: data['isEpisode'] as bool? ?? false,
        state: DownloadState.values[data['state'] as int],
      );

  final int? id;

  /// For the offline mode, as opposed to a file of the user
  final bool isPrivate;
  final String? trackId;
  final String? title;
  final String? image;
  final bool isEpisode;

  // While it is downloaded
  DownloadState state;
  int received = 0;
  int size = 0;

  /// Between 0 and 1
  double get progress => size <= 0 ? 0 : received / size;

  void updateFromJson(Map<dynamic, dynamic> data) {
    received = data['received'] as int? ?? 0;
    size = data['size'] as int? ?? 0;
    state = DownloadState.values[data['state'] as int];
  }
}

/// In the same order as in Download.java
enum DownloadState { NONE, DOWNLOADING, POST, DONE, UNAVAILABLE, ERROR }
