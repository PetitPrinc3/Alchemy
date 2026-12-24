import 'package:flutter/material.dart';

import '../api/made_lists.dart';
import '../fonts/line_icons.dart';
import 'components.dart';
import 'theme.dart';

/// Cover of a playlist that Alchemy makes: a color and a sign, or a year.
class MadeCover extends StatelessWidget {
  final String id;
  final double size;
  final double? radius;
  const MadeCover(this.id, {required this.size, this.radius, super.key});

  @override
  Widget build(BuildContext context) {
    final int? year = MadeLists.yearOf(id);
    final (Color color, Color sign, IconData icon) = switch (id) {
      MadeLists.discoveries => (
        const Color(0xFF6FD6D2),
        const Color(0xFF0B3A3C),
        LineIcons.compass,
      ),
      MadeLists.forgotten => (
        const Color(0xFFFF9F7C),
        const Color(0xFF4E1A0B),
        LineIcons.arrow_time,
      ),
      _ => (const Color(0xFFB9A5F5), const Color(0xFF241552), LineIcons.rocket),
    };
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius ?? Cover.radiusFor(size)),
      ),
      child: year == null
          ? Icon(icon, size: size * 0.44, color: sign)
          : Text(
              '$year',
              textScaler: TextScaler.noScaling,
              style: displayStyle(size * 0.22, color: sign),
            ),
    );
  }
}
