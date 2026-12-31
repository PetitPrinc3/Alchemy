import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

/// A title on one line. A bit smaller if that is enough for it to fit. If not, it
/// goes by once in a while, for its end to be read too.
class ScrollingText extends StatefulWidget {
  const ScrollingText(
    this.text, {
    required this.style,
    this.smallest,
    super.key,
  });

  final String text;
  final TextStyle style;

  /// The size not to go under
  final double? smallest;

  @override
  State<ScrollingText> createState() => _ScrollingTextState();
}

class _ScrollingTextState extends State<ScrollingText>
    with SingleTickerProviderStateMixin {
  /// Slow enough to be read, in pixels per second
  static const double _speed = 34;
  static const double _before = 2.5;
  static const double _after = 1.6;
  static const double _back = 0.5;

  /// Then it rests: nobody reads it any more
  static const int _times = 3;

  /// Of the fade at the edges
  static const double _edge = 14;

  late final AnimationController _controller = AnimationController(vsync: this)
    ..addStatusListener(_onEnd);
  int _done = 0;
  double _distance = 0;

  double get _seconds => _before + _distance / _speed + _after + _back;

  void _onEnd(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _controller.value = 0;
    if (++_done < _times) _controller.forward();
  }

  @override
  void didUpdateWidget(ScrollingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Measured again by the next build
    if (oldWidget.text != widget.text) _move(0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// How far it has to go for its end to be seen, 0 to stay there.
  void _move(double distance) {
    if (distance == _distance) return;
    _distance = distance;
    _done = 0;
    _controller
      ..stop()
      ..value = 0;
    if (distance <= 0) return;
    _controller
      ..duration = Duration(milliseconds: (_seconds * 1000).round())
      ..forward();
  }

  double _offsetAt(double value) {
    final double time = value * _seconds - _before;
    if (time <= 0) return 0;
    final double travel = _distance / _speed;
    if (time <= travel) return time * _speed;
    final double back = (time - travel - _after) / _back;
    return _distance *
        (1 - Curves.easeInOut.transform(back.clamp(0, 1).toDouble()));
  }

  double _widthOf(TextStyle style) {
    final TextPainter painter = TextPainter(
      text: TextSpan(
        text: widget.text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final double width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final double room = constraints.maxWidth;
          TextStyle style = widget.style;
          double width = _widthOf(style);
          while (width > room &&
              widget.smallest != null &&
              style.fontSize! - 1 >= widget.smallest!) {
            style = style.copyWith(fontSize: style.fontSize! - 1);
            width = _widthOf(style);
          }
          final bool isStill =
              width <= room || MediaQuery.disableAnimationsOf(context);
          final double distance = isStill ? 0 : width - room + _edge;
          if (distance != _distance) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _move(distance);
            });
          }
          final Widget text = Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: isStill ? TextOverflow.ellipsis : TextOverflow.visible,
            style: style,
          );
          if (isStill) return text;
          return AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final double offset = _offsetAt(_controller.value);
              final double fade = _edge / room;
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  colors: const [
                    Color(0x00000000),
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: [
                    0,
                    fade * (offset / _edge).clamp(0, 1),
                    1 - fade * ((_distance - offset) / _edge).clamp(0, 1),
                    1,
                  ],
                ).createShader(bounds),
                child: ClipRect(
                  child: Transform.translate(
                    offset: Offset(-offset, 0),
                    child: child,
                  ),
                ),
              );
            },
            // Painted once, then only moved
            child: SizedBox(
              width: room,
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                maxWidth: double.infinity,
                fit: OverflowBoxFit.deferToChild,
                child: RepaintBoundary(child: text),
              ),
            ),
          );
        },
      );
}
