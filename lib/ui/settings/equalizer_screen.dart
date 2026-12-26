import 'dart:math';

import 'package:alchemy_surfaces/sound.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../fonts/line_icons.dart';
import '../../service/equalizer.dart';
import '../../service/sound.dart';
import '../../settings.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../theme.dart';

String curveName(SoundCurve? curve) => switch (curve) {
      SoundCurve.flat => 'Flat'.i18n,
      SoundCurve.bass => 'Bass'.i18n,
      SoundCurve.treble => 'Treble'.i18n,
      SoundCurve.voice => 'Voice'.i18n,
      SoundCurve.rock => 'Rock',
      SoundCurve.electro => 'Electro'.i18n,
      SoundCurve.acoustic => 'Acoustic'.i18n,
      SoundCurve.quiet => 'Low volume'.i18n,
      null => 'My curve'.i18n,
    };

/// The sound as a surface to shape with a finger.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  late final Future<EqualizerBands?> _bands = equalizer.bands;

  void _choose(EqualizerChoice choice) {
    setState(() => equalizer.choose(choice));
  }

  void _set(EqualizerBands bands, int band, double gain) {
    final EqualizerChoice choice = settings.equalizer;
    final List<double> gains = choice.gainsAt(bands.centers);
    if (choice.isOn && gains[band] == gain) return;
    gains[band] = gain;
    HapticFeedback.selectionClick();
    _choose(choice.copyWith(
      isOn: true,
      curve: () => null,
      own: Map.fromIterables(bands.centers, gains),
    ));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<EqualizerBands?>(
        future: _bands,
        builder: (context, snapshot) {
          final EqualizerBands? bands = snapshot.data;
          final EqualizerChoice choice = settings.equalizer;
          return AlchemyPage(
            title: 'Equalizer'.i18n,
            children: [
              if (bands != null) ...[
                Group(
                  children: [
                    SwitchRow(
                      icon: LineIcons.equalizer,
                      title: 'Equalizer'.i18n,
                      value: choice.isOn,
                      onChanged: (isOn) {
                        _choose(choice.copyWith(isOn: isOn));
                        settings.save();
                      },
                    ),
                  ],
                ),
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(pageMargin, 14, pageMargin, 18),
                  child: EqualizerCurve(
                    bands: bands,
                    gains: choice.gainsAt(bands.centers),
                    isOn: choice.isOn,
                    onChanged: (band, gain) => _set(bands, band, gain),
                    onChangeEnd: settings.save,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: pageMargin),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final SoundCurve? curve in [
                        ...SoundCurve.values,
                        // Kept while another one is tried
                        if (choice.own.isNotEmpty) null,
                      ])
                        ChoicePill(
                          curveName(curve),
                          isSelected: choice.isOn && curve == choice.curve,
                          onTap: () {
                            _choose(choice.copyWith(
                                isOn: true, curve: () => curve));
                            settings.save();
                          },
                        ),
                    ],
                  ),
                ),
              ] else if (snapshot.connectionState == ConnectionState.done)
                StatusView(
                  icon: LineIcons.equalizer,
                  title: 'No equalizer here'.i18n,
                  message:
                      'This phone does not let apps change the sound. It may have its own equalizer, in the settings of Android.'
                          .i18n,
                ),
            ],
          );
        },
      );
}

/// One handle for each band, on a curve.
class EqualizerCurve extends StatefulWidget {
  final EqualizerBands bands;
  final List<double> gains;
  final bool isOn;
  final void Function(int band, double gain) onChanged;
  final VoidCallback onChangeEnd;

  const EqualizerCurve({
    required this.bands,
    required this.gains,
    required this.isOn,
    required this.onChanged,
    required this.onChangeEnd,
    super.key,
  });

  static const double _height = 250;

  @override
  State<EqualizerCurve> createState() => _EqualizerCurveState();
}

class _EqualizerCurveState extends State<EqualizerCurve> {
  /// The one under the finger
  int? _held;

  /// More than this is only noise, even on the phones that allow it
  double get _most =>
      min(12, min(widget.bands.highest, -widget.bands.lowest));

  int _bandAt(double x, double width) =>
      (x / width * widget.gains.length).floor().clamp(0, widget.gains.length - 1);

  void _move(double y) {
    final int? band = _held;
    if (band == null) return;
    const double room = EqualizerCurve._height - _CurvePainter.margin * 2;
    final double way = 1 - (y - _CurvePainter.margin) / room * 2;
    widget.onChanged(
        band, (way * _most).clamp(-_most, _most).roundToDouble());
  }

  void _release() {
    if (_held == null) return;
    setState(() => _held = null);
    widget.onChangeEnd();
  }

  void _nudge(int band, int step) {
    widget.onChanged(band, (widget.gains[band] + step).clamp(-_most, _most));
    widget.onChangeEnd();
  }

  static String _gain(double gain) =>
      '${gain > 0 ? '+' : gain < 0 ? '−' : ''}${gain.abs().round()} dB';

