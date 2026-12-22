import 'package:flutter/material.dart';

/// The identity of Alchemy: a night sky, the liquid of the flask, and gold for
/// what you love.
abstract final class AlchemyColors {
  static const Color night = Color(0xFF0C1030);
  static const Color liquid = Color(0xFF3BB2F6);
  static const Color gold = Color(0xFFFFC44D);
  static const Color onGold = Color(0xFF2E1C00);
}

/// Display face, for screen and section titles only. Everything else inherits
/// the body font, which the user can change in the settings.
TextStyle displayStyle(
  double size, {
  Color? color,
  FontWeight weight = FontWeight.w600,
}) =>
    TextStyle(
      fontFamily: 'Unbounded',
      fontWeight: weight,
      fontSize: size,
      height: 1.28,
      // This face is wide with little room around its letters: at the size of a
      // title, on a phone, they touch each other without it
      letterSpacing: size * 0.022,
      wordSpacing: size * 0.06,
      color: color,
    );

/// Colors that make one theme different from another.
@immutable
class AlchemyPalette extends ThemeExtension<AlchemyPalette> {
  const AlchemyPalette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.raised,
    required this.text,
    required this.secondaryText,
  });

  final Brightness brightness;
  final Color background;

  /// Cards, fields and chips
  final Color surface;

  /// What sits on a surface: selected chips, avatars...
  final Color raised;
  final Color text;
  final Color secondaryText;

  /// Shortcuts: many side by side, a bit quieter than a card
  Color get tile => Color.lerp(background, surface, 0.75)!;

  /// Between two rows of a card
  Color get line => Color.lerp(raised, secondaryText, 0.07)!;

  /// A switch that is off
  Color get track => Color.lerp(raised, secondaryText, 0.3)!;

  static const AlchemyPalette alchemy = AlchemyPalette(
    brightness: Brightness.dark,
    background: AlchemyColors.night,
    surface: Color(0xFF1B2150),
    raised: Color(0xFF232A5E),
    text: Color(0xFFF2F5FF),
    secondaryText: Color(0xFFA9B2DA),
  );
  static const AlchemyPalette deezer = AlchemyPalette(
    brightness: Brightness.dark,
    background: Color(0xFF0F0D13),
    surface: Color(0xFF1D1924),
    raised: Color(0xFF2B2635),
    text: Color(0xFFF7F4FB),
    secondaryText: Color(0xFFB3ACBE),
  );
  static const AlchemyPalette spotify = AlchemyPalette(
    brightness: Brightness.dark,
    background: Color(0xFF1B1B1E),
    surface: Color(0xFF28282D),
    raised: Color(0xFF37373E),
    text: Color(0xFFF6F6F7),
    secondaryText: Color(0xFFB4B4BA),
  );
  static const AlchemyPalette black = AlchemyPalette(
    brightness: Brightness.dark,
    background: Color(0xFF000000),
    surface: Color(0xFF161618),
    raised: Color(0xFF252529),
    text: Color(0xFFF6F6F7),
    secondaryText: Color(0xFFABABB2),
  );
  static const AlchemyPalette light = AlchemyPalette(
    brightness: Brightness.light,
    background: Color(0xFFF6F7FC),
    surface: Color(0xFFE6EAF6),
    raised: Color(0xFFD5DBEE),
    text: Color(0xFF0C1030),
    secondaryText: Color(0xFF545C82),
  );

  /// The palette of the current theme. Falls back on the default one inside a
  /// widget that sets its own `ThemeData`.
  static AlchemyPalette of(BuildContext context) =>
      Theme.of(context).extension<AlchemyPalette>() ?? alchemy;

  @override
  AlchemyPalette copyWith({
    Brightness? brightness,
    Color? background,
    Color? surface,
    Color? raised,
    Color? text,
    Color? secondaryText,
  }) =>
      AlchemyPalette(
        brightness: brightness ?? this.brightness,
        background: background ?? this.background,
        surface: surface ?? this.surface,
        raised: raised ?? this.raised,
        text: text ?? this.text,
        secondaryText: secondaryText ?? this.secondaryText,
      );

  @override
  AlchemyPalette lerp(ThemeExtension<AlchemyPalette>? other, double t) {
    if (other is! AlchemyPalette) return this;
    return AlchemyPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      text: Color.lerp(text, other.text, t)!,
      secondaryText: Color.lerp(secondaryText, other.secondaryText, t)!,
    );
  }
}

