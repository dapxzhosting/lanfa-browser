import 'package:flutter/material.dart';

/// Palet "Senja": tinta mulberry gelap, bara lentera, emas, dan krem hangat.
class LanfaColors {
  static const ink = Color(0xFF1C1324);
  static const inkDeep = Color(0xFF120C18);
  static const berry = Color(0xFF7A2E4F);
  static const ember = Color(0xFFFF8A3D);
  static const gold = Color(0xFFFFC15E);
  static const coral = Color(0xFFF0566A);
  static const cream = Color(0xFFFFF3E0);
}

const _light = ColorScheme(
  brightness: Brightness.light,
  primary: LanfaColors.berry,
  onPrimary: LanfaColors.cream,
  primaryContainer: Color(0xFFF7D9E2),
  onPrimaryContainer: Color(0xFF3A0F23),
  secondary: Color(0xFFC4571A),
  onSecondary: Color(0xFFFFF8EE),
  secondaryContainer: Color(0xFFFFDDC2),
  onSecondaryContainer: Color(0xFF4A1F05),
  tertiary: Color(0xFF7C5A12),
  onTertiary: Color(0xFFFFF8EE),
  tertiaryContainer: Color(0xFFF8E4B8),
  onTertiaryContainer: Color(0xFF2E2000),
  error: Color(0xFFBA1A1A),
  onError: Colors.white,
  surface: Color(0xFFFFF8EE),
  onSurface: Color(0xFF231A1F),
  onSurfaceVariant: Color(0xFF5F5359),
  surfaceContainerLowest: Color(0xFFFFFCF6),
  surfaceContainerLow: Color(0xFFFBF1E4),
  surfaceContainer: Color(0xFFF5E9D9),
  surfaceContainerHigh: Color(0xFFEFE2D0),
  surfaceContainerHighest: Color(0xFFE8DAC6),
  outline: Color(0xFF8D8086),
  outlineVariant: Color(0xFFDDCDBE),
  inverseSurface: Color(0xFF33262D),
  onInverseSurface: Color(0xFFFBEEE6),
  inversePrimary: Color(0xFFF2A9C0),
);

const _dark = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFFFB36B),
  onPrimary: Color(0xFF4A2600),
  primaryContainer: Color(0xFF5E3410),
  onPrimaryContainer: Color(0xFFFFDDBB),
  secondary: Color(0xFFFF8FA0),
  onSecondary: Color(0xFF5A0F22),
  secondaryContainer: Color(0xFF6E2236),
  onSecondaryContainer: Color(0xFFFFD9E0),
  tertiary: Color(0xFFE6C77A),
  onTertiary: Color(0xFF3F2E00),
  tertiaryContainer: Color(0xFF5A4410),
  onTertiaryContainer: Color(0xFFFFE9B0),
  error: Color(0xFFFFB4AB),
  onError: Color(0xFF690005),
  surface: Color(0xFF16101C),
  onSurface: Color(0xFFEFE4E8),
  onSurfaceVariant: Color(0xFFBBAAB3),
  surfaceContainerLowest: Color(0xFF100B15),
  surfaceContainerLow: Color(0xFF1C1523),
  surfaceContainer: Color(0xFF221A2A),
  surfaceContainerHigh: Color(0xFF2B2234),
  surfaceContainerHighest: Color(0xFF352B3F),
  outline: Color(0xFF8A7B84),
  outlineVariant: Color(0xFF3D3243),
  inverseSurface: Color(0xFFEFE4E8),
  onInverseSurface: Color(0xFF2A1F28),
  inversePrimary: LanfaColors.berry,
);

ThemeData lanfaTheme(Brightness b) {
  final cs = b == Brightness.dark ? _dark : _light;
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: cs.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surface,
      foregroundColor: cs.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: cs.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -.2,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cs.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: cs.inverseSurface,
      contentTextStyle: TextStyle(color: cs.onInverseSurface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: const StadiumBorder()),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.onPrimary : cs.outline),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.primary : cs.surfaceContainerHighest),
      trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.transparent : cs.outlineVariant),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: cs.secondary,
      linearTrackColor: cs.surfaceContainerHighest,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: cs.primary,
      thumbColor: cs.primary,
      inactiveTrackColor: cs.surfaceContainerHighest,
    ),
    dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1),
    popupMenuTheme: PopupMenuThemeData(
      color: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.surfaceContainer,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
  );
}
