import 'dart:async';

import 'package:alchemy_surfaces/alchemy_surfaces.dart';
import 'package:audio_service/audio_service.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/definitions.dart';
import '../api/library_finder.dart';
import '../api/music_library.dart';
import '../api/user_library.dart';
import '../api/version_finder.dart';
import '../settings.dart';
import '../startup.dart';
import '../ui/android_auto.dart';
import '../ui/cached_image.dart';
import '../ui/liquid.dart';
import '../utils/connectivity.dart';
import '../utils/cover_url.dart';
import 'audio_service.dart';
import 'lyrics_notice.dart';

final Surfaces surfaces = Surfaces();

/// Keeps the widgets and the wallpaper in line with the player.
class Surfaces {
  final AlchemySurfaces _native = AlchemySurfaces();
  late final LyricsNotice _lyrics =
      LyricsNotice(_native, lyricsOf: musicLibrary.lyrics);

  void Function(String screen)? _onOpen;
  String? _waiting;

  /// Called with the screen that a widget asks for: `search`, `downloads`...
  set onOpen(void Function(String screen)? value) {
    _onOpen = value;
    final String? screen = _waiting;
    if (value == null || screen == null) return;
    _waiting = null;
    value(screen);
  }

  void _open(String screen) {
    final void Function(String)? open = _onOpen;
    open == null ? _waiting = screen : open(screen);
  }

  late AudioPlayerHandler _player;
  Object? _lastSent;
  (String, String?, LiquidColors)? _look;
  Timer? _pending;

  Future<void> start(AudioPlayerHandler player) async {
    _player = player;
    player.mediaItem.listen((_) => _schedule());
    player.playbackState.listen((_) => _schedule());
    player.audioSessionIdStream.listen((_) => _schedule());
    musicLibrary.addListener(_schedule);
    await _native.listen(onOpen: _open, onCommand: _run,
        onFind: _find,
        onFindOther: _findOther);
    await _native.setReactive(
        settings.reactiveWave && await Permission.microphone.isGranted);
    _lyrics
      ..follow(player.mediaItem, player.playbackState)
      ..isOn = settings.lyricsNotice;
  }

  Future<String?> _find(String id) async {
    await waiting.find(id);
    // Null rather than the id it had: it is not there
    final String? found = waiting.idNow(id);
    return found == id ? null : found;
  }

  /// Of what is in the queue. The video of a podcast has no other version.
  Future<String?> _findOther(
      String id, String? reason, String? refused) async {
    final MediaItem? item = _player.queue.value
        .where((item) =>
            item.extras?['showUrl'] == null && waiting.idNow(item.id) == id)
        .firstOrNull;
    if (item == null) return null;
    return otherVersions.find(
      waiting.now(Track.fromMediaItem(item)),
      reason: reason,
      refused: refused,
    );
  }

  static const String _searchCommand = 'search:';
  static const String _episodeCommand = 'episode:';

  /// Button of a notification: the episode is too recent for the app to know it.
  Future<void> _playEpisode(String showId, String id) async {
    await localLibraryReady;
    await network.ready;
    final Show? known =
        userLibrary.shows.where((show) => show.id == showId).firstOrNull;
    await for (final Show show in musicLibrary.show(showId, known: known)) {
      final List<ShowEpisode> episodes = show.episodes ?? const [];
      final int index = episodes.indexWhere((e) => e.id == id);
      if (index == -1) continue;
      return _player.playShowEpisode(show, episodes, index: index);
    }
    Logger.root.warning('Episode $id not in the feed of $showId');
  }

  /// Button of a widget. The app may have been started just for it.
  Future<void> _run(String command) async {
    switch (command) {
      case 'toggle':
        _player.playbackState.value.playing
            ? await _player.pause()
            : await _player.play();
      case 'previous':
        await _player.skipToPrevious();
      case 'next':
        await _player.skipToNext();
      case 'love':
        await _player.customAction(AudioPlayerHandler.favoriteAction);
      case 'loved':
        await _player.playFromMediaId('${AndroidAuto.prefix}tracks');
      case 'flow':
        await _player.playFromMediaId('${AndroidAuto.prefix}flow');
      default:
        if (command.startsWith(_searchCommand)) {
          await _player
              .playFromSearch(command.substring(_searchCommand.length));
        } else if (command.startsWith(_episodeCommand)) {
          final [_, String showId, String id] = command.split(':');
          // A feed can be slow, and Android does not wait for a button
          inBackground('episode', () => _playEpisode(showId, id));
        }
    }
  }

  /// Changes come in bursts, several for one new track.
  void _schedule() => _pending ??= Timer(const Duration(milliseconds: 120), () {
        _pending = null;
        _send().catchError((Object e) {
          Logger.root.warning('Widgets not updated: $e');
        });
      });