  static String _hertz(double hertz) => hertz < 1000
      ? '${hertz.round()} Hz'
      : '${formatNumber(hertz / 1000)} kHz';

  @override
  Widget build(BuildContext context) {
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final TextStyle label = TextStyle(
      fontSize: 12.5,
      color: palette.secondaryText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: EqualizerCurve._height,
            child: LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragDown: (details) => setState(() => _held =
                    _bandAt(details.localPosition.dx, constraints.maxWidth)),
                onVerticalDragUpdate: (details) =>
                    _move(details.localPosition.dy),
                onVerticalDragEnd: (_) => _release(),
                onVerticalDragCancel: () => setState(() => _held = null),
                onTapUp: (details) {
                  setState(() => _held = _bandAt(
                      details.localPosition.dx, constraints.maxWidth));
                  _move(details.localPosition.dy);
                  _release();
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    TweenAnimationBuilder<_Gains>(
                      tween: _GainsTween(end: _Gains(widget.gains)),
                      // Under the finger, it does not lag behind it
                      duration: _held == null
                          ? const Duration(milliseconds: 260)
                          : Duration.zero,
                      curve: Curves.easeOutCubic,
                      builder: (context, gains, _) => CustomPaint(
                        painter: _CurvePainter(
                          gains: gains.values,
                          most: _most,
                          held: _held,
                          liquid: widget.isOn
                              ? Theme.of(context).primaryColor
                              : palette.secondaryText,
                          line: palette.line,
                          knob: widget.isOn
                              ? palette.text
                              : palette.secondaryText,
                          surface: palette.surface,
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (int i = 0; i < widget.gains.length; i++)
                          Expanded(
                            child: Semantics(
                              slider: true,
                              label: _hertz(widget.bands.centers[i]),
                              value: _gain(widget.gains[i]),
                              increasedValue: _gain(
                                  min(widget.gains[i] + 1, _most)),
                              decreasedValue: _gain(
                                  max(widget.gains[i] - 1, -_most)),
                              onIncrease: () => _nudge(i, 1),
                              onDecrease: () => _nudge(i, -1),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  for (int i = 0; i < widget.gains.length; i++)
                    Expanded(
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _gain(widget.gains[i]),
                              maxLines: 1,
                              style: label.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: widget.isOn ? palette.text : null,
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(_hertz(widget.bands.centers[i]),
                                maxLines: 1, style: label),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Values that move together from one curve to another.
@immutable
class _Gains {
  const _Gains(this.values);
  final List<double> values;
}

class _GainsTween extends Tween<_Gains> {
  _GainsTween({super.end});

  @override
  _Gains lerp(double t) {
    final List<double> from = begin!.values;
    final List<double> to = end!.values;
    return _Gains([
      for (int i = 0; i < to.length; i++) from[i] + (to[i] - from[i]) * t,
    ]);
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.gains,
    required this.most,
    required this.held,
    required this.liquid,
    required this.line,
    required this.knob,
    required this.surface,
  });

  final List<double> gains;
  final double most;
  final int? held;
  final Color liquid;
  final Color line;
  final Color knob;
  final Color surface;

  /// Above the highest point and under the lowest one
  static const double margin = 26;

  @override
  void paint(Canvas canvas, Size size) {
    double heightOf(double gain) =>
        margin + (size.height - margin * 2) * (1 - gain / most) / 2;
    final double band = size.width / gains.length;
    final List<Offset> points = [
      for (int i = 0; i < gains.length; i++)
        Offset(band * (i + 0.5), heightOf(gains[i])),
    ];

    final Path curve = Path()..moveTo(0, points.first.dy);
    curve.lineTo(points.first.dx - band * 0.25, points.first.dy);
    Offset from = Offset(points.first.dx - band * 0.25, points.first.dy);
    void to(Offset next) {
      // Flat at each handle: the highest point of the curve is the one held
      final double half = (next.dx - from.dx) / 2;
      curve.cubicTo(from.dx + half, from.dy, next.dx - half, next.dy, next.dx,
          next.dy);
      from = next;
    }

    points.forEach(to);
    curve.lineTo(size.width, points.last.dy);

    final Path liquidPath = Path.from(curve)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      liquidPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            liquid.withValues(alpha: 0.42),
            liquid.withValues(alpha: 0),
          ],
        ).createShader(Offset.zero & size),
    );

    // Where nothing is changed
    final Paint thin = Paint()
      ..color = line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, heightOf(0)), Offset(size.width, heightOf(0)),
        thin);
    for (final Offset point in points) {
      canvas.drawLine(Offset(point.dx, margin),
          Offset(point.dx, size.height - margin), thin);
    }

    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = liquid,
    );
    for (int i = 0; i < points.length; i++) {
      final double radius = i == held ? 14 : 10;
      canvas.drawCircle(points[i], radius + 3, Paint()..color = surface);
      canvas.drawCircle(points[i], radius, Paint()..color = knob);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.gains != gains ||
      old.held != held ||
      old.liquid != liquid ||
      old.knob != knob ||
      old.most != most;
}
