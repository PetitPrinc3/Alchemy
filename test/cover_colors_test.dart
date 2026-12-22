import 'dart:math';
import 'dart:typed_data';

import 'package:alchemy/utils/cover_colors.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _cover(List<(int share, int color)> parts) => Uint8List.fromList([
      for (final (int share, int color) in parts)
        for (int i = 0; i < share * 23; i++) ...[
          color >> 16 & 0xFF,
          color >> 8 & 0xFF,
          color & 0xFF,
          0xFF,
        ],
    ]);

double _hue(int color) {
  final double r = (color >> 16 & 0xFF) / 255,
      g = (color >> 8 & 0xFF) / 255,
      b = (color & 0xFF) / 255;
  final double hue = atan2(sqrt(3) * (g - b), 2 * r - g - b) * 180 / pi;
  return hue < 0 ? hue + 360 : hue;
}

double _luminance(int color) {
  double part(int shift) {
    final double v = (color >> shift & 0xFF) / 255;
    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) as double;
  }

  return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0);
}

double _contrast(int a, int b) {
  final double x = _luminance(a), y = _luminance(b);
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  final List<Uint8List> covers = [
    // Sunset: peach, orange, raspberry, plum
    _cover([(30, 0xFFB08A), (20, 0xF27C5A), (25, 0xB23A5B), (25, 0x4A1D4B)]),
    _cover([(60, 0x45B8AC), (25, 0xFAF3D0), (15, 0x0F4C75)]),
    _cover([(100, 0xFF6A00)]),
    _cover([(90, 0xF5E625), (10, 0x000000)]),
    _cover([(50, 0x101010), (50, 0xEEEEEE)]),
    _cover([(70, 0xF0F0F0), (30, 0xC81E3C)]),
  ];

  test('text stays readable on every color taken from a cover', () {
    const int white = 0xFFFFFFFF;
    for (final Uint8List pixels in covers) {
      final CoverColors c = CoverColors.from(pixels);
      for (final int dark in [
        c.glass,
        c.deepGlass,
        c.deepLiquid,
        c.button,
        c.panel,
      ]) {
        expect(_contrast(white, dark), greaterThan(4.5));
        expect(_contrast(c.soft, dark), greaterThan(4.5));
      }
      expect(_contrast(white, c.liquid), greaterThan(3.4));
      expect(_contrast(c.onLight, c.light), greaterThan(4.5));
      expect(_contrast(c.accent, 0xFF0C1030), greaterThan(4.5));
    }
  });

  test('an orange cover does not end up brown', () {
    final CoverColors c = CoverColors.from(covers[2]);
    // Brown is a dark orange: the dark colors go towards red instead
    expect(_hue(c.deepLiquid) < 22 || _hue(c.deepLiquid) > 330, isTrue);
  });

  test('a grey cover, or none, gives the colors of the app', () {
    expect(CoverColors.from(covers[4]).liquid, CoverColors.plain.liquid);
    expect(CoverColors.from(Uint8List(0)).panel, CoverColors.plain.panel);
  });

  test('a brown beside a green does not become the flask', () {
    // A tree in a meadow: brown would turn to a dark red, on green
    for (final int trunk in [0x5A3418, 0x4A4418]) {
      final CoverColors c = CoverColors.from(
          _cover([(60, 0x5F9A3C), (25, trunk), (15, 0xD8E8A0)]));
      expect(_hue(c.glass), inInclusiveRange(80, 200));
    }
  });

  test('the main color is the vivid one, not the background', () {
    final double hue = _hue(CoverColors.from(covers[5]).liquid);
    expect(hue > 330 || hue < 20, isTrue);
  });
}
