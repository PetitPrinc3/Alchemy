import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Liquid of the app, seen from the side: two waves crossing each other.
///
/// Everything is computed again at each frame of the display, level included:
/// it flows to its new height instead of jumping there.
class LiquidWave extends StatefulWidget {
  final Color color;

  /// Height of the liquid between 0 and 1, read at each frame
  final double Function() level;

  /// Hangs from the top instead of filling the bottom
  final bool isFromTop;
  final Widget? child;

  const LiquidWave({
    required this.color,
    required this.level,
    this.isFromTop = false,
    this.child,
    super.key,
  });

  @override
  State<LiquidWave> createState() => _LiquidWaveState();
}

class _LiquidWaveState extends State<LiquidWave>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _time = ValueNotifier(0);
  late final Ticker _ticker;
  late double _level = widget.level();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onFrame)..start();
  }

  void _onFrame(Duration elapsed) {
    final double now =
        elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final double step = min(now - _time.value, 0.05);
    _level += (widget.level() - _level) * (1 - exp(-step * 5));
    _time.value = now;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _WavePainter(
              _time, () => _level, widget.color, widget.isFromTop),
          child: widget.child,
        ),
      );
}

class _WavePainter extends CustomPainter {
  final ValueNotifier<double> time;
  final double Function() level;
  final Color color;
  final bool isFromTop;
  _WavePainter(this.time, this.level, this.color, this.isFromTop)
      : super(repaint: time);

  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (!isFromTop) {
      canvas
        ..translate(0, size.height)
        ..scale(1, -1);
    }
    void wave(double surface, double phase, double length, Color color) {
      final Path path = Path()..moveTo(0, 0);
      for (double x = 0; x <= size.width + 4; x += 4) {
        final double q = x / length * 2 * pi;
        path.lineTo(
          x,
          surface + sin(q + phase) * 9 + sin(q * 0.53 - phase * 0.7) * 6,
        );
      }
      path
        ..lineTo(size.width + 4, 0)
        ..close();
      canvas.drawPath(path, _paint..color = color);
    }

    final double t = time.value;
    final double surface = size.height * level();
    wave(surface + 14, t * 0.9, 300, color.withValues(alpha: 0.35));
    wave(surface, -t * 1.2 + 2, 240, color);
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.color != color || old.isFromTop != isFromTop || old.time != time;
}
