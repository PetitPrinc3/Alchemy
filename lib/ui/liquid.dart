import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get_it/get_it.dart';

import '../service/audio_service.dart';
import '../utils/cover_colors.dart';

/// What moves with the music: the progress of the track and the swell of the
/// liquid.
///
/// Painters listen to it directly, so nothing is rebuilt while it runs. When the
/// player is open it ticks with the display, and reads the exact position each
/// time: a level updated a few times per second visibly climbs in steps. When
/// only the mini bar is visible, it wakes up just often enough for each step to
/// be a third of a pixel.
class PlaybackClock extends ChangeNotifier {
  PlaybackClock(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
    _level = _goal;
    _stateSub = _audioHandler.playbackState.listen((_) => _wake());
    _mediaItemSub = _audioHandler.mediaItem.listen((_) => _wake());
  }

  final AudioPlayerHandler _audioHandler = GetIt.I<AudioPlayerHandler>();
  late final Ticker _ticker;
  late final StreamSubscription<PlaybackState> _stateSub;
  late final StreamSubscription<MediaItem?> _mediaItemSub;
  Timer? _timer;
  Duration _lastTick = Duration.zero;

  /// Progress as drawn, from 0 to 1. Glides to the real one after a seek.
  double get level => _level;
  double _level = 0;

  /// Seconds of swell since the start
  double get phase => _phase;
  double _phase = 0;

  /// 1 when playing, 0 when paused, and in between while the waves calm down
  double get ripple => _ripple;
  double _ripple = 0;

  /// Position in seconds, for the labels
  final ValueNotifier<int> seconds = ValueNotifier(0);

  double? _scrub;

  /// Width of the mini bar, in physical pixels
  double miniBarPixels = 1000;

  /// Set when the player is open, even partly
  bool get isOpen => _isOpen;
  bool _isOpen = false;
  set isOpen(bool value) {
    if (value == _isOpen) return;
    _isOpen = value;
    _wake();
  }

  /// Set when the user, or the battery saver, turned animations off
  bool get isStill => _isStill;
  bool _isStill = false;
  set isStill(bool value) {
    if (value == _isStill) return;
    _isStill = value;
    _wake();
  }

  Duration get duration =>
      _audioHandler.mediaItem.value?.duration ?? Duration.zero;

  bool get _isPlaying {
    final PlaybackState state = _audioHandler.playbackState.value;
    return state.playing && state.processingState == AudioProcessingState.ready;
  }

  double get _goal {
    final double? scrub = _scrub;
    if (scrub != null) return scrub;
    final int total = duration.inMilliseconds;
    if (total <= 0) return 0;
    final int position =
        _audioHandler.playbackState.value.position.inMilliseconds;
    return (position / total).clamp(0.0, 1.0);
  }

  /// Follows the finger. The liquid rises and falls with it.
  void scrub(double fraction) {
    _scrub = fraction.clamp(0.0, 1.0);
    _wake();
  }

  /// Leaves the bar where the finger left it until the player has caught up.
  Future<void> commitScrub() async {
    final double? target = _scrub;
    if (target == null) return;
    try {
      await _audioHandler.seek(duration * target);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } finally {
      if (_scrub == target) _scrub = null;
    }
  }

  bool get _isSettled =>
      (_goal - _level).abs() < 0.002 &&
      ((_isPlaying ? 1 : 0) - _ripple).abs() < 0.01;

  bool get _needsTicker =>
      _scrub != null || !_isSettled || (_isOpen && _isPlaying && !_isStill);

  void _wake() {
    if (_needsTicker) {
      _timer?.cancel();
      _timer = null;
      if (!_ticker.isActive) {
        _lastTick = Duration.zero;
        _ticker.start();
      }
    } else if (!_ticker.isActive) {
      _snap();
      _scheduleStep();
    }
  }

