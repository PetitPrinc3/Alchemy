import 'dart:math';
import 'dart:typed_data';

/// Colors that the app takes from a cover, as 0xAARRGGBB.
///
/// A cover rarely has one color. Darkening its main one is how an orange cover
/// ended up brown: the player uses two of them instead, one for the flask and
/// one for what it holds, both at a lightness where their hue is at its best.
///
/// No dependency on Flutter: this is tested on its own.
class CoverColors {
  const CoverColors({
    required this.glass,
    required this.liquid,
    required this.deepGlass,
    required this.deepLiquid,
    required this.button,
    required this.soft,
    required this.panel,
    required this.light,
    required this.onLight,
    required this.accent,
  });

  /// The mini bar
  final int glass;
  final int liquid;

  /// The player in full screen: darker, it covers everything
  final int deepGlass;
  final int deepLiquid;

  /// Buttons on [deepLiquid]
  final int button;

  /// Secondary text on any of the dark colors
  final int soft;

  /// Header of an album, a playlist, an artist
  final int panel;

  /// Main button on [panel], and what is written on it
  final int light;
  final int onLight;

  /// Bright enough to be read on the night
  final int accent;

  /// Colors of a cover without any: the ones of the app
  static final CoverColors plain = CoverColors._of(
    const _Lch(0.53, 0.13, 250),
    const _Lch(0.27, 0.09, 277),
    const _Lch(0.40, 0.11, 262),
    const _Lch(0.94, 0.03, 250),
  );

  factory CoverColors._of(_Lch liquid, _Lch glass, _Lch panel, _Lch light) =>
      CoverColors(
        glass: glass.withLight(0.30).toArgb(),
        liquid: liquid.toArgb(),
        deepGlass: _Lch(0.28, min(glass.c, 0.088), _shade(glass.h)).toArgb(),
        deepLiquid:
            _Lch(0.445, min(liquid.c * 0.92, 0.135), _shade(liquid.h)).toArgb(),
        button: _Lch(0.325, min(liquid.c * 0.68, 0.1), _shade(liquid.h))
            .toArgb(),
        soft: _Lch(0.91, 0.045, liquid.h).toArgb(),
        panel: panel.toArgb(),
        light: light.toArgb(),
        onLight: _Lch(0.32, min(panel.c, 0.08), panel.h).toArgb(),
        accent: liquid.withLight(0.76).toArgb(),
      );

  /// Red deepens towards violet: on a whole screen, dark red looks heavy.
  static double _shade(double h) {
    final double hue = h % 360;
    return hue > 300 || hue < 45 ? _towards(hue, 300, 15) : hue;
  }

  /// Reads RGBA [pixels], a small thumbnail is enough.
  factory CoverColors.from(Uint8List pixels) {
    final List<_Swatch> swatches = _group(pixels);
    if (swatches.isEmpty) return plain;

    // What the liquid is made of: vivid, present, and neither pale nor dark
    _Swatch? main;
    double best = 0;
    for (final _Swatch s in swatches) {
      if (s.color.c < 0.035 || s.share < 0.012) continue;
      final double light = exp(-pow((s.color.l - 0.54) / 0.21, 2));
      final double score = sqrt(s.share) * s.color.c * (0.12 + light);
      if (score > best) {
        best = score;
        main = s;
      }
    }
    if (main == null) return plain;
    final _Lch liquid = _warm(main.color, 0.53, 0.095, 0.165);

    // The flask: another color of the cover if it has a deep one
    _Lch? deep;
    best = 0;
    for (final _Swatch s in swatches) {
      if (s.color.l > 0.44 || s.color.c < 0.035 || s.share < 0.02) continue;
      // Too far, the two colors fight: a dark brown beside a green. Night blue
      // and plum are the exception, they go with everything
      final _Lch shade = _warm(s.color, 0.28, 0.055, 0.092);
      final double distance = _distance(shade.h, liquid.h);
      final bool isNight = shade.h > 235 && shade.h < 345;
      if (distance > (isNight ? 118 : 55)) continue;
      final double score =
          sqrt(s.share) * s.color.c * (0.45 + min(distance, 45) / 60);
      if (score > best) {
        best = score;
        deep = shade;
      }
    }
    final _Lch glass = deep == null
        // Colors turn towards blue in the shade
        ? _Lch(0.28, min(liquid.c * 0.62, 0.095),
            _towards(liquid.h, 285, 26))
        : deep;

    // The header: the color seen first, whatever its lightness
    _Swatch wide = main;
    best = 0;
    for (final _Swatch s in swatches) {
      if (s.color.c < 0.045 || s.color.l > 0.88 || s.share < 0.05) continue;
      final double score = s.share * (0.02 + s.color.c);
      if (score > best) {
        best = score;
        wide = s;
      }
    }
    // Orange and yellow give brown at this lightness: rather the other color
    if (wide.color.h > 28 && wide.color.h < 112) wide = main;
    final _Lch warm = _warm(wide.color, 0.435, 0.06, 0.115);
    final _Lch panel =
        warm.h > 12 && warm.h < 50 ? _Lch(warm.l, warm.c, _shade(warm.h)) : warm;

    // Its button: the palest color of the cover
    _Swatch? pale;
    for (final _Swatch s in swatches) {
      if (s.color.l < 0.86 || s.share < 0.03 || s.color.c < 0.012) continue;
      if (pale == null || s.color.l * s.share > pale.color.l * pale.share) {
        pale = s;
      }
    }
    final _Lch light = pale == null
        ? _Lch(0.945, 0.035, panel.h)
        : _Lch(max(pale.color.l, 0.92), min(pale.color.c, 0.06), pale.color.h);

    return CoverColors._of(liquid, glass, panel, light);
  }

