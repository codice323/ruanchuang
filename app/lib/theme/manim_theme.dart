import 'package:material_ui/material_ui.dart';

/// Design tokens directly inspired by HarleyCoops/Math-To-Manim (`web/style.css`):
/// Deep observatory midnight navy, warm parchment ink, hairline borders,
/// editorial serif headings, and teal / gold / violet mathematical accents.
class ManimColors {
  ManimColors._();

  static const Color bg = Color(0xFF0B1322);
  static const Color stageCenter = Color(0xFF182C3B);
  static const Color surface = Color(0xFF0F192B);
  static const Color activeSurface = Color(0xFF14262F);
  static const Color activeBorder = Color(0xFF528277);
  static const Color line = Color(0xFF293447);
  static const Color gridMinor = Color(0xFF172336);
  static const Color gridAxis = Color(0xFF283850);

  static const Color ink = Color(0xFFF0EFE8);
  static const Color muted = Color(0xFFA4B0C3);

  static const Color teal = Color(0xFF75E4D4);
  static const Color gold = Color(0xFFF7CA77);
  static const Color violet = Color(0xFFB8A5ED);
  static const Color coral = Color(0xFFF28B82);
}

class ManimTheme {
  ManimTheme._();

  static const double radius = 4.0;

  static ThemeData buildDarkTheme() {
    const scheme = ColorScheme.dark(
      primary: ManimColors.teal,
      onPrimary: ManimColors.bg,
      secondary: ManimColors.gold,
      onSecondary: ManimColors.bg,
      tertiary: ManimColors.violet,
      surface: ManimColors.surface,
      onSurface: ManimColors.ink,
      outline: ManimColors.line,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: ManimColors.bg,
      dividerColor: ManimColors.line,
      appBarTheme: const AppBarTheme(
        backgroundColor: ManimColors.bg,
        foregroundColor: ManimColors.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: ManimColors.teal,
        inactiveTrackColor: ManimColors.line,
        thumbColor: ManimColors.teal,
        overlayColor: ManimColors.teal.withValues(alpha: 0.16),
        trackHeight: 2.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ManimColors.activeSurface,
          foregroundColor: ManimColors.ink,
          side: const BorderSide(color: ManimColors.activeBorder),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: ManimColors.gold,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ManimColors.bg,
        labelStyle: const TextStyle(color: ManimColors.muted, fontSize: 12.5),
        hintStyle: TextStyle(
          color: ManimColors.muted.withValues(alpha: 0.6),
          fontSize: 12.5,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: ManimColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: const BorderSide(color: ManimColors.gold, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: ManimColors.activeSurface,
        contentTextStyle: const TextStyle(color: ManimColors.ink, fontSize: 12.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: const BorderSide(color: ManimColors.activeBorder),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
