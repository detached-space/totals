import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_arrival.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_widgets.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/unread_payments_service.dart';

/// An SMS on one line, for a row that shows the start of it.
String smsOnOneLine(String body) => body.trim().replaceAll(RegExp(r'\s+'), ' ');

/// "1 payment message", "3 payment messages".
String paymentMessages(BuildContext context, int count) => count == 1
    ? context.l10nText('1 payment message')
    : context.l10nFilled('{count} payment messages', {'count': count});

/// What people call [bank] in a sentence: "Dashen", and "Amhara" rather than
/// the "Aba" its short name is.
String bankInSentence(BuildContext context, Bank bank) =>
    _bankInSentence(bank, context.l10nText(bank.shortName));

/// [bankInSentence] outside of build methods.
String bankInSentenceRead(BuildContext context, Bank bank) =>
    _bankInSentence(bank, context.l10nTextRead(bank.shortName));

String _bankInSentence(Bank bank, String short) {
  if (short != bank.shortName) return short;
  const ending = ' Bank';
  if (bank.name.endsWith(ending)) {
    return bank.name.substring(0, bank.name.length - ending.length);
  }
  // A long name the user typed is cut off in its short name.
  return CustomPatternConstants.isCustomBankId(bank.id) ? bank.name : short;
}

/// A spinner that only shows when there's something to wait for: most pages
/// have what they need before anyone would see it.
class TeachLateSpinner extends StatelessWidget {
  const TeachLateSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1000),
      curve: const Interval(0.6, 1),
      builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
      child: const Center(child: CircularProgressIndicator()),
    );
  }
}

/// A card with words and, at its end, something to tap or a mark.
class TeachTile extends StatelessWidget {
  const TeachTile({
    super.key,
    this.leading,
    required this.words,
    this.action,
    this.isActionWide = false,
    this.mark,
    this.onTap,
  });

  final Widget? leading;
  final List<Widget> words;

  /// A [TeachPill].
  final Widget? action;

  /// Whether it says more than a word. With large text it goes under the
  /// [words] then, which need the room.
  final bool isActionWide;

  /// A small icon.
  final Widget? mark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isUnder =
        isActionWide && MediaQuery.textScalerOf(context).scale(10) >= 12;
    final action = this.action;
    final mark = this.mark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TeachCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...words,
                  if (action != null && isUnder) ...[
                    const SizedBox(height: 10),
                    action,
                  ],
                ],
              ),
            ),
            if (action != null && !isUnder) ...[
              const SizedBox(width: 10),
              action,
            ],
            if (mark != null) ...[const SizedBox(width: 10), mark],
          ],
        ),
      ),
    );
  }
}

/// The payments of a bank that are missing in Totals: how many, and the start
/// of the latest message. That is how people know theirs.
class MissedPaymentsTile extends StatelessWidget {
  const MissedPaymentsTile({
    super.key,
    required this.missed,
    required this.onTap,
  });

  final MissedPayments missed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bank = missed.bank;
    return TeachTile(
      onTap: onTap,
      leading: TeachBankAvatar(bank: bank, label: bank.name, size: 44),
      words: [
        Text(
          context.l10nText(bank.name),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          paymentMessages(context, missed.messages.length),
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary(context),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          smsOnOneLine(missed.newest.body),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            color: AppColors.textSecondary(context),
          ),
        ),
      ],
      action: TeachPill(label: context.l10nText('Teach'), onTap: onTap),
    );
  }
}

/// A closed row that opens in place, for what most people don't need. Two
/// quick taps count as one, or it would open and close again.
class TeachFoldRow extends StatefulWidget {
  const TeachFoldRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    required this.isOpen,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  State<TeachFoldRow> createState() => _TeachFoldRowState();
}

class _TeachFoldRowState extends State<TeachFoldRow> {
  final TeachTapGuard _taps = TeachTapGuard();

  @override
  void dispose() {
    _taps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TeachFoldRow(:title, :subtitle, :icon, :iconColor, :isOpen) = widget;
    return Semantics(
      button: true,
      expanded: isOpen,
      child: TeachCard(
        onTap: () {
          if (!_taps.isSecond(this)) widget.onTap();
        },
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 18,
                color: iconColor ?? AppColors.textSecondary(context),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: subtitle == null
                        ? TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary(context),
                          )
                        : TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary(context),
                          ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedRotation(
              turns: isOpen ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(
                AppIcons.keyboard_arrow_down,
                size: 18,
                color: AppColors.textSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The bar at the bottom of a page with its one big button. It keeps its
/// place while there is nothing to press yet, so nothing jumps.
class TeachBottomBar extends StatelessWidget {
  const TeachBottomBar({
    super.key,
    required this.label,
    required this.onTap,
    this.front = 0,
    this.isBusy = false,
  });

  /// Null while there is no button yet.
  final String? label;
  final VoidCallback onTap;

  /// Another number each time the page comes back to the front: the button
  /// fades in again then, see [TeachArrival].
  final int front;

  /// Whether the button was pressed and what it does takes a moment.
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final label = this.label;
    final button = SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onTap,
        style: teachPrimaryButtonStyle(context),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isBusy) ...[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.onAccent(context),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(child: Text(label ?? '', textAlign: TextAlign.center)),
          ],
        ),
      ),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: AppColors.background(context),
        border: Border(
          top: BorderSide(
            color: label == null
                ? AppColors.background(context)
                : AppColors.borderColor(context),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Visibility(
            visible: label != null,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: TeachArrival(
              key: ValueKey((label, front)),
              after: TeachArrival.pageSlide,
              child: button,
            ),
          ),
        ),
      ),
    );
  }
}
