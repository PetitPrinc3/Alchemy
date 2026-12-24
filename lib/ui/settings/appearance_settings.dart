import 'dart:math';

import 'package:flutter/material.dart';

import '../../main.dart';
import '../../settings.dart';
import '../../fonts/line_icons.dart';
import '../../translations.i18n.dart';
import '../components.dart';
import '../elements.dart';
import '../theme.dart';

String themeName(Themes theme) => switch (theme) {
      Themes.Alchemy => 'Alchemy',
      Themes.Light => 'Light'.i18n,
      Themes.Black => 'Black (AMOLED)'.i18n,
      Themes.Plum => 'Plum'.i18n,
      Themes.Graphite => 'Graphite'.i18n,
    };

/// The theme is applied at once: the sheet itself shows it.
Future<void> chooseTheme(BuildContext context) => showAlchemySheet<void>(
      context,
      title: 'Theme'.i18n,
      children: (context) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final Themes theme in Themes.values)
                _ThemeTile(
                  theme,
                  onTap: () {
                    settings.theme = theme;
                    settings.save();
                    updateTheme();
                    Navigator.of(context).pop();
                  },
                ),
            ],
          ),
        ),
      ],
    );

class _ThemeTile extends StatelessWidget {
  final Themes theme;
  final VoidCallback onTap;
  const _ThemeTile(this.theme, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    final ThemeData data = settings.themeDataFor(theme);
    final AlchemyPalette palette = AlchemyPalette.of(context);
    final bool isSelected = settings.theme == theme;
    return Semantics(
      selected: isSelected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: SizedBox(
            width: 92,
            child: Column(
              children: [
                Container(
                  width: 76,
                  height: 76,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2.5,
                      color: isSelected
                          ? Theme.of(context).primaryColor
                          : palette.raised,
                    ),
                  ),
                  child: ClipOval(
                    child: CustomPaint(
                      painter: _FlaskPainter(
                        glass: data.scaffoldBackgroundColor,
                        liquid: data.primaryColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  themeName(theme),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Background of a theme, half filled with its color.
class _FlaskPainter extends CustomPainter {
  final Color glass;
  final Color liquid;
  const _FlaskPainter({required this.glass, required this.liquid});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = glass);
    final Path path = Path()..moveTo(0, size.height);
    for (double x = 0; x <= size.width; x += 2) {
      path.lineTo(
          x, size.height * 0.56 + sin(x / size.width * 2 * pi) * 4.5);
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = liquid);
  }

  @override
  bool shouldRepaint(_FlaskPainter old) =>
      old.glass != glass || old.liquid != liquid;
}

/// Colors of the liquid. The first ones are those of the app.
const List<Color> _colors = [
  AlchemyColors.liquid,
  Color(0xFF7C8CFF),
  Color(0xFFA974FF),
  Color(0xFFE56BD8),
  Color(0xFFFF6B8B),
  Color(0xFFFF8A5B),
  Color(0xFFF2B33D),
  Color(0xFFB8D048),
  Color(0xFF5ED27E),
  Color(0xFF3ED2B4),
  Color(0xFF45C8E8),
  Color(0xFFA9B4CF),
  // Older ones
  Color(0xFFFF3386),
  Color(0xFFA238FF),
  Color(0xFF1ED760),
];

Future<void> chooseColor(BuildContext context) => showAlchemySheet<void>(
      context,
      title: 'Primary color'.i18n,
      children: (context) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 14,
            children: [
              for (final Color color in _colors)
                _ColorDot(
                  color,
                  onTap: () {
                    settings.primaryColor = color;
                    settings.save();
                    updateTheme();
                    Navigator.of(context).pop();
                  },
                ),
            ],
          ),
        ),
      ],
    );

class _ColorDot extends StatelessWidget {
  final Color color;
  final VoidCallback onTap;
  const _ColorDot(this.color, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bool isSelected =
        settings.primaryColor.toARGB32() == color.toARGB32();
    return InkResponse(
      onTap: onTap,
      radius: 34,
      child: Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: isSelected
            ? Icon(
                LineIcons.check,
                color: ThemeData.estimateBrightnessForColor(color) ==
                        Brightness.light
                    ? AlchemyColors.night
                    : Colors.white,
                semanticLabel: 'Selected color'.i18n,
              )
            : null,
      ),
    );
  }
}

class FontScreen extends StatefulWidget {
  const FontScreen({super.key});

  @override
  State<FontScreen> createState() => _FontScreenState();
}

class _FontScreenState extends State<FontScreen> {
  final TextEditingController _filter = TextEditingController();
  late final List<String> _fonts = settings.fonts;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _choose(String font) async {
    setState(() => settings.font = font);
    await settings.save();
    updateTheme();
  }

  @override
  Widget build(BuildContext context) {
    final String filter = _filter.text.trim().toLowerCase();
    final List<String> shown =
        _fonts.where((f) => f.toLowerCase().contains(filter)).toList();
    return Scaffold(
      appBar: FreezerAppBar('Font'.i18n),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SearchField(
            controller: _filter,
            hint: 'Search'.i18n,
            onChanged: (_) => setState(() {}),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 8),
            child: Text(
              'The app is drawn for its own font: others may cut some texts. The first use of a font needs a connection.'
                  .i18n,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: AlchemyPalette.of(context).secondaryText,
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length + 1,
              itemBuilder: (context, i) => i == shown.length
                  ? const MiniBarSpace()
                  : GroupRow(
                      title: shown[i] == Settings.defaultFont ? 'Alchemy' : shown[i],
                      onTap: () => _choose(shown[i]),
                      trailing: Icon(
                        LineIcons.check,
                        color: shown[i] == settings.font
                            ? Theme.of(context).primaryColor
                            : Colors.transparent,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
