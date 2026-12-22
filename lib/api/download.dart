import 'dart:async';
import 'dart:io';
import 'package:http/http.dart' as http;

//import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;

import '../api/cache.dart';
import '../api/deezer.dart';
import '../api/http_client.dart';
import '../api/offline_library.dart';
import '../utils/connectivity.dart';
import '../api/definitions.dart';
import '../utils/navigator_keys.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../ui/cached_image.dart';
import '../utils/file_utils.dart';

DownloadManager downloadManager = DownloadManager();

class DownloadManager {
  //Platform channels
  static MethodChannel get platform =>
      MethodChannel('definitely.not.deezer/native');
  static EventChannel get eventChannel =>
      EventChannel('definitely.not.deezer/events');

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
      p.join(await getDatabasesPath(), 'offline2.db'),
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
      final int total = update['filesize'] as int? ?? 0;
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
        state == DownloadState.DEEZER_ERROR) {
      _waiting.remove(id)?.complete(false);
    }
  }

  /// Saves title, cover, artists and lyrics of a file that is on the device.
  Future<void> _describe(String id, {bool isEpisode = false}) async {
    try {
      if (isEpisode) {
        final (ShowEpisode, Show?)? known = _requestedEpisodes.remove(id);
        final ShowEpisode episode = known?.$1 ?? await deezerAPI.showEpisode(id);
        final Show show = known?.$2 ??
            await deezerAPI.show(episode.show?.id ?? '', page: 0, nb: 0);
        await offlineLibrary.saveEpisode(episode, show);
        await _saveImage(episode.image);
        await _saveImage(show.image);
        return;
      }
      final Track track = _requested.remove(id) ?? await deezerAPI.track(id);
      if (track.id == null) return;
      track.favorite = cache.checkTrackFavorite(track);
      // Visible at once, then completed with what takes more time
      await offlineLibrary.saveTrack(track);
      await _saveImage(track.image);
      if (settings.downloadLyrics && await _addLyrics(track)) {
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
      final LyricsFull lyrics = await deezerAPI.lyrics(track);
      if (!lyrics.isLoaded() || lyrics.errorMessage != null) return false;
      track.lyrics = lyrics;
      return true;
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
      final Artist full = await deezerAPI.artist(id);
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
        await _describe(id);
        _saving.remove(id);
      }
    }
  }

  Future<void> _saveImage(ImageDetails? image) async {
    final String hash = image?.imageHash ?? '';
    if (hash.isEmpty || image?.fullUrl == null || offlinePath == null) return;
    final File file = File(p.join(offlinePath!, 'images', '$hash.jpg'));
    try {
      if (!await file.exists()) {
        final http.Response response =
            await httpClient.get(Uri.parse(image!.fullUrl!));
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

  //Quality selector for custom quality
  Future qualitySelect() async {
    AudioQuality? quality;
    await showModalBottomSheet(
        context: mainNavigatorKey.currentContext!,
        builder: (context) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 2),
                child: Text(
                  'Quality'.i18n,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 20.0),
                ),
              ),
              ListTile(
                title: const Text('MP3 128kbps'),
                onTap: () {
                  quality = AudioQuality.MP3_128;
                  mainNavigatorKey.currentState?.pop();
                },
              ),
              ListTile(
                title: const Text('MP3 320kbps'),
                onTap: () {
                  quality = AudioQuality.MP3_320;
                  mainNavigatorKey.currentState?.pop();
                },
              ),
              ListTile(
                title: const Text('FLAC'),
                onTap: () {
                  quality = AudioQuality.FLAC;
                  mainNavigatorKey.currentState?.pop();
                },
              )
            ],
          );
        });
    return quality;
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

  Future<bool> addOfflineTrack(Track track,
      {private = true, isSingleton = false}) async {
    //Permission
    if (!private && !(await checkPermission())) return false;

    //Ask for quality
    AudioQuality? quality;
    if (!private && settings.downloadQuality == AudioQuality.ASK) {
      quality = await qualitySelect();
      if (quality == null) return false;
    }

    //Fetch track if missing meta
    if (track.artists == null || track.artists!.isEmpty) {
      track = await deezerAPI.track(track.id!);
    }

    //Get path
    String path = _generatePath(track.id!, private, isSingleton: isSingleton);
    if (await File(path).exists()) {
      if (private && !offlineLibrary.hasTrack(track.id)) {
        await offlineLibrary.saveTrack(track);
      }
      return true;
    }
    if (private) _requested[track.id!] = track;
    final Future<bool> isDone = _waitFor(track.id!);
    await platform.invokeMethod('addDownloads', [
      await Download.jsonFromTrack(track, path,
          private: private, quality: quality)
    ]);
    await start();
    return isDone;
  }

  /// Completes when the service is done with this track. One listener for all
  /// downloads: with one each, long playlists made the app crawl.
  Future<bool> _waitFor(String trackId) =>
      (_waiting[trackId] ??= Completer<bool>()).future;

  Future<bool> addOfflineEpisode(ShowEpisode episode,
      {private = true, isSingleton = false, Show? show}) async {
    //Permission
    if (!private && !(await checkPermission())) return false;

    //Get path
    String path = p.join(offlinePath!, episode.id);
    if (await File(path).exists()) return true;
    if (private) _requestedEpisodes[episode.id!] = (episode, show);
    final Future<bool> isDone = _waitFor(episode.id!);
    await platform.invokeMethod('addDownloads',
        [await Download.jsonFromEpisode(episode, path, private: private)]);
    await start();
    return isDone;
  }

  Future addOfflineAlbum(Album album, {private = true}) async {
    //Permission
    if (!private && !(await checkPermission())) return;

    //Ask for quality
    AudioQuality? quality;
    if (!private && settings.downloadQuality == AudioQuality.ASK) {
      quality = await qualitySelect();
      if (quality == null) return false;
    }

    //Get from API if no tracks
    if (album.tracks == null || album.tracks!.isEmpty) {
      album = await deezerAPI.album(album.id ?? '');
    }

    //Add to DB
    if (private) {
      await _saveImage(album.image);
      await offlineLibrary.saveAlbum(album);
    }

    //Generate downloads
    List<Map> out = [];
    for (Track t in (album.tracks ?? [])) {
      String tPath = _generatePath(t.id!, private);
      if (!(await File(tPath).exists())) {
        out.add(await Download.jsonFromTrack(t, tPath,
            private: private, quality: quality));
        if (private) _requested[t.id!] = t;
      }
    }
    await platform.invokeMethod('addDownloads', out);
    await start();
  }

  Future addOfflinePlaylist(Playlist playlist,
      {private = true, AudioQuality? quality}) async {
    //Permission
    if (!private && !(await checkPermission())) return;

    //Ask for quality
    if (!private &&
        settings.downloadQuality == AudioQuality.ASK &&
        quality == null) {
      quality = await qualitySelect();
      if (quality == null) return false;
    }

    //Get tracks if missing
    if ((playlist.tracks == null) ||
        (playlist.tracks?.length ?? 0) < (playlist.trackCount ?? 0)) {
      playlist = await deezerAPI.fullPlaylist(playlist.id ?? '');
    }

    //Add to db
    if (private) {
      await _saveImage(playlist.image);
      await offlineLibrary.savePlaylist(playlist);
    }

    //Generate downloads
    List<Map> out = [];
    for (int i = 0; i < (playlist.tracks?.length ?? 0); i++) {
      Track t = playlist.tracks![i];
      String tPath = _generatePath(
        t.id!,
        private,
        playlistName: playlist.title,
        playlistTrackNumber: i,
      );
      if (!(await File(tPath).exists())) {
        out.add(await Download.jsonFromTrack(t, tPath,
            private: private, quality: quality));
        if (private) _requested[t.id!] = t;
      }
    }
    await platform.invokeMethod('addDownloads', out);
    await start();
  }

  /// Follows the changes made to a downloaded playlist.
  Future updateOfflinePlaylist(Playlist playlist) async {
    final String? id = playlist.id;
    if (id == null || !offlineLibrary.hasPlaylist(id)) return;
    if (!await isConnected()) return;
    final Playlist latest = await deezerAPI.fullPlaylist(id);
    if (latest.id == null || latest.tracks == null) return;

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

  //Sanitize filename
  String sanitize(String input) {
    RegExp sanitize = RegExp(r'[\/\\\?\%\*\:\|\"\<\>]');
    return input.replaceAll(sanitize, '');
  }

  //Generate track download path
  String _generatePath(String id, bool private,
      {String? playlistName,
      int? playlistTrackNumber,
      int? diskNumber,
      bool isSingleton = false}) {
    String path;
    if (private) {
      path = p.join(offlinePath!, id);
    } else {
      //Download path
      path = settings.downloadPath ?? '';

      if ((settings.playlistFolder) && playlistName != null) {
        path = p.join(path, sanitize(playlistName));
      }

      if (settings.artistFolder) path = p.join(path, '%albumArtist%');

      //Album folder / with disk number
      if (settings.albumFolder) {
        if (settings.albumDiscFolder) {
          path = p.join(
              path, '%album%' + ' - Disk ' + (diskNumber ?? 1).toString());
        } else {
          path = p.join(path, '%album%');
        }
      }
      //Final path
      path = p.join(path,
          isSingleton ? settings.singletonFilename : settings.downloadFilename);
      //Playlist track number variable (not accessible in service)
      if (playlistTrackNumber != null) {
        path = path.replaceAll(
            '%playlistTrackNumber%', playlistTrackNumber.toString());
        path = path.replaceAll('%0playlistTrackNumber%',
            playlistTrackNumber.toString().padLeft(2, '0'));
      } else {
        path = path.replaceAll('%playlistTrackNumber%', '');
        path = path.replaceAll('%0playlistTrackNumber%', '');
      }
    }
    return path;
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

class Download {
  int? id;
  String? path;
  bool? private;
  String? trackId;
  String? streamTrackId;
  String? trackToken;
  String? md5origin;
  String? mediaVersion;
  String? title;
  String? image;
  int? quality;
  bool? isEpisode;
  String? url;
  //Dynamic
  DownloadState? state;
  int? received;
  int? filesize;

  Download({
    this.id,
    this.path,
    this.private,
    this.trackId,
    this.streamTrackId,
    this.trackToken,
    this.md5origin,
    this.mediaVersion,
    this.title,
    this.image,
    this.state,
    this.received,
    this.filesize,
    this.quality,
    this.isEpisode,
    this.url,
  });

  //Get progress between 0 - 1
  double get progress {
    return ((received?.toDouble() ?? 0.0) / (filesize?.toDouble() ?? 1.0))
        .toDouble();
  }

  factory Download.fromJson(Map<dynamic, dynamic> data) {
    return Download(
      path: data['path'],
      image: data['image'],
      private: data['private'],
      trackId: data['trackId'],
      id: data['id'],
      state: DownloadState.values[data['state']],
      title: data['title'],
      quality: data['quality'],
      isEpisode: data['isEpisode'] == 1,
    );
  }

  //Change values from "update json"
  void updateFromJson(Map<dynamic, dynamic> data) {
    quality = data['quality'];
    received = data['received'] ?? 0;
    state = DownloadState.values[data['state']];
    //Prevent null division later
    filesize = ((data['filesize'] ?? 0) <= 0) ? 1 : (data['filesize'] ?? 1);
  }

  //Track to download JSON for service
  static Future<Map> jsonFromTrack(Track t, String path,
      {private = true, AudioQuality? quality}) async {
    //Get download info
    if (t.playbackDetails?.isEmpty ?? true) {
      t = await deezerAPI.track(t.id ?? '');
    }

    // Select playbackDetails for audio stream
    List<dynamic>? playbackDetails =
        t.playbackDetailsFallback?.isNotEmpty == true
            ? t.playbackDetailsFallback
            : t.playbackDetails;

    return {
      'private': private,
      'trackId': t.id,
      'streamTrackId': t.fallback?.id ?? t.id,
      'md5origin': playbackDetails?[0],
      'mediaVersion': playbackDetails?[1],
      'trackToken': playbackDetails?[2],
      'quality': private
          ? settings.getQualityInt(settings.offlineQuality)
          : settings.getQualityInt((quality ?? settings.downloadQuality)),
      'title': t.title,
      'path': path,
      'image': t.image?.thumb,
      'isEpisode': false,
    };
  }

  static Future<Map> jsonFromEpisode(ShowEpisode e, String path,
      {private = true}) async {
    return {
      'private': private,
      'trackId': e.id,
      'url': e.url,
      'title': e.title,
      'path': path,
      'image': e.image?.thumb,
      'quality': 1,
      'isEpisode': true,
    };
  }
}

//Has to be same order as in java
enum DownloadState { NONE, DOWNLOADING, POST, DONE, DEEZER_ERROR, ERROR }
