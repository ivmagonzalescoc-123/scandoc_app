import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colours from the app icon: a page on a navy to cyan bed, crossed by a
/// glowing scan line.
abstract final class Brand {
  static const navy = Color(0xFF0B1E4A);
  static const tide = Color(0xFF0A6C96);
  static const beam = Color(0xFF00C8F5);
  static const mist = Color(0xFFE6F1F8);
  static const premium = Color(0xFFD97706);

  // From the brand guide: the logo and the opening.
  static const midnight = Color(0xFF0B1B3A);
  static const scanCyan = Color(0xFF00C2EE);
  static const glowCyan = Color(0xFF7DF3FF);
  static const deepCyan = Color(0xFF0891C2);
  static const paper = Color(0xFFF5F9FC);
  static const line = Color(0xFFC6CFD8);

  static const bed = LinearGradient(
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
    colors: [navy, tide, Color(0xFF05A5D1)],
    stops: [0, 0.62, 1],
  );
}

/// Amber that stays readable as small text on light and dark backgrounds.
Color premiumText(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFBBF24) : const Color(0xFFA84B08);

/// Buttons that lead to Premium: amber with white text, also in dark mode.
final premiumButton = FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309), foregroundColor: Colors.white);

/// How see-through surfaces look. Cards share it through the theme; the blurred
/// ones are drawn by `Glass`.
@immutable
class GlassStyle extends ThemeExtension<GlassStyle> {
  const GlassStyle({required this.fill, required this.bar, required this.edge, required this.shadow});

  static const light = GlassStyle(
    fill: Color(0xA8FFFFFF),
    bar: Color(0xB8FFFFFF),
    edge: Color(0xD9FFFFFF),
    shadow: Color(0x1F0B1E4A),
  );
  static const dark = GlassStyle(
    fill: Color(0x14FFFFFF),
    bar: Color(0xA6122450),
    edge: Color(0x26FFFFFF),
    shadow: Color(0x66000000),
  );

  final Color fill, bar, edge, shadow;

  static GlassStyle of(BuildContext context) =>
      Theme.of(context).extension<GlassStyle>() ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);

  @override
  GlassStyle copyWith() => this;

  @override
  GlassStyle lerp(GlassStyle? other, double t) => other == null
      ? this
      : GlassStyle(
          fill: Color.lerp(fill, other.fill, t)!,
          bar: Color.lerp(bar, other.bar, t)!,
          edge: Color.lerp(edge, other.edge, t)!,
          shadow: Color.lerp(shadow, other.shadow, t)!,
        );
}

final lightTheme = _theme(Brightness.light);
final darkTheme = _theme(Brightness.dark);

ThemeData _theme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final glass = dark ? GlassStyle.dark : GlassStyle.light;
  final scheme = ColorScheme.fromSeed(seedColor: Brand.tide, brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF5CD6FB) : const Color(0xFF075F87),
    onPrimary: dark ? Brand.navy : Colors.white,
    surface: dark ? const Color(0xFF0C1836) : const Color(0xFFF7FBFE),
    onSurface: dark ? const Color(0xFFEAF3FB) : Brand.navy,
    onSurfaceVariant: dark ? const Color(0xFFA9BBD3) : const Color(0xFF47597A),
  );
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.55)),
  );
  final button = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  const label = TextStyle(fontFamily: 'Figtree', fontSize: 15, fontWeight: FontWeight.w600);

  final base = ThemeData(colorScheme: scheme, fontFamily: 'Figtree');
  return base.copyWith(
    extensions: [glass],
    scaffoldBackgroundColor: dark ? const Color(0xFF081129) : Brand.mist,
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      // The bar is see-through, so Flutter can't tell what is behind the clock.
      systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface),
    ),
    // The page behind is a soft gradient, so a see-through card already looks
    // like frosted glass. Blurring every card would make long lists stutter.
    cardTheme: CardThemeData(
      elevation: 0,
      color: glass.fill,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: glass.edge)),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
    ),
    listTileTheme: ListTileThemeData(iconColor: scheme.primary),
    dividerTheme: DividerThemeData(color: scheme.outline.withValues(alpha: 0.2), space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: button, textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: button,
        textStyle: label,
        backgroundColor: glass.fill,
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.35)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(textStyle: label)),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: glass.fill,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(borderSide: BorderSide(color: scheme.primary, width: 2)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: glass.fill,
      selectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      // Chips look at the state for the color only, not for a whole text style.
      labelStyle: label.copyWith(
        fontSize: 13,
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface,
        ),
      ),
      side: BorderSide(color: glass.edge),
      shape: const StadiumBorder(),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
    ),
  );
}
