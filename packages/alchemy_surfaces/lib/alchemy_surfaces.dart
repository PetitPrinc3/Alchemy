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

/// The timed words of a song.
@immutable
class LyricsSnapshot {
  const LyricsSnapshot({
    required this.title,
    required this.duration,
    required this.lines,
  });

  final String title;
  final Duration duration;

  /// From the first to the last. Null while they are looked for.
  final List<({Duration start, String text})>? lines;

  Map<String, Object?> _toMap() => {
        'title': title,
        'duration': duration.inMilliseconds,
        if (lines case final List<({Duration start, String text})> lines) ...{
          'texts': [for (final line in lines) line.text],
          'starts': Int32List.fromList(
              [for (final line in lines) line.start.inMilliseconds]),
        },
      };
}

/// A player that played out of the foreground: since when, whether it is back
/// there, and what Android answered when it tried.
typedef LostPlace = ({DateTime since, bool isBack, String? refusal});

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

  /// The words of the song, for the notifications and the lock screen. Shown
  /// from the next [setLyricsPlace] on. Null to remove them.
  Future<void> setLyrics(LyricsSnapshot? lyrics) =>
      _channel.invokeMethod('setLyrics', lyrics?._toMap());

  /// Where the song is. Only when it starts, stops or jumps: the lines follow it
  /// on their own. [isMoving] is false while it is read from a slow network.
  Future<void> setLyricsPlace({
    required Duration position,
    required double speed,
    required bool isPlaying,
    required bool isMoving,
  }) =>
      _channel.invokeMethod('setLyricsPlace', {
        'position': position.inMilliseconds,
        'speed': speed,
        'isPlaying': isPlaying,
        'isMoving': isMoving,
      });

  /// Something else took the sound for a moment, a call for instance, or gave it
  /// back. The player keeps its place meanwhile, to be able to go on.
  Future<void> setInterrupted(bool value) =>
      _channel.invokeMethod('interrupted', value);

  /// To call every now and then, and when the app comes on the screen: gives its
  /// place back to a player that lost it. Null if all is fine.
  Future<LostPlace?> checkPlayback() async {
    final Map<String, Object?>? loss =
        await _channel.invokeMapMethod('checkPlayback');
    if (loss == null) return null;
    return (
      since: DateTime.fromMillisecondsSinceEpoch(loss['since']! as int),
      isBack: loss['isBack']! as bool,
      refusal: loss['refusal'] as String?,
    );
  }

  /// What the phone lets the app do in the background, for the log.
  Future<String?> batteryRules() => _channel.invokeMethod('batteryRules');

  /// Local server that the player reads from. Gives its address, the same one
  /// until the app is closed.
  Future<String> startServer() async =>
      (await _channel.invokeMethod<String>('startServer'))!;

  /// Why YouTube does not give the sound of a video, in a word, or null if it
  /// does: `gone`, `country`, `age`, `paid`, `blocked`, `network` or `changed`.
  Future<String?> refusal(String video) =>
      _channel.invokeMethod<String>('refusal', video);

  /// Finds the audio of a track and reads its beginning, for it to start at once
  /// if it is played. [isAddressOnly] not to read it: ten times less data.
  Future<void> prepare(String id, {bool isAddressOnly = false}) => _channel
      .invokeMethod('prepare', {'id': id, 'isAddressOnly': isAddressOnly});

  /// Which quality the server reads tracks in, once it is started. Each track
  /// takes the one of the network that is there when it is first read.
  Future<void> setQualities({
    required bool isLowOnWifi,
    required bool isLowOnMobile,
  }) =>
      _channel.invokeMethod('setQualities',
          {'isLowOnWifi': isLowOnWifi, 'isLowOnMobile': isLowOnMobile});

  /// Whether the network of the moment is paid by the megabyte: mobile data, or
  /// a phone that shares its own.
  Future<bool> isMetered() async =>
      await _channel.invokeMethod<bool>('isMetered') ?? false;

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