/// Builds the Material theme of a palette. Every theme goes through here: a
/// change to a component applies to all of them.
ThemeData buildAlchemyTheme(
  AlchemyPalette palette, {
  required Color primaryColor,
  TextTheme? textTheme,
  String? fontFamily,
}) {
  final bool isDark = palette.brightness == Brightness.dark;

  // The user picks the primary color: keep the text on top of it readable
  final Color onPrimary =
      ThemeData.estimateBrightnessForColor(primaryColor) == Brightness.dark
          ? Colors.white
          : AlchemyColors.night;

  final WidgetStateProperty<Color?> selectedColor =
      WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.disabled)) return null;
    return states.contains(WidgetState.selected) ? primaryColor : null;
  });

  final Color error =
      isDark ? const Color(0xFFFF8A8A) : const Color(0xFFC62838);

  OutlineInputBorder field(BorderSide side) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: side,
      );

  return ThemeData(
    useMaterial3: false,
    brightness: palette.brightness,
    textTheme: textTheme?.apply(
      bodyColor: palette.text,
      displayColor: palette.text,
    ),
    fontFamily: fontFamily,
    extensions: [palette],
    primaryColor: primaryColor,
    highlightColor: Colors.transparent,
    unselectedWidgetColor: palette.secondaryText,
    scaffoldBackgroundColor: palette.background,
    canvasColor: palette.background,
    cardColor: palette.surface,
    hintColor: palette.secondaryText,
    dividerColor: palette.raised,
    colorScheme: (isDark ? const ColorScheme.dark() : const ColorScheme.light())
        .copyWith(
      primary: primaryColor,
      onPrimary: onPrimary,
      secondary: primaryColor,
      onSecondary: onPrimary,
      surface: palette.background,
      onSurface: palette.text,
      error: error,
    ),
    // Same motion as recent Android versions, instead of the older zoom
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(
          backgroundColor: palette.background,
        ),
      },
    ),
    listTileTheme: ListTileThemeData(
      iconColor: palette.text,
      textColor: palette.text,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: palette.text,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        color: palette.secondaryText,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.surface,
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 15,
        color: palette.text,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: TextStyle(color: palette.text),
    ),
    inputDecorationTheme: InputDecorationTheme(
      hintStyle: TextStyle(color: palette.secondaryText),
      labelStyle: TextStyle(color: palette.secondaryText),
      prefixIconColor: palette.secondaryText,
      suffixIconColor: palette.secondaryText,
      filled: true,
      fillColor: palette.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: field(BorderSide.none),
      enabledBorder: field(BorderSide.none),
      focusedBorder: field(BorderSide(color: primaryColor, width: 1.5)),
      errorBorder: field(BorderSide(color: error, width: 1.5)),
      focusedErrorBorder: field(BorderSide(color: error, width: 1.5)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(palette.text),
        side: WidgetStatePropertyAll(BorderSide(color: palette.raised)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(foregroundColor: WidgetStatePropertyAll(palette.text)),
    ),
    checkboxTheme: CheckboxThemeData(fillColor: selectedColor),
    radioTheme: RadioThemeData(fillColor: selectedColor),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? onPrimary : palette.text),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? primaryColor : palette.track),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: primaryColor,
      inactiveTrackColor: palette.raised,
      thumbColor: primaryColor,
      overlayColor: primaryColor.withAlpha(40),
      trackHeight: 3,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: primaryColor),
    bottomAppBarTheme: BottomAppBarThemeData(color: palette.background),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      type: BottomNavigationBarType.fixed,
      elevation: 0,
      backgroundColor: palette.background,
      selectedItemColor: primaryColor,
      unselectedItemColor: palette.secondaryText,
      selectedLabelStyle:
          const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      unselectedLabelStyle:
          const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.surface,
      modalBackgroundColor: palette.surface,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: displayStyle(17, color: palette.text),
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 15,
        height: 1.4,
        color: palette.text,
      ),
    ),
  );
}
