import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the equalizer of the phone can do.
@immutable
class EqualizerBands {
  const EqualizerBands({
    required this.lowest,
    required this.highest,
    required this.centers,
  });

  /// Gains that a band accepts, in decibels
  final double lowest;
  final double highest;

  /// Middle of each band, in hertz. Most phones have five.
  final List<double> centers;
}

/// Bridge to what Android can do with the sound of the app.
class SoundBridge {
  static const MethodChannel _channel = MethodChannel('alchemy/sound');

  /// Null when the phone has no equalizer that an app can use.
  Future<EqualizerBands?> bands({int? session}) async {
    final Map<String, Object?>? bands =
        await _channel.invokeMapMethod<String, Object?>('bands', session);
    if (bands == null) return null;
    return EqualizerBands(
      lowest: bands['min']! as double,
      highest: bands['max']! as double,
      centers: (bands['centers']! as List).cast<double>(),
    );
  }

  /// Applies [gains], in decibels, to everything that plays now. Null turns the
  /// equalizer off. False if the phone refused.
  Future<bool> equalize({
    required List<int> sessions,
    required List<double>? gains,
  }) async =>
      await _channel.invokeMethod<bool>(
          'equalize', {'sessions': sessions, 'gains': gains}) ??
      false;

  /// How loud a track is, in LUFS, or null if nobody knows. [id] is the name of
  /// its download if there is one, [video] where its audio comes from.
  ///
  /// Answers once the audio is found, just before it plays.
  Future<double?> loudness({required String id, required String video}) =>
      _channel.invokeMethod<double>('loudness', {'id': id, 'video': video});

  /// The same for a music file of the phone, when its tags say so.
  Future<double?> fileLoudness(int id) =>
      _channel.invokeMethod<double>('fileLoudness', id);
}
