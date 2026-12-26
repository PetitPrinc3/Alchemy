import 'dart:async';

import 'package:alchemy_surfaces/sound.dart';
import 'package:logging/logging.dart';

import '../settings.dart';
import 'sound.dart';

final Equalizer equalizer = Equalizer();

/// The equalizer of the phone, on what the app plays.
class Equalizer {
  final SoundBridge _native = SoundBridge();

  List<int> _sessions = const [];
  Future<EqualizerBands?>? _bands;
  Timer? _pending;

  /// Null when this phone has none, or keeps it for itself.
  Future<EqualizerBands?> get bands => _bands ??= _readBands();

  Future<EqualizerBands?> _readBands() async {
    try {
      final EqualizerBands? bands =
          await _native.bands(session: _sessions.firstOrNull);
      if (bands == null) _bands = null;
      return bands;
    } catch (e) {
      Logger.root.warning('Equalizer not read: $e');
      _bands = null;
      return null;
    }
  }

  /// Called with the audio sessions of the players, each time they change.
  void follow(List<int> sessions) {
    _sessions = sessions;
    if (settings.equalizer.isOn) unawaited(_apply());
  }

  /// Changes the choice, and what is heard at once.
  void choose(EqualizerChoice choice) {
    settings.equalizer = choice;
    // A finger on a curve moves faster than what the phone can follow
    _pending ??= Timer(const Duration(milliseconds: 40), () {
      _pending = null;
      unawaited(_apply());
    });
  }

  Future<void> _apply() async {
    final EqualizerChoice choice = settings.equalizer;
    try {
      List<double>? gains;
      if (choice.isOn) {
        final EqualizerBands? bands = await this.bands;
        if (bands == null) return;
        gains = choice.gainsAt(bands.centers);
      }
      if (!await _native.equalize(sessions: _sessions, gains: gains)) {
        Logger.root.warning('The equalizer was refused');
      }
    } catch (e) {
      Logger.root.warning('Equalizer not applied: $e');
    }
  }
}
