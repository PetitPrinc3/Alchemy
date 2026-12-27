import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the widgets and the wallpaper show.
@immutable
class PlayerSnapshot {
  const PlayerSnapshot({
    required this.id,
    required this.title,
    required this.artist,
    required this.coverPath,
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.isLoved,
    required this.glass,
    required this.liquid,
    this.audioSession,
  });

  final String id;
  final String title;
  final String artist;

  /// File on the device
  final String? coverPath;
  final bool isPlaying;
  final Duration position;
  final Duration duration;

  /// Null when it cannot be loved: podcasts...
  final bool? isLoved;

  /// Colors of the flask and of what it holds, taken from the cover
  final Color glass;
  final Color liquid;

  /// To make the wallpaper react to the music
  final int? audioSession;

  Map<String, Object?> _toMap() => {
        'id': id,
        'title': title,
        'artist': artist,
        'cover': coverPath,
        'playing': isPlaying,
        'position': position.inMilliseconds,
        'duration': duration.inMilliseconds,
        'loved': isLoved,
        'glass': glass.toARGB32(),
        'liquid': liquid.toARGB32(),
        'session': audioSession,
      };
}

/// Bridge to the Android side. Registered as a plugin so that it also works when
/// the app has no screen: started by Android Auto, or by a widget.
class AlchemySurfaces {
  static const MethodChannel _channel = MethodChannel('alchemy/surfaces');

  /// [onOpen] is called when a shortcut of a widget asks for a screen,
  /// [onCommand] when a button of a widget is tapped: `toggle`, `previous`,
  /// `next`, `love`, `loved` or `flow`. What is asked to the assistant comes as
  /// `search:` followed by the words.
  ///
  /// [onFind] when the player reaches a track of another service: gives its id on
  /// YouTube Music, or null if it is not there.
  ///
  /// [onFindOther] when YouTube refuses a track: gives another video of it, or
  /// null. `reason` is the one of [refusal], and `refused` the last video it
  /// gave, if it is refused as well.
  ///
  /// Call it once the player can answer: what was tapped before comes then.
  Future<void> listen({
    required void Function(String screen) onOpen,
    required Future<void> Function(String command) onCommand,
    required Future<String?> Function(String id) onFind,
    required Future<String?> Function(
            String id, String? reason, String? refused)
        onFindOther,
  }) async {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'open':
          onOpen(call.arguments as String);
        case 'command':
          await onCommand(call.arguments as String);
        case 'find':
          return await onFind(call.arguments as String);
        case 'findOther':
          final Map<Object?, Object?> about =
              call.arguments as Map<Object?, Object?>;
          return await onFindOther(about['id']! as String,
              about['reason'] as String?, about['refused'] as String?);
      }
    });
    final String? first = await _channel.invokeMethod<String>('ready');
    if (first != null) onOpen(first);
  }

  /// Null to forget the last track.
  Future<void> update(PlayerSnapshot? snapshot) =>
      _channel.invokeMethod('update', snapshot?._toMap());

  /// Local server that the player reads from. Gives its address, the same one
  /// until the app is closed.
  Future<String> startServer() async =>
      (await _channel.invokeMethod<String>('startServer'))!;

  /// Why YouTube does not give the sound of a video, in a word, or null if it
  /// does: `gone`, `country`, `age`, `paid`, `blocked`, `network` or `changed`.
  Future<String?> refusal(String video) =>
      _channel.invokeMethod<String>('refusal', video);

  /// Asks again where to read a track that is refused, the next time.
  Future<void> forgetOther(String id) =>
      _channel.invokeMethod('forgetOther', id);

  /// Asks the launcher to add a widget: `player` or `shortcuts`. False if the
  /// launcher cannot, in which case the user adds it by hand.
  Future<bool> addWidget(String name) async =>
      await _channel.invokeMethod<bool>('addWidget', name) ?? false;

  /// Opens the system preview, where the wallpaper can be applied.
  Future<bool> openWallpaper() async =>
      await _channel.invokeMethod<bool>('openWallpaper') ?? false;

  Future<bool> isWallpaperSet() async =>
      await _channel.invokeMethod<bool>('isWallpaperSet') ?? false;

  /// Whether the wave follows the sound. Needs the microphone permission, which
  /// Android asks for even to analyze the sound of the app itself.
  Future<void> setReactive(bool value) =>
      _channel.invokeMethod('setReactive', value);
}
