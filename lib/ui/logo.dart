import 'dart:math';

import 'package:flutter/material.dart';

/// The flask of Alchemy, drawn rather than loaded: the same outline from the
/// launch screen to the smallest badge, and its liquid can move.
class AlchemyLogo extends StatelessWidget {
  /// Height, the flask is narrower than tall
  final double size;

  /// How full it is, from 0 to 1. The icon of the app is at [restLevel].
  final double level;

  /// Seconds of swell. Still when null.
  final Animation<double>? phase;

  const AlchemyLogo({
    this.size = 40,
    this.level = restLevel,
    this.phase,
    super.key,
  });

  static const double restLevel = 0.336;

  /// Width of the flask for a height of 1
  static const double aspect = 0.68;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size * aspect, size),
        painter: LogoPainter(level: level, phase: phase),
      );
}

class LogoPainter extends CustomPainter {
  LogoPainter({required this.level, this.phase}) : super(repaint: phase);

  final double level;
  final Animation<double>? phase;

  static const Color _outline = Color(0xFF000000);
  static const Color _glass = Color(0xFFFFFFFF);
  static const Color _liquid = Color(0xFF33A4E0);

  /// Traced on the original drawing, on a grid where the flask is 1000 high
  static final Path _flask = Path()
    ..moveTo(211, 0)
    ..lineTo(559, 0)
    ..lineTo(559, 46)
    ..cubicTo(516, 52, 490, 84, 490, 134)
    ..lineTo(490, 424)
    ..lineTo(752, 838)
    ..cubicTo(806, 924, 790, 1000, 706, 1000)
    ..lineTo(64, 1000)
    ..cubicTo(-20, 1000, -36, 924, 18, 838)
    ..lineTo(280, 424)
    ..lineTo(280, 134)
    ..cubicTo(280, 84, 254, 52, 211, 46)
    ..close();

  static const double _line = 34;

  /// Room above the flask, for the bubbles that get out
  static const double _above = 245;
  static const double _total = _above + 1000 + _line;

  /// Center, radius and speed of the bubbles. The ones ahead go faster: they
  /// spread instead of travelling as a pack.
  static const List<(double x, double y, double r, double speed)> _bubbles = [
    (286, 587, 40.6, 74),
    (439, 522, 31, 92),
    (360, 413, 24, 112),
    (488, -100, 40.6, 80),
    (303, -95, 24, 100),
    (376, -211, 33.5, 118),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = size.height / _total;
    canvas
      ..save()
      ..translate(size.width / 2 - 385 * scale, _above * scale)
      ..scale(scale);

    canvas
      ..drawPath(
        _flask,
        Paint()
          ..color = _outline
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = _line * 2,
      )
      ..drawPath(_flask, Paint()..color = _glass);

    final double time = phase?.value ?? 0;
    final double surface = 1000 - level * 1000;
    final Path wave = Path()..moveTo(-60, 1100);
    for (double x = -60; x <= 830; x += 14) {
      final double q = (x - 495) / 460 * 2 * pi;
      wave.lineTo(
        x,
        surface -
            34 * cos(q - time * 2.2) -
            10 * sin(q * 0.6 + time * 1.7) * min(1, time),
      );
    }
    wave
      ..lineTo(830, 1100)
      ..close();
    canvas
      ..save()
      ..clipPath(_flask)
      ..drawPath(wave, Paint()..color = _liquid)
      // A rim of glass stays around the liquid
      ..drawPath(
        _flask,
        Paint()
          ..color = _glass
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 52,
      )
      ..restore();

    final Paint bubble = Paint()..color = _liquid;
    for (final (double x, double y, double r, double speed) in _bubbles) {
      // Starts where the original has it, then rises, leaves by the neck, and
      // comes back from the liquid
      const double top = -270;
      final double bottom = surface + 30;
      final double way = bottom - top;
      final double at = bottom - (bottom - y + time * speed) % way;
      final double fade = ((at - top) / 90).clamp(0.0, 1.0) *
          ((surface + 20 - at) / 60).clamp(0.0, 1.0);
      if (fade == 0) continue;
      final double sway = 10 * sin(time * 2.6 + y) * min(1, time);
      canvas.drawCircle(
        Offset(_inFlask(x, at) + sway, at),
        r * fade,
        bubble,
      );
    }
    canvas.restore();
  }

  /// Pushed towards the middle where the flask gets narrow.
  static double _inFlask(double x, double y) {
    final double half = y > 424
        ? 70 + (y - 424) * 0.63
        : y > -20
            ? 62
            : 62 + (-20 - y) * 0.8;
    return 385 + (x - 385).clamp(-half, half);
  }

  @override
  bool shouldRepaint(LogoPainter old) =>
      old.level != level || old.phase != phase;
}

/// The logo with its liquid moving.
class LiveLogo extends StatefulWidget {
  final double size;

  /// Fills up from empty when it appears
  final bool isFilling;
  const LiveLogo({this.size = 120, this.isFilling = false, super.key});

  @override
  State<LiveLogo> createState() => _LiveLogoState();
}

class _LiveLogoState extends State<LiveLogo> with TickerProviderStateMixin {
  static const int _seconds = 3600;
  late final AnimationController _time = AnimationController(
    vsync: this,
    duration: const Duration(seconds: _seconds),
  )..repeat();
  late final Animation<double> _phase =
      _time.drive(Tween<double>(begin: 0.001, end: _seconds.toDouble()));
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
    value: widget.isFilling ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.isFilling) _fill.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _time.stop();
      _fill.value = 1;
    }
  }

  @override
  void dispose() {
    _time.dispose();
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _fill,
        builder: (context, _) => AlchemyLogo(
          size: widget.size,
          level: AlchemyLogo.restLevel +
              0.2 * Curves.easeInOut.transform(_fill.value) -
              (widget.isFilling ? 0.0 : 0.2),
          phase: _phase,
        ),
      );
}
