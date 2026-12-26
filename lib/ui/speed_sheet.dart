import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../fonts/line_icons.dart';
import '../service/audio_service.dart';
import '../service/sound.dart';
import '../settings.dart';
import '../translations.i18n.dart';
import 'components.dart';
import 'theme.dart';

/// "1.5×"
String speedName(double speed) => '${formatNumber(speed)}×';

/// Speed of the podcasts, heard as it is changed.
Future<void> chooseSpeed(BuildContext context) => showAlchemySheet<void>(
      context,
      title: 'Speed of the podcasts'.i18n,
      children: (context) => const [_SpeedChoice()],
    );

class _SpeedChoice extends StatefulWidget {
  const _SpeedChoice();

  @override
  State<_SpeedChoice> createState() => _SpeedChoiceState();
}

class _SpeedChoiceState extends State<_SpeedChoice> {
  static const List<double> _usual = [1, 1.2, 1.5, 1.8, 2];

  double get _speed => settings.podcastSpeed;

  void _set(double speed) {
    HapticFeedback.selectionClick();
    GetIt.I<AudioPlayerHandler>().setSpeed(speed);
    setState(() {});
  }

  Widget _step(IconData icon, String label, double step, bool isEnabled) =>
      CircleButton(
        icon: icon,
        label: label,
        color: AlchemyPalette.of(context).raised,
        iconColor:
            isEnabled ? null : AlchemyPalette.of(context).secondaryText,
        onPressed: isEnabled ? () => _set(_speed + step) : null,
      );

  @override
  Widget build(BuildContext context) => Column(
        children: [
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _step(LineIcons.minus, 'Slower'.i18n, -0.1,
                  _speed > slowestSpeed),
              SizedBox(
                width: 150,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(speedName(_speed), style: displayStyle(38)),
                ),
              ),
              _step(LineIcons.plus, 'Faster'.i18n, 0.1, _speed < fastestSpeed),
            ],
          ),
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final double speed in _usual)
                ChoicePill(
                  speedName(speed),
                  isSelected: speed == _speed,
                  onTap: () => _set(speed),
                  isOnSurface: true,
                ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      );
}
