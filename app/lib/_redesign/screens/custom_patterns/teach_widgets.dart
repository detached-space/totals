import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart'
    show isNumberSender, isPrivatePhoneNumber;

/// Bank logo, or initials when there's no bank (an unknown sender). A number
/// has none.
class TeachBankAvatar extends StatelessWidget {
  const TeachBankAvatar({
    super.key,
    required this.bank,
    required this.label,
    this.size = 40,
  });

  final Bank? bank;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: AppColors.mutedFill(context),
      alignment: Alignment.center,
      child: isNumberSender(label)
          ? Icon(
              isPrivatePhoneNumber(label)
                  ? AppIcons.person_outline
                  : AppIcons.sms_outlined,
              size: size * 0.45,
              color: AppColors.textSecondary(context),
            )
          : Text(
              _initials(label),
              style: TextStyle(
                fontSize: size * 0.34,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary(context),
              ),
            ),
    );
    final image = bank?.image ?? '';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.borderColor(context)),
      ),
      child: ClipOval(
        child: image.isEmpty
            ? fallback
            : Image.asset(
                image,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => fallback,
              ),
      ),
    );
  }

  static String _initials(String label) {
    final words = label
        .trim()
        .split(RegExp(r'[\s_\-]+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) {
      final word = words.first;
      return (word.length >= 2 ? word.substring(0, 2) : word).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }
}

class TeachSectionLabel extends StatelessWidget {
  const TeachSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: AppColors.textSecondary(context),
        ),
      ),
    );
  }
}

/// A bordered card, as on the Tools page.
class TeachCard extends StatelessWidget {
  const TeachCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.cardColor(context),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.borderColor(context)),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// A button's own text style takes the place of the theme's, font and all, so
/// it has to begin with that one.
TextStyle? _buttonText(BuildContext context, FontWeight weight) => Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 15, fontWeight: weight);

ButtonStyle teachPrimaryButtonStyle(BuildContext context) {
  return ElevatedButton.styleFrom(
    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
    backgroundColor: AppColors.accentFill(context),
    foregroundColor: AppColors.onAccent(context),
    elevation: 0,
    disabledBackgroundColor: AppColors.mutedFill(context),
    disabledForegroundColor: AppColors.textTertiary(context),
    textStyle: _buttonText(context, FontWeight.w700),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
}

/// How tall a button in either style is, for the place of one that isn't
/// there right now.
double teachButtonHeight(BuildContext context) {
  final text = TextPainter(
    text: TextSpan(text: ' ', style: _buttonText(context, FontWeight.w700)),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: TextDirection.ltr,
  )..layout();
  final height = text.height + 28;
  text.dispose();
  return math.max(kMinInteractiveDimension, height);
}

ButtonStyle teachSecondaryButtonStyle(BuildContext context) {
  return OutlinedButton.styleFrom(
    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
    foregroundColor: AppColors.textPrimary(context),
    side: BorderSide(color: AppColors.borderColor(context)),
    textStyle: _buttonText(context, FontWeight.w600),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
  );
}

/// App bar matching the redesign's flat sub-pages.
AppBar teachAppBar(BuildContext context, String title) {
  return AppBar(
    leading: IconButton(
      tooltip: context.l10nText('Back'),
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(AppIcons.arrow_back_rounded),
    ),
    title: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary(context),
          ),
    ),
    backgroundColor: AppColors.background(context),
    foregroundColor: AppColors.textPrimary(context),
    elevation: 0,
    scrolledUnderElevation: 0,
  );
}

/// A small rounded button, e.g. "Teach" on a bank card.
class TeachPill extends StatelessWidget {
  const TeachPill({
    super.key,
    required this.label,
    this.onTap,
    this.filled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color:
          filled ? AppColors.accentFill(context) : AppColors.mutedFill(context),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: filled
                  ? AppColors.onAccent(context)
                  : AppColors.textPrimary(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// A full-page message with an optional action, for empty and error states.
class TeachMessageState extends StatelessWidget {
  const TeachMessageState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.textTertiary(context)),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: AppColors.textSecondary(context),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              OutlinedButton(
                onPressed: onAction,
                style: teachSecondaryButtonStyle(context),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
