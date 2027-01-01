import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../main.dart';
import '../service/audio_service.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import '../utils/cover_colors.dart';
import 'cached_image.dart';
import 'liquid.dart';
import 'player_screen.dart';
import 'scrolling_text.dart';

/// Opens and closes the player from anywhere.
class PlayerSheetController {
  _ExpandablePlayerState? _state;

  bool get isOpen => _state?._isOpen ?? false;
  void open() => _state?._settle(1);
  void close() => _state?._settle(0);
}

final PlayerSheetController playerSheet = PlayerSheetController();

/// Mini bar and full screen player in a single widget, over the whole app.
///
/// Opening it is not a page transition: the bar itself grows under the finger,
/// its cover becomes the big one, and it can be stopped, reversed or thrown at
/// any point. Each part is laid out once at its final size, then only moved,
/// scaled and faded, so nothing is rebuilt nor laid out during the movement.
class ExpandablePlayer extends StatefulWidget {
  const ExpandablePlayer({super.key});

  @override
  State<ExpandablePlayer> createState() => _ExpandablePlayerState();
}

class _ExpandablePlayerState extends State<ExpandablePlayer>
    with TickerProviderStateMixin {
  final AudioPlayerHandler _audioHandler = GetIt.I<AudioPlayerHandler>();

  /// 0 is the mini bar, 1 the full screen
  late final AnimationController _expansion = AnimationController(vsync: this);
  late final AnimationController _tint;
  late final PlaybackClock _clock = PlaybackClock(this);

  /// No bounce. Slightly over the critical damping, which rounding errors could
  /// otherwise miss.
  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 230,
    ratio: 1.02,
  );

  late PlayerMetrics _metrics;
  StreamSubscription<MediaItem?>? _mediaItemSub;
  LiquidColors? _from;
  LiquidColors? _to;
  double _dragSpeed = 0;
  bool _isDragging = false;

  /// The full screen part is built shortly after the bar appears, while nothing
  /// moves: the first opening is then as smooth as the next ones.
  bool _isFullBuilt = false;

  bool get _isOpen => _expansion.value > 0.5;

  @override
  void initState() {
    super.initState();
    playerSheet._state = this;
    // Not lazy: it would be created by dispose() if nothing was ever played
    _tint = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
      value: 1,
    );
    _expansion.addListener(_onExpansion);
    _mediaItemSub = _audioHandler.mediaItem.listen(_updateColors);
    playerBarState.addListener(_onVisibility);
    _onVisibility();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _clock.isStill = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    if (playerSheet._state == this) playerSheet._state = null;
    playerBarState.removeListener(_onVisibility);
    _mediaItemSub?.cancel();
    _lateColors?.cancel();
    _clock.dispose();
    _tint.dispose();
    _expansion.dispose();
    super.dispose();
  }

  void _onExpansion() => _clock.isOpen = _expansion.value > 0;

  void _onVisibility() {
    if (!playerBarState.state) {
      // Stopped while open
      _expansion.value = 0;
    } else if (!_isFullBuilt) {
      Future<void>.delayed(const Duration(milliseconds: 700), _buildFull);
    }
  }

  void _buildFull() {
    if (mounted && !_isFullBuilt) setState(() => _isFullBuilt = true);
  }

  Timer? _lateColors;

  /// The cover that gave the current colors, null for the ones of the app
  String? _colored;

  Future<void> _updateColors(MediaItem? item) async {
    if (item == null || !settings.colorGradientBackground) return;
    final String url = PlayerCover.thumbnailOf(item);
    // The ones of the app if the cover is late: not those of another track
    _lateColors?.cancel();
    if (_colored == url) return;
    _lateColors = Timer(const Duration(milliseconds: 600),
        () => _setColors(null, CoverColors.plain));
    try {
      final CoverColors colors = await imagesDatabase.colorsOf(url);
      if (!mounted || _audioHandler.mediaItem.value?.id != item.id) return;
      _lateColors?.cancel();
      if (_colored != url) _setColors(url, colors);
    } catch (_) {
      // Asked for again once the cover is there
    }
  }

  void _setColors(String? cover, CoverColors colors) {
    if (_to != null && cover == null && _colored == null) return;
    _colored = cover;
    setState(() {
      final LiquidColors? to = _to;
      // Starts from what is on screen, even in the middle of a transition
      if (to != null) {
        _from = LiquidColors.lerp(_from ?? to, to, _tint.value);
      }
      _to = LiquidColors.of(colors);
    });
    _tint.forward(from: 0);
  }

  // ---- Movement ----

  /// Ends the movement at 0 or 1, from the speed given by the finger if any.
  void _settle(double target, {double? speed}) {
    _buildFull();
    if (!_expansion.isAnimating && speed == null) {
      // Tapped: leaves gently, arrives gently
      _expansion.animateTo(
        target,
        duration: const Duration(milliseconds: 520),
        curve: const Cubic(0.3, 0, 0.1, 1),
      );
      return;
    }
    // Released, or changed its mind on the way: keeps the current speed
    final double velocity = speed ?? _expansion.velocity;
    _expansion.fling(
      velocity: target == 1 ? max(velocity, 0.01) : min(velocity, -0.01),
      springDescription: _spring,
    );
  }

  void _onDragStart(DragStartDetails details) {
    _buildFull();
    _expansion.stop();
    _isDragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    // The top edge stays under the finger
    final double delta = -details.primaryDelta! / _metrics.mini.top;
    _dragSpeed = _dragSpeed * 0.7 + delta * 60 * 0.3;
    _expansion.value += delta;
  }

  void _onDragEnd(DragEndDetails details) {
    _isDragging = false;
    _dragSpeed = 0;
    final double pixels = details.primaryVelocity ?? 0;
    if (_expansion.value == 0) {
      // Pushing the mini bar further down stops the music
      if (pixels > 300) _audioHandler.stop();
      return;
    }
    if (_expansion.value == 1) return;
    final double speed = -pixels / _metrics.mini.top;
    final double target = speed.abs() > 0.6
        ? (speed > 0 ? 1 : 0)
        : (_expansion.value > 0.5 ? 1 : 0);
    _settle(target, speed: speed);
  }

  double _speed() => _isDragging
      ? _dragSpeed
      : (_expansion.isAnimating ? _expansion.velocity : 0);

  void _onHorizontalDragEnd(DragEndDetails details) {
    final double velocity = details.primaryVelocity ?? 0;
    if (velocity < -100) _audioHandler.skipToNext();
    if (velocity > 100) _audioHandler.skipToPrevious();
  }

  // ---- Layout ----

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: playerBarState,
      builder: (context, child) =>
          playerBarState.state ? child! : const SizedBox.shrink(),
      child: LayoutBuilder(builder: _buildPlayer),
    );
  }

  Widget _buildPlayer(BuildContext context, BoxConstraints constraints) {
    // viewPadding: does not change when the keyboard opens
    _metrics = PlayerMetrics.of(
      constraints.biggest,
      MediaQuery.viewPaddingOf(context),
    );
    _clock.miniBarPixels =
        _metrics.mini.width * MediaQuery.devicePixelRatioOf(context);

    final LiquidColors to = _to ?? LiquidColors.plain;

    return PlayerColors(
      colors: to,
      child: Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: IconTheme.merge(
          data: const IconThemeData(color: Colors.white),
          // The layout is tight: very large text would not fit
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Stack(
              children: [
                _buildScrim(),
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: LiquidPainter(
                          expansion: _expansion,
                          clock: _clock,
                          metrics: _metrics,
                          tint: _tint,
                          from: _from ?? to,
                          to: to,
                          speed: _speed,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_isFullBuilt) Positioned.fill(child: _buildFullScreen()),
                _buildMiniBar(),
                _buildCover(),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildScrim() => Positioned.fill(
        child: IgnorePointer(
          child: FadeTransition(
            opacity: _expansion.drive(Tween<double>(begin: 0, end: 0.6)),
            child: const ColoredBox(color: Color(0xFF060818)),
          ),
        ),
      );

  /// Cover that travels from the bar to its place in full screen, where the
  /// swipeable one takes over.
  Widget _buildCover() {
    final Rect cover = _metrics.cover;
    return Positioned(
      left: 0,
      top: 0,
      width: cover.width,
      height: cover.height,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _expansion,
          child: StreamBuilder<MediaItem?>(
            stream: _audioHandler.mediaItem,
            builder: (context, _) => PlayerCover(
              _audioHandler.mediaItem.value,
              size: cover.width,
              onShown: () => _updateColors(_audioHandler.mediaItem.value),
            ),
          ),
          builder: (context, child) {
            final double t = _expansion.value;
            final Rect place = Rect.lerp(_metrics.miniCover, cover, t)!;
            final double scale = place.width / cover.width;
            final double radius = 13 + (PlayerCover.radius - 13) * t;
            return Offstage(
              offstage: t == 1 && _isFullBuilt,
              child: Transform.translate(
                offset: place.topLeft,
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.topLeft,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius / scale),
                    child: child,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildMiniBar() {
    return Positioned.fromRect(
      rect: _metrics.mini,
      child: AnimatedBuilder(
        animation: _expansion,
        builder: (context, child) => IgnorePointer(
          ignoring: _expansion.value > 0.2,
          child: Transform.translate(
            offset: Offset(0, -_metrics.mini.top * _expansion.value),
            child: child,
          ),
        ),
        child: FadeTransition(
          opacity: _expansion.drive(
            Tween<double>(begin: 1, end: 0)
                .chain(CurveTween(curve: const Interval(0, 0.2))),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _settle(1),
            onVerticalDragStart: _onDragStart,
            onVerticalDragUpdate: _onDragUpdate,
            onVerticalDragEnd: _onDragEnd,
            onHorizontalDragEnd: _onHorizontalDragEnd,
            child: const _MiniBarContent(),
          ),
        ),
      ),
    );
  }

  Widget _buildFullScreen() {
    final double travel = _metrics.mini.top;
    // The controls follow the bottom edge of the cover while it grows
    final double coverTravel = _metrics.isLandscape
        ? travel
        : _metrics.miniCover.bottom - _metrics.cover.bottom;

    final Widget topBar = _Follower(
      expansion: _expansion,
      distance: travel,
      // Once the cover has passed under it
      fade: const Interval(0.68, 1, curve: Curves.easeInOut),
      child: PlayerTopBar(onClose: () => _settle(0)),
    );
    final Widget controls = _Follower(
      expansion: _expansion,
      distance: coverTravel,
      fade: const Interval(0.3, 0.85, curve: Curves.easeInOut),
      child: PlayerControls(clock: _clock),
    );
    final Widget cover = SizedBox.fromSize(
      size: _metrics.cover.size,
      child: AnimatedBuilder(
        animation: _expansion,
        builder: (context, child) => Visibility.maintain(
          visible: _expansion.value == 1,
          child: child!,
        ),
        child: BigAlbumArt(expansion: _expansion),
      ),
    );

    return AnimatedBuilder(
      animation: _expansion,
      builder: (context, child) {
        final double t = _expansion.value;
        return IgnorePointer(
          ignoring: t < 0.6,
          child: TickerMode(
            enabled: t > 0,
            child: Offstage(offstage: t == 0, child: child),
          ),
        );
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: _onDragStart,
          onVerticalDragUpdate: _onDragUpdate,
          onVerticalDragEnd: _onDragEnd,
          child: ClipRRect(
            clipper: PlayerClipper(_expansion, _metrics),
            child: Stack(
              children: [
                if (settings.blurPlayerBackground)
                  const Positioned.fill(child: _BlurredCover()),
                Positioned.fromRect(rect: _metrics.cover, child: cover),
                _metrics.isLandscape
                    ? _landscape(topBar, controls)
                    : _portrait(topBar, controls),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _portrait(Widget topBar, Widget controls) {
    final EdgeInsets padding = MediaQuery.viewPaddingOf(context);
    return Stack(
      children: [
        Positioned(
          left: 14,
          right: 14,
          top: padding.top + 8,
          height: PlayerMetrics.topBarHeight,
          child: topBar,
        ),
        Positioned(
          left: PlayerMetrics.margin - PlayerControls.sideMargin,
          right: PlayerMetrics.margin - PlayerControls.sideMargin,
          top: _metrics.cover.bottom + 22,
          bottom: padding.bottom + 16,
          child: controls,
        ),
      ],
    );
  }

  Widget _landscape(Widget topBar, Widget controls) {
    final EdgeInsets padding = MediaQuery.viewPaddingOf(context);
    final double left = _metrics.cover.right + 40;
    final double right = padding.right + 28;
    return Stack(
      children: [
        Positioned(
          left: left - 10,
          right: right - 10,
          top: padding.top + 12,
          height: PlayerMetrics.topBarHeight,
          child: topBar,
        ),
        Positioned(
          left: left - PlayerControls.sideMargin,
          right: right - PlayerControls.sideMargin,
          top: padding.top + 12 + PlayerMetrics.topBarHeight,
          bottom: padding.bottom + 12,
          child: controls,
        ),
      ],
    );
  }
}

/// Moves with an edge of the player while it opens, and fades in on the way.
class _Follower extends StatelessWidget {
  const _Follower({
    required this.expansion,
    required this.distance,
    required this.fade,
    required this.child,
  });

  final Animation<double> expansion;
  final double distance;
  final Interval fade;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: expansion,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, distance * (1 - expansion.value)),
          child: child,
        ),
        child: FadeTransition(
          opacity: expansion.drive(CurveTween(curve: fade)),
          child: RepaintBoundary(child: child),
        ),
      );
}

class _MiniBarContent extends StatelessWidget {
  const _MiniBarContent();

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return Row(
      children: [
        const SizedBox(width: 66), // The cover, drawn above
        Expanded(
          child: StreamBuilder<MediaItem?>(
            stream: audioHandler.mediaItem,
            builder: (context, _) {
              final MediaItem? item = audioHandler.mediaItem.value;
              return Semantics(
                button: true,
                label: 'Open the player'.i18n,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ScrollingText(
                      item?.displayTitle ?? item?.title ?? '',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      item?.displaySubtitle ?? item?.artist ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: PlayerColors.of(context).soft,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const PlayPauseButton(24),
        const PrevNextButton(24),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _BlurredCover extends StatelessWidget {
  const _BlurredCover();

  @override
  Widget build(BuildContext context) {
    final AudioPlayerHandler audioHandler = GetIt.I<AudioPlayerHandler>();
    return RepaintBoundary(
      child: StreamBuilder<MediaItem?>(
        stream: audioHandler.mediaItem,
        builder: (context, _) {
          final String url =
              PlayerCover.thumbnailOf(audioHandler.mediaItem.value);
          // Blurred anyway: a tiny image is enough, and much faster to filter
          return ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Image(
              // Rather nothing than the cover of the former track
              key: ValueKey(url),
              image: ResizeImage(imagesDatabase.getProvider(url), width: 64),
              fit: BoxFit.cover,
              opacity: const AlwaysStoppedAnimation(0.5),
              frameBuilder: (context, child, frame, isImmediate) => isImmediate
                  ? child
                  : AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: const Duration(milliseconds: 300),
                      child: child,
                    ),
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox.shrink(),
            ),
          );
        },
      ),
    );
  }
}
