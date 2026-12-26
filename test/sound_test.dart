import 'dart:convert';

import 'package:alchemy/service/sound.dart';
import 'package:flutter_test/flutter_test.dart';

const List<double> _phone = [60, 230, 910, 3600, 14000];

void main() {
  test('loud tracks are turned down, quiet ones stay as they are', () {
    expect(volumeFor(-14), 1);
    expect(volumeFor(-20), 1);
    // 6 dB less is half
    expect(volumeFor(-8).toStringAsFixed(2), '0.50');
    expect(volumeFor(-11) > volumeFor(-9), true);
  });

  test('a track that nobody measured is taken for a usual one', () {
    expect(volumeFor(null), volumeFor(usualLoudness));
    expect(volumeFor(null, unknown: targetLoudness), 1);
    // A mistake must not make it silent
    expect(volumeFor(40) > 0.15, true);
  });

  test('a fade is as loud all along', () {
    expect(fadeAt(0), (1.0, 0.0));
    for (final double progress in [0.0, 0.1, 0.5, 0.8, 1.0]) {
      final (double leaving, double coming) = fadeAt(progress);
      expect((leaving * leaving + coming * coming).toStringAsFixed(6),
          '1.000000');
    }
    expect(fadeAt(2).$2, 1.0);
  });

  test('no fade longer than the tracks allow', () {
    const Duration song = Duration(minutes: 3);
    expect(fadeBetween(song, song, seconds: 6), const Duration(seconds: 6));
    expect(fadeBetween(song, null, seconds: 6), const Duration(seconds: 6));
    expect(fadeBetween(song, const Duration(seconds: 24), seconds: 12),
        const Duration(seconds: 8));
    expect(fadeBetween(song, const Duration(seconds: 12), seconds: 2), null);
    expect(fadeBetween(song, song, seconds: 0), null);
    expect(fadeBetween(null, song, seconds: 6), null);
  });

  test('the curves fit the bands of any phone', () {
    const EqualizerChoice rock = EqualizerChoice(curve: SoundCurve.rock);
    expect(rock.gainsAt(_phone), SoundCurve.rock.gains);
    final List<double> ten = rock.gainsAt(
        [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]);
    expect(ten.length, 10);
    expect(ten.first, 4);
    expect(ten.last, 4);
    // Between two points, between their gains
    expect(ten[2] < 4 && ten[2] > 1, true);
  });

  test('a curve drawn by hand is kept, on another phone too', () {
    final EqualizerChoice drawn = const EqualizerChoice().copyWith(
      isOn: true,
      curve: () => null,
      own: Map.fromIterables(_phone, [5, 0, -2, 0, 3]),
    );
    final EqualizerChoice read = EqualizerChoice.fromJson(
        jsonDecode(jsonEncode(drawn.toJson())) as Map<String, dynamic>);
    expect(read.isOn, true);
    expect(read.curve, null);
    expect(read.gainsAt(_phone), [5.0, 0.0, -2.0, 0.0, 3.0]);
    // Another curve does not erase it
    final EqualizerChoice other =
        read.copyWith(curve: () => SoundCurve.bass);
    expect(other.copyWith(curve: () => null).gainsAt(_phone),
        read.gainsAt(_phone));
  });

  test('an unknown curve is a flat one', () {
    final EqualizerChoice read =
        EqualizerChoice.fromJson({'isOn': true, 'curve': 'disco'});
    expect(read.gainsAt(_phone), [0.0, 0.0, 0.0, 0.0, 0.0]);
    expect(const EqualizerChoice().copyWith(curve: () => null).gainsAt(_phone),
        [0.0, 0.0, 0.0, 0.0, 0.0]);
  });

  test('speeds go by tenths', () {
    double speed = 1;
    for (int i = 0; i < 3; i++) {
      speed = speedOf(speed + 0.1);
    }
    expect(speed, 1.3);
    expect(speedOf(9), fastestSpeed);
    expect(speedOf(0), slowestSpeed);
  });
}
