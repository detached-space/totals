import 'package:flutter/material.dart';

/// Redesign color tokens sourced from lib/_redesign/theme/colors.txt.
class AppColors {
  AppColors._();

  static const Color primaryDark = Color(0xFF4F46E5);
  static const Color primaryLight = Color(0xFF6366F1);
  static const Color red = Color(0xFFEF4444);
  static const Color incomeSuccess = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color blue = Color(0xFF3B82F6);
  static const Color white = Color(0xFFFFFFFF);
  static const Color surface = Color(0xFFF8FAFC);
  static const Color surfaceAlt = Color(0xFFF8FAFC);
  static const Color slate200 = Color(0xFFE2E8F0);
  static const Color slate50 = Color(0xFFF8FAFC);
  static const Color border = Color(0xFFE2E8F0);
  static const Color black = Color(0xFF000000);

  // ── Light-mode slate scale ───────────────────────────────────────────────
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate800 = Color(0xFF1E293B);
  static const Color slate900 = Color(0xFF0F172A);

  // ── Dark-mode graphite scale ─────────────────────────────────────────────
  // Charcoal and silver with no blue in them, after Relay's night palette.
  static const Color darkBg = Color(0xFF141619);
  static const Color darkCard = Color(0xFF141619);
  static const Color darkSurface = Color(0xFF212529);
  static const Color darkMuted = Color(0xFF2B3035);
  static const Color darkBorder = Color(0xFF343A40);

  /// Raised above the cards, e.g. snack bars and the balance cards.
  static const Color darkRaised = Color(0xFF343A40);
  /// A step below Relay's near-white: easier on the eyes.
  static const Color darkText = Color(0xFFE9ECEF);
  static const Color darkTextSecondary = Color(0xFFADB5BD);
  static const Color darkTextTertiary = Color(0xFF6C757D);
  static const Color darkTextAnswered = Color(0xFF868E96);

  /// The silver accent, a step below [darkText] so filled accents (buttons, the tools
  /// button, selections) don't glare.
  static const Color darkAccent = Color(0xFFCED4DA);

  // ── Theme-aware helpers ──────────────────────────────────────────────────
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color background(BuildContext context) =>
      isDark(context) ? darkBg : slate50;

  static Color cardColor(BuildContext context) =>
      isDark(context) ? darkSurface : white;

  static Color textPrimary(BuildContext context) =>
      isDark(context) ? darkText : slate900;

  static Color textSecondary(BuildContext context) =>
      isDark(context) ? darkTextSecondary : slate500;

  static Color textTertiary(BuildContext context) =>
      isDark(context) ? darkTextTertiary : slate400;

  /// Words that have been dealt with. They step back behind the others, but
  /// stay readable (4.5:1 on a card), which [textTertiary] isn't.
  static Color textAnswered(BuildContext context) =>
      isDark(context) ? darkTextAnswered : slate500;

  static Color borderColor(BuildContext context) =>
      isDark(context) ? darkBorder : border;

  static Color surfaceColor(BuildContext context) =>
      isDark(context) ? darkSurface : surface;

  /// Subtle muted fill for shimmer, toggles, chips in dark mode.
  static Color mutedFill(BuildContext context) =>
      isDark(context) ? darkMuted : slate200;

  // ── Accent ───────────────────────────────────────────────────────────────
  // The brand indigo in light mode. Dark mode is monochrome, as in Relay: the accent is
  // silver, so only money (income, expenses, warnings) keeps a colour.

  /// The accent for text, icons, borders and indicators ([primaryLight] in light mode).
  static Color accent(BuildContext context) =>
      isDark(context) ? darkAccent : primaryLight;

  /// The accent for filled surfaces, e.g. buttons ([primaryDark] in light mode).
  static Color accentFill(BuildContext context) =>
      isDark(context) ? darkAccent : primaryDark;

  /// Text and icons on [accentFill] or a solid [accent].
  static Color onAccent(BuildContext context) =>
      isDark(context) ? darkSurface : white;

  /// Text and icons on a solid [fill] of any colour: white, except on light fills such as
  /// dark mode's silver accent.
  static Color onColor(Color fill) =>
      fill.computeLuminance() > 0.5 ? darkSurface : white;

  /// Hero cards, such as the balance card: the accent in light mode, and a raised grey in
  /// dark mode, a step lighter than the other cards so it stands out without an outline.
  static Color heroFill(BuildContext context) =>
      isDark(context) ? darkRaised : primaryDark;

  /// Text and icons on [heroFill].
  static Color onHero(BuildContext context) =>
      isDark(context) ? darkText : white;
}
