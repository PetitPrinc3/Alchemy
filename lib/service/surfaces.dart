import 'dart:async';

import 'package:alchemy_surfaces/alchemy_surfaces.dart';
import 'package:audio_service/audio_service.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api/cache.dart';
import '../api/definitions.dart';
import '../api/music_library.dart';
import '../settings.dart';
import '../ui/android_auto.dart';
import '../ui/cached_image.dart';
import '../ui/liquid.dart';
import 'audio_service.dart';

final Surfaces surfaces = Surfaces();

/// Keeps the widgets and the wallpaper in line with the player.
class Surfaces {
  final AlchemySurfaces _native = AlchemySurfaces();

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
    await _native.listen(onOpen: _open, onCommand: _run);
    await _native.setReactive(
        settings.reactiveWave && await Permission.microphone.isGranted);
  }

  static const String _searchCommand = 'search:';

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
        isPodcast ? null : cache.checkTrackFavorite(Track(id: item.id));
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

    final (String, String?, LiquidColors) look = await _readLook(item);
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
  }

  /// The account is closed: nothing of it stays on the home screen.
  Future<void> clear() async {
    _lastSent = _look = null;
    await _native.update(null);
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
                    .getSingleFile(ImagesDatabase.sizedUrl('$art', 500)))
                .path;
        if (settings.colorGradientBackground) {
          colors = LiquidColors.of(await imagesDatabase.colorsOf('$art'));
        }
      }
    } catch (_) {
      // No cover: the colors of the app
    }
    return _look = (key, path, colors);
  }

  Future<void> startServer(String? account) => _native.startServer(account);

  Future<bool> addWidget(String name) => _native.addWidget(name);
  Future<bool> isWallpaperSet() => _native.isWallpaperSet();
  Future<bool> openWallpaper() => _native.openWallpaper();

  /// Returns whether it was applied: the permission may be refused.
  Future<bool> setReactive(bool value) async {
    if (value && !await Permission.microphone.request().isGranted) return false;
    settings.reactiveWave = value;
    await settings.save();
    await _native.setReactive(value);
    return true;
  }
}
