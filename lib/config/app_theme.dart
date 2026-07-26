import 'package:flutter/material.dart';

abstract final class AppTheme {
  static ThemeData get light => _build(
    brightness: Brightness.light,
    background: const Color(0xfff3f3f3),
    surface: const Color(0xffffffff),
    elevatedSurface: const Color(0xffe9e9e9),
    foreground: const Color(0xff171717),
    muted: const Color(0xff5f5f5f),
    outline: const Color(0xffc8c8c8),
    primary: const Color(0xff252525),
    onPrimary: const Color(0xffffffff),
  );

  static ThemeData get dark => _build(
    brightness: Brightness.dark,
    background: const Color(0xff101010),
    surface: const Color(0xff1b1b1b),
    elevatedSurface: const Color(0xff282828),
    foreground: const Color(0xfff2f2f2),
    muted: const Color(0xffb9b9b9),
    outline: const Color(0xff454545),
    primary: const Color(0xfff0f0f0),
    onPrimary: const Color(0xff171717),
  );

  static ThemeData _build({
    required Brightness brightness,
    required Color background,
    required Color surface,
    required Color elevatedSurface,
    required Color foreground,
    required Color muted,
    required Color outline,
    required Color primary,
    required Color onPrimary,
  }) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: muted,
      onSecondary: surface,
      error: brightness == Brightness.dark
          ? const Color(0xffffb4ab)
          : const Color(0xffba1a1a),
      onError: brightness == Brightness.dark
          ? const Color(0xff690005)
          : const Color(0xffffffff),
      surface: surface,
      onSurface: foreground,
      surfaceContainerHighest: elevatedSurface,
      outline: outline,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      dividerColor: outline,
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: outline),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevatedSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: outline),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: foreground,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
    );
  }
}
