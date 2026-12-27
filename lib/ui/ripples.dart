import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'logo.dart';

enum RippleMood { calm, listening, searching, found }

/// The movement of the recognition: a drop in the water, around the flask.
///
/// Disks breathe over two seconds, a ring leaves every second for the edges of
/// the screen, and the sound bends all of them.
class Ripples extends ChangeNotifier {
  Ripples(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  static const double breath = 2;

  late final Ticker _ticker;
  Duration _last = Duration.zero;
  RippleMood _mood = RippleMood.calm;
  bool _isStill = false;

  /// Of the microphone, from 0 to 1
  double volume = 0;

  /// Loudest sound of the last seconds: a phone far from the music still has
  /// something to show.
  double _peak = 0;

  /// In seconds, like [listenedSince]
  double now = 0;
  double listenedSince = 0;
  double _nextRing = 0;

  /// What is drawn, always on its way to what [mood] asks
  double loudness = 0;
  double level = AlchemyLogo.restLevel;
  double power = 0;
  double waiting = 0;
  double press = 0;
  double _pressSpeed = 0;
  bool isPressed = false;
  final List<Ring> rings = [];

  /// Without animations, only the states show.
  bool get isStill => _isStill;
  set isStill(bool value) {
    _isStill = value;
    _settle();
  }

  RippleMood get mood => _mood;
  set mood(RippleMood value) {
    if (value == RippleMood.listening) {
      listenedSince = _nextRing = now;
      _peak = 0;
      rings.clear();
    }
    _mood = value;
    _settle();
  }

  bool get isBusy =>
      _mood == RippleMood.listening || _mood == RippleMood.searching;

  /// Covered by the color of the song: nothing to draw anymore.
  void rest() => _ticker.stop();

  void _settle() {
    if (!_isStill) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
      return;
    }
    _ticker.stop();
    now = listenedSince + breath / 2;
    level = _levelFor(4);
    power = isBusy ? 1 : 0;
    waiting = _mood == RippleMood.searching ? 1 : 0;
    loudness = press = 0;
    rings.clear();
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    // After a pause of the app, it goes on from where it was
    final double dt = min((elapsed - _last).inMicroseconds / 1e6, 0.05);
    _last = elapsed;
    now += dt;

    _peak = max(_peak * exp(-dt / 6), volume);
    final double heard = _mood == RippleMood.listening && _peak > 0.004
        ? 0.75 * pow(volume / max(_peak, 0.08), 0.8).toDouble()
        : 0;
    loudness = _near(loudness, heard, dt, heard > loudness ? 16 : 5);
    level = _near(level, _levelFor(now - listenedSince), dt, 5);
    power = _near(power, isBusy ? 1 : 0, dt, isBusy ? 30 : 9);
    waiting = _near(waiting, _mood == RippleMood.searching ? 1 : 0, dt, 9);

    // A spring: the disk sinks under the finger, and comes back
    _pressSpeed +=
        ((isPressed ? 1 : 0) - press) * 620 * dt - _pressSpeed * 27 * dt;
    press += _pressSpeed * dt;

    if (isBusy && now >= _nextRing) {
      rings.add(Ring(now, 0.35 + 0.65 * loudness));
      _nextRing += 1;
    }
    rings.removeWhere((ring) => now - ring.born > Ring.life);
    notifyListeners();
  }

  /// Slower and slower: how long it listens is not known.
  double _levelFor(double listened) => switch (_mood) {
        RippleMood.calm => AlchemyLogo.restLevel,
        RippleMood.listening =>
          AlchemyLogo.restLevel + 0.16 * (1 - exp(-listened / 3.5)),
        _ => 0.57,
      };

  static double _near(double from, double to, double seconds, double speed) =>
      from + (to - from) * (1 - exp(-seconds * speed));

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class Ring {
  const Ring(this.born, this.strength);

  static const double life = 3.4;
  final double born;
  final double strength;
}

/// Progress from 0 to 1 of what starts at [from] and lasts [length].
double part(double time, double from, double length) =>
    ((time - from) / length).clamp(0.0, 1.0);

/// Goes a bit too far, and comes back.
double overshoot(double t) =>
    1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2).toDouble();

