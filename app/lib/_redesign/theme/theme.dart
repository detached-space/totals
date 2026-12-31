import 'package:flutter/material.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/theme/app_font_option.dart';

class RedesignTheme {
  RedesignTheme._();

  static ThemeData light(
      {AppFontOption fontOption = AppFontOption.appDefault}) {
    final colorScheme = ColorScheme.light(
      primary: AppColors.primaryLight,
      secondary: AppColors.blue,
      surface: AppColors.surface,
      background: AppColors.slate50,
      error: AppColors.red,
      onPrimary: AppColors.white,
      onSecondary: AppColors.white,
      onSurface: AppColors.slate900,
      onBackground: AppColors.slate900,
      onError: AppColors.white,
      surfaceVariant: AppColors.slate200,
      onSurfaceVariant: AppColors.slate600,
      outline: AppColors.border,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.slate50,
      snackBarTheme: _snackBarTheme(AppColors.slate700),
      dividerColor: AppColors.border,
      appBarTheme: const AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: AppColors.slate50,
        foregroundColor: AppColors.slate900,
      ),
      cardTheme: CardThemeData(
        color: AppColors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: AppColors.border,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:
              const BorderSide(color: AppColors.primaryLight, width: 1.5),
        ),
      ),
    );
    return AppFontTheme.applyRedesign(base, fontOption);
  }

  static ThemeData dark({AppFontOption fontOption = AppFontOption.appDefault}) {
    const darkBg = AppColors.darkBg;
    const darkCard = AppColors.darkCard;
    const darkBorder = AppColors.darkBorder;

    // Graphite and silver, after Relay: surfaces step up from the background in plain grey,
    // and the accent is silver (see AppColors.accent). Every surface role is set, as the
    // defaults fall back to white (outlineVariant, which M3 dividers use) or to the accent
    // (surfaceTint).
    final colorScheme = ColorScheme.dark(
      primary: AppColors.darkAccent,
      onPrimary: AppColors.darkSurface,
      primaryContainer: AppColors.darkMuted,
      onPrimaryContainer: AppColors.darkText,
      secondary: AppColors.darkTextSecondary,
      onSecondary: AppColors.darkSurface,
      secondaryContainer: AppColors.darkMuted,
      onSecondaryContainer: AppColors.darkText,
      surface: AppColors.darkSurface,
      surfaceContainerLowest: darkBg,
      surfaceContainerLow: AppColors.darkSurface,
      surfaceContainer: AppColors.darkSurface,
      surfaceContainerHigh: AppColors.darkMuted,
      surfaceContainerHighest: AppColors.darkMuted,
      surfaceTint: Colors.transparent,
      background: darkBg,
      error: AppColors.red,
      onSurface: AppColors.darkText,
      onBackground: AppColors.darkText,
      onError: AppColors.white,
      surfaceVariant: darkCard,
      onSurfaceVariant: AppColors.darkTextSecondary,
      outline: darkBorder,
      outlineVariant: darkBorder,
      inverseSurface: AppColors.darkText,
      onInverseSurface: AppColors.darkSurface,
    );

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: darkBg,
      snackBarTheme:
          _snackBarTheme(AppColors.darkRaised, textColor: AppColors.darkText),
      dividerColor: darkBorder,
      // On the cards' grey rather than the raised one M3 gives dialogs.
      dialogTheme: const DialogThemeData(
        backgroundColor: AppColors.darkSurface,
      ),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: darkBg,
        foregroundColor: AppColors.darkText,
      ),
      cardTheme: CardThemeData(
        color: AppColors.darkSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: darkBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.darkSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.darkAccent, width: 1.5),
        ),
      ),
    );
    return AppFontTheme.applyRedesign(base, fontOption);
  }

  static SnackBarThemeData _snackBarTheme(
    Color backgroundColor, {
    Color textColor = AppColors.white,
  }) {
    return SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: backgroundColor,
      contentTextStyle: TextStyle(
        color: textColor,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      // Dark mode's own is as dark as the note.
      actionTextColor: textColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      elevation: 0,
    );
  }
}
