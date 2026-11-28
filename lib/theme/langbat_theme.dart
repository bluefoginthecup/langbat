import 'package:flutter/material.dart';

final langbatLightTheme = _lightTheme();

ThemeData _lightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF6D8652),
  ).copyWith(
    primary: const Color(0xFF456238),
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFFE0ECCC),
    onPrimaryContainer: const Color(0xFF243D20),
    secondaryContainer: const Color(0xFFFFEAC4),
    onSecondaryContainer: const Color(0xFF593C16),
    surface: const Color(0xFFFFFCF5),
    surfaceContainerLow: const Color(0xFFFFFEFA),
    surfaceContainer: const Color(0xFFF7F2E6),
    surfaceContainerHigh: const Color(0xFFF1ECDF),
    onSurface: const Color(0xFF292E24),
    onSurfaceVariant: const Color(0xFF51584A),
    outline: const Color(0xFF797F71),
    outlineVariant: const Color(0xFFD9DDCD),
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 66,
      elevation: 0,
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.primaryContainer,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(18),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      modalBackgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
  );
}