class RipplesPainter extends CustomPainter {
  RipplesPainter({
    required this.ripples,
    required this.arrival,
    required this.isLeaving,
    required this.center,
    required this.scale,
    required this.background,
    required this.color,
    required this.ink,
    required this.flood,
  }) : super(repaint: Listenable.merge([ripples, arrival]));

  final Ripples ripples;

  /// Of the song. Its color comes out of the flask, and covers the screen.
  final Animation<double> arrival;
  final bool isLeaving;

  final Offset center;

  /// 1 on a screen of 390 px
  final double scale;
  final Color background;
  final Color color;
  final Color ink;
  final Color flood;

  /// Seconds of [arrival]
  static const double length = 1.3;
  static const double _flooding = 0.62;

  /// Radius of the disk at rest
  static const double disk = 68;

  /// Radius and opacity of the disks that breathe, the largest first
  static const List<(double, double)> _disks = [
    (176, 0.13),
    (130, 0.16),
    (94, 0.2),
  ];

  static final Paint _paint = Paint();
  Paint _fill(Color color, double opacity) => _paint
    ..style = PaintingStyle.fill
    ..color = color.withValues(alpha: color.a * opacity.clamp(0, 1));

  /// A circle whose edge waves, by [relief] px at most.
  Path _drop(double radius, double relief, double turn) {
    if (relief < 0.05) {
      return Path()
        ..addOval(Rect.fromCircle(center: center, radius: max(0, radius)));
    }
    final int points = radius > 260 ? 160 : 96;
    final Path path = Path();
    for (int i = 0; i < points; i++) {
      final double a = i / points * 2 * pi;
      final double r = radius +
          relief *
              (0.56 * sin(2 * a + turn * 0.9) +
                  0.36 * sin(3 * a - turn * 1.25 + 1) +
                  0.08 * sin(4 * a + turn * 1.6));
      final double x = center.dx + r * cos(a), y = center.dy + r * sin(a);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final double seconds = arrival.value * length;
    if (arrival.value == 0 || isLeaving || seconds < _flooding) {
      _paintWater(canvas, isLeaving ? 0 : seconds);
    }
    if (arrival.value == 0) return;
    if (isLeaving || seconds >= _flooding) {
      canvas.drawRect(
        Offset.zero & size,
        _fill(flood, isLeaving ? arrival.value : 1),
      );
      return;
    }

    // As far as the furthest corner
    final double reach = 60 +
        Offset(
          max(center.dx, size.width - center.dx),
          max(center.dy, size.height - center.dy),
        ).distance;
    final double p = seconds / _flooding;
    final double radius = disk * scale +
        (reach - disk * scale) * (pow(p, 2.1) * (1 - 0.25 * p) + 0.25 * p * p);
    final double relief = sin(pi * p) * scale;
    canvas
      ..drawPath(
        _drop(radius * 1.22, min(34, radius * 0.13) * relief,
            ripples.now * 2),
        _fill(flood, 0.45),
      )
      ..drawPath(
        _drop(radius, min(42, radius * 0.16) * relief, ripples.now * 2.2),
        _fill(flood, 1),
      );
    _paintFlask(canvas, 1 + 1.25 * seconds, 1 - part(seconds, 0, 0.2));
  }

  void _paintWater(Canvas canvas, double found) {
    final Ripples r = ripples;
    final double now = r.now, loud = r.loudness;

    // Calm: a halo says that it can be touched
    canvas.drawPath(
      _drop((disk + 15 + 4 * (0.5 + 0.5 * sin(now * 1.9))) * scale, 7 * scale,
          now),
      _fill(color, 0.1 * (1 - r.power)),
    );

    for (final Ring ring in r.rings) {
      final double age = now - ring.born;
      final double shown = part(age, 0.1, 0.5) *
          (1 - Curves.easeInOut.transform(part(age, 1.1, 2.2))) *
          // Carried away by the color, or gone with the search
          (r.mood == RippleMood.found ? 1 : r.power);
      if (shown < 0.01) continue;
      canvas.drawPath(
        _drop(
          (128 + 150 * pow(age, 1.06)) * scale,
          17 * ring.strength * exp(-age * 0.75) * scale,
          ring.born * 2 + age * 1.6,
        ),
        _paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 + 3 * shown * (0.5 + ring.strength * 0.6)
          ..color = Color.lerp(color, ink, 0.35)!
              .withValues(alpha: 0.72 * shown * ring.strength),
      );
    }

    // They leave one after the other, and come back together
    final double u = (now - r.listenedSince) % Ripples.breath;
    for (int i = 0; i < _disks.length; i++) {
      final (double radius, double opacity) = _disks[i];
      final double go =
          Curves.easeOutCubic.transform(part(u, 0.06 + 0.17 * i, 0.95));
      final double back = Curves.easeInOut
          .transform(part(u, 1.08 + 0.06 * (_disks.length - i), 0.8));
      final double out = go * (1 - back);
      final double shown =
          opacity * r.power * (1 - back * back) * min(1, go * 4);
      if (shown < 0.004) continue;
      canvas.drawPath(
        _drop(
          (disk + (radius * (0.97 + 0.09 * loud) - disk) * out) * scale,
          (5 + 17 * loud) * out * (1 - 0.2 * i) * scale,
          now * 1.5 + i * 1.3,
        ),
        _fill(color, shown),
      );
    }

    final double sunk = 1 - 0.1 * r.press;
    canvas.drawPath(
      _drop((disk + 2.5 * loud) * sunk * scale, (2.5 + 9 * loud) * scale,
          now * 1.6),
      _fill(Color.lerp(background, color, 0.36)!, 1),
    );
    if (found == 0) _paintFlask(canvas, sunk * (1 + 0.05 * loud), 1);
  }

  /// The logo, in one color: a line, and what it holds.
  void _paintFlask(Canvas canvas, double size, double opacity) {
    if (opacity <= 0) return;
    final double scale = 80 * size * this.scale / 1000;
    canvas
      ..save()
      ..translate(center.dx - 385 * scale, center.dy - 3 - 500 * scale)
      ..scale(scale)
      ..saveLayer(
        const Rect.fromLTRB(-90, -60, 860, 1060),
        Paint()..color = Colors.white.withValues(alpha: opacity),
      );
    final double surface = 1000 - ripples.level * 1000;
    final double height = 12 + 95 * ripples.loudness;
    final Path wave = Path()..moveTo(-60, 1100);
    for (double x = -60; x <= 830; x += 20) {
      wave.lineTo(
        x,
        surface -
            height *
                (0.75 * sin(x / 460 * 2 * pi - ripples.now * 3.4) +
                    0.25 * sin(x / 270 * 2 * pi + ripples.now * 2.6)),
      );
    }
    wave
      ..lineTo(830, 1100)
      ..close();
    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..save()
      ..clipPath(LogoPainter.flask)
      ..drawPath(wave, Paint()..color = ink)
      // A rim of glass stays around the liquid
      ..drawPath(
        LogoPainter.flask,
        line
          ..blendMode = BlendMode.clear
          ..strokeWidth = 140,
      )
      ..restore()
      ..drawPath(
        LogoPainter.flask,
        line
          ..blendMode = BlendMode.srcOver
          ..color = ink
          ..strokeWidth = 62,
      )
      ..restore()
      ..restore();
  }

  @override
  bool shouldRepaint(RipplesPainter old) =>
      old.isLeaving != isLeaving ||
      old.center != center ||
      old.scale != scale ||
      old.background != background ||
      old.color != color ||
      old.ink != ink ||
      old.flood != flood;
}

/// Five bars that follow the sound, then dots that wait.
class SoundBars extends StatelessWidget {
  final Ripples ripples;
  final Color color;
  const SoundBars(this.ripples, {required this.color, super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(46, 36),
        painter: _BarsPainter(ripples, color),
      );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.ripples, this.color) : super(repaint: ripples);

  final Ripples ripples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double wait = ripples.waiting;
    if (ripples.power < 0.01) return;
    for (int i = 0; i < 5; i++) {
      final double height = 5 +
          (5 +
                  24 *
                      ripples.loudness *
                      (0.5 + 0.5 * sin(ripples.now * 5.3 + i * 1.9).abs())) *
              (1 - wait);
      // One after the other
      final double turn = max(0, sin(ripples.now * 6 - i * 0.75));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(size.width / 2 + (i - 2) * 10,
                size.height / 2 - 3 * wait * turn),
            width: 4.6,
            height: height,
          ),
          const Radius.circular(2.3),
        ),
        Paint()
          ..color = color.withValues(
            alpha: color.a * ripples.power * (1 - 0.45 * wait * (1 - turn)),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color;
}