  void _tick(Duration elapsed) {
    final double dt = min(
      (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond,
      0.05,
    );
    _lastTick = elapsed;

    // Exponential smoothing with the real frame time: same motion at 60, 90 or
    // 120 Hz, and no jump if a frame is late.
    _level += (_goal - _level) * (1 - exp(-dt * 10));
    _ripple += ((_isPlaying ? 1 : 0) - _ripple) * (1 - exp(-dt * 6));
    if (_isOpen && !_isStill) _phase += dt * _ripple;
    _updateSeconds();
    notifyListeners();

    if (!_needsTicker) {
      _ticker.stop();
      _scheduleStep();
    }
  }

  void _snap() {
    _level = _goal;
    _updateSeconds();
    // Nothing to draw in the background
    if (SchedulerBinding.instance.framesEnabled) notifyListeners();
  }

  void _scheduleStep() {
    _timer?.cancel();
    _timer = null;
    if (!_isPlaying) return;
    final int step =
        (duration.inMilliseconds / (miniBarPixels * 3)).round().clamp(50, 500);
    _timer = Timer.periodic(Duration(milliseconds: step), (_) => _snap());
  }

  void _updateSeconds() =>
      seconds.value = (duration.inMilliseconds * _goal / 1000).floor();

  @override
  void dispose() {
    _stateSub.cancel();
    _mediaItemSub.cancel();
    _timer?.cancel();
    _ticker.dispose();
    seconds.dispose();
    super.dispose();
  }
}

/// Where the parts of the player are, in the mini bar and in full screen.
@immutable
class PlayerMetrics {
  const PlayerMetrics({
    required this.screen,
    required this.mini,
    required this.miniCover,
    required this.cover,
    required this.isLandscape,
  });

  final Size screen;
  final Rect mini;
  final Rect miniCover;
  final Rect cover;
  final bool isLandscape;

  static const double miniHeight = 64;
  static const double topBarHeight = 48;
  static const double margin = 24;
  static const double _miniRadius = 22;

  /// Room kept under the cover for the title, the seek bar and the buttons
  static const double _controlsHeight = 336;

  factory PlayerMetrics.of(Size screen, EdgeInsets padding) {
    final bool isLandscape = screen.width > screen.height;
    final Rect mini;
    final Rect cover;
    if (isLandscape) {
      // On the right: the left side holds the cover of album and playlist pages
      final double left = screen.width * 0.46;
      mini = Rect.fromLTRB(
        left,
        screen.height - padding.bottom - 8 - miniHeight,
        screen.width - padding.right - 12,
        screen.height - padding.bottom - 8,
      );
      final double size = min(
        screen.height - padding.vertical - margin * 2,
        screen.width * 0.42,
      );
      cover = Rect.fromLTWH(
        padding.left + margin,
        padding.top + (screen.height - padding.vertical - size) / 2,
        size,
        size,
      );
    } else {
      final double bottom = screen.height -
          BottomPanel.inset(padding) -
          BottomPanel.tabsHeight -
          BottomPanel.gap;
      mini = Rect.fromLTRB(12, bottom - miniHeight, screen.width - 12, bottom);
      final double top = padding.top + 8 + topBarHeight + 16;
      final double size = min(
        screen.width - margin * 2,
        max(120.0, screen.height - top - padding.bottom - _controlsHeight),
      );
      cover = Rect.fromLTWH((screen.width - size) / 2, top, size, size);
    }
    return PlayerMetrics(
      screen: screen,
      mini: mini,
      miniCover: Rect.fromLTWH(mini.left + 10, mini.top + 10, 44, 44),
      cover: cover,
      isLandscape: isLandscape,
    );
  }

  /// Outline of the player at [t]: 0 is the mini bar, 1 the whole screen
  RRect outline(double t) => RRect.fromRectAndRadius(
        Rect.lerp(mini, Offset.zero & screen, t)!,
        // Square once open: the screen has its own corners
        Radius.circular(_miniRadius + 14 * sin(pi * t) - _miniRadius * t),
      );

  @override
  bool operator ==(Object other) =>
      other is PlayerMetrics &&
      other.screen == screen &&
      other.mini == mini &&
      other.cover == cover;

  @override
  int get hashCode => Object.hash(screen, mini, cover);
}

/// What the player takes from a cover.
@immutable
class LiquidColors {
  const LiquidColors({
    required this.glass,
    required this.liquid,
    required this.deepGlass,
    required this.deepLiquid,
    required this.button,
    required this.soft,
  });

  factory LiquidColors.of(CoverColors c) => LiquidColors(
        glass: Color(c.glass),
        liquid: Color(c.liquid),
        deepGlass: Color(c.deepGlass),
        deepLiquid: Color(c.deepLiquid),
        button: Color(c.button),
        soft: Color(c.soft),
      );

  /// Without a cover
  static final LiquidColors plain = LiquidColors.of(CoverColors.plain);