  Future<void> _send() async {
    final MediaItem? item = _player.mediaItem.value;
    final PlaybackState state = _player.playbackState.value;
    // Once stopped, the last track stays there, ready to go on
    if (item == null || item.id == '0') return;

    final bool isPodcast = item.extras?['showUrl'] != null;
    final bool? isLoved =
        isPodcast ? null : musicLibrary.isLoved(LibraryKind.tracks, item.id);
    // The position moves on its own from there, unless it jumped
    final Duration position = state.position;
    final int origin =
        DateTime.now().difference(DateTime(2020)).inSeconds - position.inSeconds;
    final Object signature = (
      item.id,
      item.artUri,
      state.playing,
      isLoved,
      state.playing ? origin ~/ 3 : position.inSeconds,
      _player.audioSessionId,
      settings.primaryColor,
    );
    if (signature == _lastSent) return;
    _lastSent = signature;

    // The title does not wait for a cover that is late
    final Future<(String, String?, LiquidColors)> reading = _readLook(item);
    bool isLate = false;
    final (String, String?, LiquidColors) look =
        await reading.timeout(const Duration(seconds: 1), onTimeout: () {
      isLate = true;
      return ('', null, LiquidColors.plain);
    });
    if (_player.mediaItem.value?.id != item.id) return; // Skipped meanwhile
    await _native.update(PlayerSnapshot(
      id: item.id,
      title: item.title,
      artist: item.displaySubtitle ?? item.artist ?? '',
      coverPath: look.$2,
      isPlaying: state.playing,
      position: position,
      duration: item.duration ?? Duration.zero,
      isLoved: isLoved,
      glass: look.$3.glass,
      liquid: look.$3.liquid,
      audioSession: _player.audioSessionId,
    ));
    if (!isLate || (await reading).$2 == null) return;
    if (_player.mediaItem.value?.id != item.id) return;
    _lastSent = null;
    _schedule();
  }

  Future<(String, String?, LiquidColors)> _readLook(MediaItem item) async {
    final (String, String?, LiquidColors)? known = _look;
    final String key = '${item.id} ${item.artUri}';
    if (known?.$1 == key) return known!;
    String? path;
    LiquidColors colors = LiquidColors.plain;
    try {
      final Uri? art = item.artUri;
      if (art != null) {
        path = art.isScheme('file')
            ? art.toFilePath()
            : (await AudioService.cacheManager
                    .getSingleFile(CoverUrl.sized('$art', 500)))
                .path;
        if (settings.colorGradientBackground) {
          colors = LiquidColors.of(await imagesDatabase.colorsOf('$art'));
        }
      }
    } catch (_) {
      // No cover: the colors of the app
    }
    final (String, String?, LiquidColors) look = (key, path, colors);
    // Asked for again the next time if it did not come
    if (path != null || item.artUri == null) _look = look;
    return look;
  }

  /// Not when the user pauses: the player only waits for its turn.
  void setInterrupted(bool value) => _native
      .setInterrupted(value)
      .catchError((Object e) => Logger.root.warning('Not kept: $e'));

  bool _isLossKnown = false;

  /// Every now and then while it plays, and when the app comes back on the screen.
  Future<void> checkPlayback() async {
    final LostPlace? loss = await _native.checkPlayback();
    if (loss == null) return;
    if (!_isLossKnown) {
      Logger.root.severe('The player is out of the foreground since '
          '${loss.since}, Android can silence it: '
          '${loss.refusal ?? 'back at once'} (${await _native.batteryRules()})');
    } else if (loss.isBack) {
      Logger.root.info('The player is back in the foreground');
    }
    _isLossKnown = !loss.isBack;
  }

  /// See [AudioPlayerHandler.getReady].
  Future<void> prepare(String id, {required bool isAddressOnly}) async {
    // Nobody could read it before the server is there
    await streamAddress();
    await _native.prepare(id, isAddressOnly: isAddressOnly);
  }

  String? _streams;

  /// Where the player finds every track, once the local server is started.
  Future<String> streamAddress() async {
    final String? known = _streams;
    if (known != null) return known;
    final String address = await _native.startServer();
    await sendQualities();
    return _streams = address;
  }

  /// The server chooses the quality of each track, when it is read: the network
  /// may have changed since the queue was made.
  Future<void> sendQualities() => _native.setQualities(
        isLowOnWifi: settings.wifiQuality == AudioQuality.LOW,
        isLowOnMobile: settings.qualityOnMobile == AudioQuality.LOW,
      );

  Future<bool> addWidget(String name) => _native.addWidget(name);
  Future<bool> isWallpaperSet() => _native.isWallpaperSet();
  Future<bool> openWallpaper() => _native.openWallpaper();

  /// Returns whether it was applied: the permission may be refused.
  Future<bool> setLyricsNotice(bool value) async {
    if (value && !await Permission.notification.request().isGranted) {
      return false;
    }
    settings.lyricsNotice = value;
    _lyrics.isOn = value;
    await settings.save();
    return true;
  }

  /// Returns whether it was applied: the permission may be refused.
  Future<bool> setReactive(bool value) async {
    if (value && !await Permission.microphone.request().isGranted) return false;
    settings.reactiveWave = value;
    await settings.save();
    await _native.setReactive(value);
    return true;
  }
}
