import 'package:material_ui/material_ui.dart';

/// Safe Trek KG palette.
class StkColors {
  StkColors._();
  static const primary = Color(0xFF12372A);
  static const secondary = Color(0xFF2D6A4F);
  static const accent = Color(0xFF38BDF8);
  static const background = Color(0xFFF5F7F5);
  static const dark = Color(0xFF101820);
  static const success = Color(0xFF22C55E);
  static const warning = Color(0xFFF59E0B);
  static const emergency = Color(0xFFDC2626);

  /// Risk levels from the backend risk engine.
  static Color risk(String? level) => switch (level) {
        'low' => success,
        'moderate' => const Color(0xFFEAB308),
        'high' => const Color(0xFFF97316),
        'not_recommended' => emergency,
        _ => Colors.grey,
      };

  static Color difficulty(String d) => switch (d) {
        'easy' => success,
        'medium' => warning,
        'hard' => emergency,
        _ => Colors.grey,
      };
}

class AppTheme {
  AppTheme._();

  static ThemeData light({bool highContrast = false}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: StkColors.primary,
      brightness: Brightness.light,
      primary: StkColors.primary,
      secondary: StkColors.secondary,
      tertiary: StkColors.accent,
      error: StkColors.emergency,
      surface: highContrast ? Colors.white : StkColors.background,
      onSurface: highContrast ? Colors.black : StkColors.dark,
    );
    return _base(scheme, highContrast);
  }

  static ThemeData dark({bool highContrast = false}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: StkColors.primary,
      brightness: Brightness.dark,
      primary: const Color(0xFF6FCF97),
      secondary: const Color(0xFF52B788),
      tertiary: StkColors.accent,
      error: const Color(0xFFF87171),
      surface: highContrast ? Colors.black : StkColors.dark,
      onSurface: highContrast ? Colors.white : const Color(0xFFE6ECE8),
    );
    return _base(scheme, highContrast);
  }

  static ThemeData _base(ColorScheme scheme, bool highContrast) {
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, scaffoldBackgroundColor: scheme.surface);
    final textTheme = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
      fontSizeFactor: highContrast ? 1.08 : 1.0,
    );
    const radius = BorderRadius.all(Radius.circular(16));
    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.brightness == Brightness.light ? StkColors.primary : scheme.surface,
        foregroundColor: Colors.white,
        centerTitle: false,
        elevation: 0,
      ),
      cardTheme: CardThemeData(
        elevation: highContrast ? 0 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: highContrast ? BorderSide(color: scheme.onSurface, width: 1.5) : BorderSide.none,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          shape: const RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 52),
          side: BorderSide(color: scheme.primary, width: highContrast ? 2 : 1),
          shape: const RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
        filled: true,
        fillColor: scheme.brightness == Brightness.light ? Colors.white : const Color(0xFF1A2530),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        indicatorColor: StkColors.accent.withValues(alpha: 0.35),
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder()),
    );
  }
}