  /// The mini bar
  final Color glass;
  final Color liquid;

  /// The full screen
  final Color deepGlass;
  final Color deepLiquid;
  final Color button;

  /// Secondary text
  final Color soft;

  static LiquidColors lerp(LiquidColors a, LiquidColors b, double t) =>
      LiquidColors(
        glass: Color.lerp(a.glass, b.glass, t)!,
        liquid: Color.lerp(a.liquid, b.liquid, t)!,
        deepGlass: Color.lerp(a.deepGlass, b.deepGlass, t)!,
        deepLiquid: Color.lerp(a.deepLiquid, b.deepLiquid, t)!,
        button: Color.lerp(a.button, b.button, t)!,
        soft: Color.lerp(a.soft, b.soft, t)!,
      );
}

/// Gives the colors of the player to what is drawn on it.
class PlayerColors extends InheritedWidget {
  const PlayerColors({required this.colors, required super.child, super.key});

  final LiquidColors colors;

  static LiquidColors of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerColors>()?.colors ??
      LiquidColors.plain;

  @override
  bool updateShouldNotify(PlayerColors old) => old.colors != colors;
}

/// The player is a flask: lying on its side as the mini bar, upright in full
/// screen. The liquid follows gravity while it stands up.
class LiquidPainter extends CustomPainter {
  LiquidPainter({
    required this.expansion,
    required this.clock,
    required this.metrics,
    required this.tint,
    required this.from,
    required this.to,
    required this.speed,
  }) : super(repaint: Listenable.merge([expansion, clock, tint]));

  final Animation<double> expansion;
  final PlaybackClock clock;
  final PlayerMetrics metrics;

  /// Goes from [from] to [to] when the track changes
  final Animation<double> tint;
  final LiquidColors from;
  final LiquidColors to;

  /// Current speed of the expansion: the faster it moves, the more it sloshes
  final double Function() speed;

  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final double t = expansion.value;
    final LiquidColors colors = LiquidColors.lerp(from, to, tint.value);
    final RRect outline = metrics.outline(t);
    final double width = outline.width;
    final double height = outline.height;

    canvas.save();
    canvas.clipRRect(outline);
    final Color glass = Color.lerp(colors.glass, colors.deepGlass, t)!;
    final Color liquid = Color.lerp(colors.liquid, colors.deepLiquid, t)!;
    canvas.drawColor(glass, BlendMode.srcOver);

    // Quarter turn, from "liquid on the left" to "liquid at the bottom"
    final double angle = (1 - Curves.easeInOut.transform(t)) * pi / 2;
    final double depth =
        (width * sin(angle)).abs() + (height * cos(angle)).abs();
    final double span =
        (width * cos(angle)).abs() + (height * sin(angle)).abs();

    // In full screen the surface stays visible, even at the very start and end
    final double fill = 0.03 * t + clock.level * (1 - 0.07 * t);
    final double surface = (0.5 - fill) * depth;
    final double slosh =
        min(speed().abs() * 5, 14.0) * min(1.0, min(t, 1 - t) * 6);
    final double amplitude = 3.2 + 3.8 * t + slosh;
    final double wavelength = 32 + 198 * t;

    canvas.translate(outline.center.dx, outline.center.dy);
    canvas.rotate(angle);

    if (t > 0) {
      _paint.color = Color.lerp(glass, liquid, 0.5)!
          .withValues(alpha: t);
      canvas.drawPath(
        _wave(span, depth, surface - 9 * t, amplitude, wavelength * 1.35, -1),
        _paint,
      );
    }
    _paint.color = liquid;
    canvas.drawPath(
      _wave(span, depth, surface, amplitude, wavelength, 1),
      _paint,
    );
    canvas.restore();
  }

  Path _wave(double span, double depth, double surface, double amplitude,
      double wavelength, int direction) {
    final double half = span / 2 + 8;
    final double step = max(2.0, span / 120);
    final double swell = clock.phase * direction;
    final Path path = Path()..moveTo(-half, depth);
    // Two sines of unrelated lengths: the pattern never visibly repeats
    for (double x = -half; x < half + step; x += step) {
      final double q = x / wavelength * 2 * pi;
      path.lineTo(
        x,
        surface +
            amplitude *
                (0.72 * sin(q + swell * 1.15) +
                    0.28 * sin(q * 1.7 - swell * 0.8)),
      );
    }
    return path
      ..lineTo(half + step, depth)
      ..close();
  }