  /// A color at another lightness. Orange and yellow turn into brown and khaki
  /// when they get darker: they lean towards red first.
  static _Lch _warm(_Lch color, double light, double least, double most) {
    double h = color.h;
    double c = color.c.clamp(least, most);
    if (h > 32 && h < 124) {
      final double shade = ((0.72 - light) / 0.42).clamp(0.0, 1.0);
      final double target = h < 112 ? 26 : 150;
      h = _towards(h, target, 14 + 90 * shade);
      c = max(c, min(most, 0.125));
    }
    return _Lch(light, c, h);
  }

  static double _distance(double a, double b) {
    final double d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  /// [from] turned towards [to], by at most [step] degrees
  static double _towards(double from, double to, double step) {
    final double turn = (to - from + 540) % 360 - 180;
    return (from + turn.clamp(-step, step)) % 360;
  }

  /// Colors of the image and the share of each, near shades together.
  static List<_Swatch> _group(Uint8List pixels) {
    final Map<int, List<double>> buckets = {};
    int count = 0;
    for (int i = 0; i + 3 < pixels.length; i += 4) {
      if (pixels[i + 3] < 128) continue;
      final int r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
      final List<double> bucket =
          buckets[(r >> 4) << 8 | (g >> 4) << 4 | b >> 4] ??= [0, 0, 0, 0];
      bucket[0]++;
      bucket[1] += r;
      bucket[2] += g;
      bucket[3] += b;
      count++;
    }
    if (count == 0) return const [];
    final List<_Swatch> all = [
      for (final List<double> b in buckets.values)
        _Swatch(_Lch.fromRgb(b[1] / b[0], b[2] / b[0], b[3] / b[0]),
            b[0] / count),
    ]..sort((a, b) => b.share.compareTo(a.share));

    final List<_Swatch> merged = [];
    for (final _Swatch s in all) {
      final int near = merged.indexWhere((m) =>
          (m.color.l - s.color.l).abs() < 0.09 && m.color.gap(s.color) < 0.055);
      if (near < 0) {
        merged.add(s);
      } else {
        merged[near] = _Swatch(merged[near].color, merged[near].share + s.share);
      }
    }
    return merged;
  }
}

class _Swatch {
  const _Swatch(this.color, this.share);
  final _Lch color;
  final double share;
}

/// Lightness, chroma, hue (Oklab): equal steps look equal, whatever the hue.
class _Lch {
  const _Lch(this.l, this.c, this.h);

  factory _Lch.fromRgb(double r, double g, double b) {
    double linear(double v) {
      v /= 255;
      return v <= 0.04045
          ? v / 12.92
          : pow((v + 0.055) / 1.055, 2.4).toDouble();
    }

    double root(double v) => pow(v, 1 / 3).toDouble();
    final double lr = linear(r), lg = linear(g), lb = linear(b);
    final double x =
        root(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    final double y =
        root(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    final double z =
        root(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    final double a = 1.9779984951 * x - 2.4285922050 * y + 0.4505937099 * z;
    final double q = 0.0259040371 * x + 0.7827717662 * y - 0.8086757660 * z;
    return _Lch(
      0.2104542553 * x + 0.7936177850 * y - 0.0040720468 * z,
      sqrt(a * a + q * q),
      (atan2(q, a) * 180 / pi + 360) % 360,
    );
  }

  final double l;
  final double c;
  final double h;

  _Lch withLight(double value) => _Lch(value, c, h);
  _Lch times(double value) => _Lch(l, c * value, h);

  /// Distance between two hues, chroma included
  double gap(_Lch other) {
    final double a = h * pi / 180, b = other.h * pi / 180;
    final double x = c * cos(a) - other.c * cos(b);
    final double y = c * sin(a) - other.c * sin(b);
    return sqrt(x * x + y * y);
  }

  int toArgb() {
    // Out of what a screen can show: less chroma, same hue
    for (double chroma = c;; chroma *= 0.94) {
      final List<double> rgb = _linear(chroma);
      if (chroma < 0.005 || rgb.every((v) => v > -0.0005 && v < 1.0005)) {
        int channel(double v) {
          final double x = v.clamp(0.0, 1.0);
          final double s = x <= 0.0031308
              ? x * 12.92
              : 1.055 * pow(x, 1 / 2.4).toDouble() - 0.055;
          return (s * 255).round().clamp(0, 255);
        }

        return 0xFF000000 |
            channel(rgb[0]) << 16 |
            channel(rgb[1]) << 8 |
            channel(rgb[2]);
      }
    }
  }

  List<double> _linear(double chroma) {
    final double a = chroma * cos(h * pi / 180);
    final double b = chroma * sin(h * pi / 180);
    double cube(double v) => v * v * v;
    final double x = cube(l + 0.3963377774 * a + 0.2158037573 * b);
    final double y = cube(l - 0.1055613458 * a - 0.0638541728 * b);
    final double z = cube(l - 0.0894841775 * a - 1.2914855480 * b);
    return [
      4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z,
      -1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z,
      -0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z,
    ];
  }
}
