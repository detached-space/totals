import 'package:flutter/material.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/_redesign/widgets/settled_bottom_sheet.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/unread_payments_service.dart';

/// Opens the bank that [source] is from, the same way from every door: the
/// list on Teach a bank, the bank's card on Money, Add Account and Failed
/// Parsings. Which bank it is gets asked only when the sender's name isn't a
/// bank's name.
///
/// Completes with the bank's id once something was taught, see
/// [TeachKindsPage].
Future<int?> openTeachBank(
  BuildContext context,
  TeachSource source, {
  String? exampleBody,
  bool addAccountNow = false,
  bool fromAddAccount = false,
}) async {
  if (!CustomPatternConstants.enabled) return null;
  var bank = source.bank;
  if (bank == null) {
    final catalog = await CustomPatternService.instance.catalogBanks();
    if (!context.mounted) return null;
    bank = CustomPatternService.namedBank(source.address, catalog);
    // The user named this one, and took back what was taught there. It can have
    // been the wrong one.
    if (bank != null &&
        CustomPatternConstants.isCustomBankId(bank.id) &&
        bank.codes.isEmpty) {
      bank = null;
    }
    bank ??= await showSettledBottomSheet<Bank>(
      context: context,
      builder: (_) => WhichBankSheet(
        address: source.address,
        messages: source.messages,
      ),
    );
  }
  if (bank == null || !context.mounted) return null;
  final chosen = bank;
  return Navigator.of(context).push<int>(
    MaterialPageRoute(
      builder: (_) => TeachKindsPage(
        source: source,
        bank: chosen,
        initialExampleBody: exampleBody,
        addAccountNow: addAccountNow,
        fromAddAccount: fromAddAccount,
      ),
    ),
  );
}

/// Opens the bank of [missed]: straight on the questions when they are all
/// worded alike, else on its page, to pick one.
Future<int?> openMissedPayments(BuildContext context, MissedPayments missed) =>
    openTeachBank(
      context,
      missed.source,
      exampleBody: missed.isOneType ? missed.newest.body : null,
    );

/// "No money came in or went out", about messages Totals reads with the
/// user's own answers: those answers would have to go.
Future<bool> askToStopReading(BuildContext context) async {
  final stop = await showDialog<bool>(
    context: context,
    // It would close with the second of two quick taps.
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        dialogContext.l10nText('Stop adding messages like this one?'),
      ),
      content: Text(
        dialogContext.l10nText(
          'Payments that are already in Totals stay until you delete them.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10nText('Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10nText('Stop')),
        ),
      ],
    ),
  );
  return stop ?? false;
}

/// Said once they are gone.
const String stoppedReading =
    "Totals won't add messages like this one any more.";

/// What came in with a bank's old payments, for the note at the bottom:
/// "19 payments added.", or "Saved. 3 payments fixed." right after a save.
/// Null when nothing did and nothing was saved.
String? paymentsNote(
  BuildContext context,
  PaymentsImportResult result, {
  required bool afterSave,
}) {
  final PaymentsImportResult(:added, :completed, :fixed, :leftAlone) = result;
  // Each one is a sentence of its own.
  final said = [
    if (afterSave) context.l10nTextRead('Saved.'),
    if (added == 1)
      context.l10nTextRead('1 payment added.')
    else if (added > 1)
      context.l10nFilledRead('{count} payments added.', {'count': added}),
    if (completed == 1)
      context.l10nTextRead('1 payment has more details now.')
    else if (completed > 1)
      context.l10nFilledRead(
        '{count} payments have more details now.',
        {'count': completed},
      ),
    if (fixed == 1)
      context.l10nTextRead('1 payment fixed.')
    else if (fixed > 1)
      context.l10nFilledRead('{count} payments fixed.', {'count': fixed}),
    if (leftAlone == 1)
      context.l10nTextRead(
        "1 payment is split, shared or part of a loan, so Totals didn't "
        'change it. Please check it.',
      )
    else if (leftAlone > 1)
      context.l10nFilledRead(
        '{count} payments are split, shared or part of a loan, so Totals '
        "didn't change them. Please check them.",
        {'count': leftAlone},
      ),
  ];
  return said.isEmpty ? null : said.join(' ');
}

/// A note at the bottom, with a tick when something went well. One that is
/// still there, to undo something for example, gets its time first.
void showTeachNote(
  BuildContext context,
  String text, {
  bool hasTick = true,
  Duration duration = const Duration(seconds: 3),
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: duration,
      content: Row(
        children: [
          if (hasTick) ...[
            const Icon(
              AppIcons.check_circle_rounded,
              size: 20,
              color: AppColors.incomeSuccess,
            ),
            const SizedBox(width: 10),
          ],
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
}