  @override
  bool shouldRepaint(LiquidPainter old) =>
      old.metrics != metrics || old.from != from || old.to != to;
}

/// Clips the content of the player to its outline while it opens.
class PlayerClipper extends CustomClipper<RRect> {
  PlayerClipper(this.expansion, this.metrics) : super(reclip: expansion);

  final Animation<double> expansion;
  final PlayerMetrics metrics;

  @override
  RRect getClip(Size size) => metrics.outline(expansion.value);

  @override
  bool shouldReclip(PlayerClipper old) => old.metrics != metrics;
}

/// Played part of the seek bar as a ripple, the rest as a line.
class RipplePainter extends CustomPainter {
  RipplePainter({required this.clock, required this.isDragging})
      : super(repaint: clock);

  final PlaybackClock clock;
  final bool isDragging;

  static const double knobRadius = 9;
  static const double _wavelength = 26;

  @override
  void paint(Canvas canvas, Size size) {
    const double left = 2;
    final double right = size.width - 2;
    final double y = size.height / 2;
    final double x = knobRadius + clock.level * (size.width - knobRadius * 2);
    final Paint line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 4;

    canvas.drawLine(
      Offset(x, y),
      Offset(right, y),
      line..color = const Color(0x57FFFFFF),
    );

    final Path played = Path()..moveTo(left, y);
    for (double i = left; i < x; i += 2) {
      // Flat at both ends: starts from the edge and meets the knob
      final double ease = min(1.0, min(i - left, x - i) / 16);
      played.lineTo(
        i,
        y +
            4.2 *
                clock.ripple *
                ease *
                sin(i / _wavelength * 2 * pi - clock.phase * 2.4),
      );
    }
    played.lineTo(x, y);
    canvas.drawPath(played, line..color = Colors.white);
    canvas.drawCircle(
      Offset(x, y),
      isDragging ? knobRadius + 3 : knobRadius,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(RipplePainter old) => old.isDragging != isDragging;
}

/// The row of the playing track, in a list: it fills up with the music, as the
/// player does.
class PlayingRowPainter extends CustomPainter {
  PlayingRowPainter({required this.clock, required this.color})
      : super(repaint: clock);

  final PlaybackClock clock;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final RRect outline = RRect.fromRectAndRadius(
      Rect.fromLTRB(8, 1, size.width - 8, size.height - 1),
      const Radius.circular(20),
    );
    final Paint paint = Paint()..color = color.withValues(alpha: 0.1);
    canvas
      ..save()
      ..clipRRect(outline)
      ..drawRRect(outline, paint);
    // Some from the start: a row that is still empty has to move as well. Never
    // behind the title, which has the same color.
    final double surface = size.height * (0.84 - 0.3 * clock.level);
    // Flatter once paused
    final double height = 1.2 + 3 * clock.ripple;
    for (final (double alpha, double lift, double length, int way) in const [
      (0.1, 5, 150, -1),
      (0.2, 0, 112, 1),
    ]) {
      final Path liquid = Path()..moveTo(0, size.height);
      final double swell = clock.phase * 1.7 * way;
      for (double x = 0; x <= size.width + 4; x += 4) {
        final double q = x / length * 2 * pi;
        liquid.lineTo(
          x,
          surface -
              lift +
              height *
                  (0.72 * sin(q + swell * 1.15) +
                      0.28 * sin(q * 1.7 - swell * 0.8)),
        );
      }
      liquid
        ..lineTo(size.width + 4, size.height)
        ..close();
      canvas.drawPath(liquid, paint..color = color.withValues(alpha: alpha));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlayingRowPainter old) => old.color != color;
}

/// The bottom of the screen: tabs, on a panel with round shoulders which also
/// carries the mini bar. The size is shared with the player, drawn above.
abstract final class BottomPanel {
  static const double tabsHeight = 52;

  /// Between the mini bar and the tabs
  static const double gap = 8;

  /// Part of the mini bar that the panel holds. The rest stands out of it
  static const double socket = PlayerMetrics.miniHeight - 8;
  static const Radius shoulder = Radius.circular(28);

  /// Under the tabs: the gesture bar of the system
  static double inset(EdgeInsets padding) => max(padding.bottom, 12) + 2;
}
