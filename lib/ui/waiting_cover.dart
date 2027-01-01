import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart'
    show HttpExceptionWithStatus;

import '../fonts/line_icons.dart';
import '../utils/connectivity.dart';

/// Takes the place of a cover until it is there: the picture of the tracks that
/// have none, but its water moves.
class WaitingCover extends StatefulWidget {
  const WaitingCover({this.isMoving = true, super.key});

  /// Nothing comes any more otherwise
  final bool isMoving;

  @override
  State<WaitingCover> createState() => _WaitingCoverState();
}

class _WaitingCoverState extends State<WaitingCover>
    with TickerProviderStateMixin {
  late final AnimationController _waves =
      AnimationController(vsync: this, duration: const Duration(seconds: 5));

  /// Not at once: most covers are there before anybody misses them
  late final AnimationController _arrival = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  )..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(WaitingCover old) {
    super.didUpdateWidget(old);
    _update();
  }

  void _update() {
    final bool isMoving =
        widget.isMoving && !MediaQuery.disableAnimationsOf(context);
    if (isMoving == _waves.isAnimating) return;
    isMoving ? _waves.repeat() : _waves.stop();
  }

  @override
  void dispose() {
    _waves.dispose();
    _arrival.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: CurvedAnimation(
            parent: _arrival, curve: const Interval(0.4, 1)),
        child: ExcludeSemantics(
          child: RepaintBoundary(
            // Drawn for one size, for the note to stay in its place
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox.square(
                dimension: 100,
                child: CustomPaint(
                  painter: _WavesPainter(_waves),
                  child: const Align(
                    alignment: Alignment(0, -0.06),
                    child: Icon(LineIcons.double_note,
                        size: 48, color: Color(0xFFCBE5FF)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// The drawing of assets/cover.jpg, a little brighter: it has to be seen on the
/// player, which has the same colors then.
class _WavesPainter extends CustomPainter {
  _WavesPainter(this.phase) : super(repaint: phase);

  final Animation<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFF2A3172), BlendMode.srcOver);
    final double turn = phase.value * 2 * pi;
    // Whole turns: the end of the animation is its beginning
    canvas.drawPath(_wave(size, 61.5, 62, 19.5 - 62 * phase.value, turn),
        Paint()..color = const Color(0xFF285296));
    canvas.drawPath(_wave(size, 65.8, 55, 55 * phase.value - 4.8, turn),
        Paint()..color = const Color(0xFF2B7BC2));
  }

  Path _wave(
      Size size, double surface, double length, double shift, double turn) {
    final double height = 1.8 + 0.5 * sin(turn);
    final Path path = Path()..moveTo(0, size.height);
    for (double x = 0; x <= size.width; x += 2) {
      path.lineTo(
          x, surface + height * sin((x - shift) / length * 2 * pi));
    }
    return path
      ..lineTo(size.width, size.height)
      ..close();
  }

  @override
  bool shouldRepaint(_WavesPainter old) => old.phase != phase;
}

/// Asks again for a picture that did not come: after a while, then when the
/// network is back.
class Retried extends StatefulWidget {
  const Retried({required this.id, required this.builder, super.key});

  /// Of the picture. Another one starts from the beginning.
  final String id;

  /// What is built has to depend on the number of the attempt, with a key for
  /// instance, and to tell when it fails. It is over when nothing more is tried
  /// for now.
  final Widget Function(BuildContext context, int attempt, bool isOver,
      void Function(Object error) onFailed) builder;

  @override
  State<Retried> createState() => _RetriedState();
}

class _RetriedState extends State<Retried> {
  static const List<Duration> _waits = [
    Duration(seconds: 3),
    Duration(seconds: 12),
    Duration(seconds: 45),
  ];

  int _attempt = 0;
  int _failures = 0;
  bool _hasFailed = false;
  bool _isOver = false;
  Timer? _timer;

  @override
  void didUpdateWidget(Retried old) {
    super.didUpdateWidget(old);
    if (widget.id == old.id) return;
    _forget();
    _failures = 0;
    _attempt++;
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    _timer?.cancel();
    if (_hasFailed) network.removeListener(_onNetwork);
    _hasFailed = false;
    _isOver = false;
  }

  /// Called while it is built.
  void _onFailed(Object error) {
    if (_hasFailed) return;
    _hasFailed = true;
    network.addListener(_onNetwork);
    if (!_isLasting(error) &&
        !network.isOffline &&
        _failures < _waits.length) {
      _timer = Timer(_waits[_failures++], _tryAgain);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _hasFailed) setState(() => _isOver = true);
    });
  }

  /// There is no such picture, in this file or on this server.
  bool _isLasting(Object error) =>
      !widget.id.startsWith('http') ||
      error is HttpExceptionWithStatus &&
          error.statusCode >= 400 &&
          error.statusCode < 500 &&
          error.statusCode != 408 &&
          error.statusCode != 429;

  void _onNetwork() {
    if (!network.isOnline) return;
    _failures = 0;
    _tryAgain();
  }

  void _tryAgain() => setState(() {
        _forget();
        _attempt++;
      });

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _attempt, _isOver, _onFailed);
}
