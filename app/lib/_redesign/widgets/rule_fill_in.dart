import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/widgets/app_toast.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/auto_categorization.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';

/// Takes a rule that is set on a transaction's page to the earlier
/// transactions with the same name, and tells how many there were, with Undo.
///
/// Each open page has its own. While a rule is still being put together there,
/// what it filled in follows it: a second category is added to them too, and
/// without the rule they have no category again.
class RuleFillIn {
  RuleFillIn(this._provider);

  final TransactionProvider _provider;
  FilledInTransactions _filledIn = FilledInTransactions.none;

  /// "Undo" was about this rule, so its next category doesn't bring it back.
  bool _isDeclined = false;

  /// Once the [rule] for the name on [transaction] is saved.
  Future<void> follow(
    BuildContext context,
    Transaction transaction, {
    required Future<void> rule,
  }) async {
    // The toast can outlive the page, so take what it needs now.
    final overlay = Overlay.of(context, rootOverlay: true);
    final language = context.read<ThemeProvider>().appLanguage;
    final one = context.l10nTextRead(
      '{category} added to 1 earlier transaction',
    );
    final many = context.l10nTextRead(
      '{category} added to {count} earlier transactions',
    );
    final undoLabel = context.l10nTextRead('Undo');
    final failed = context.l10nTextRead(
      'Could not categorize the earlier transactions',
    );
    await rule;
    if (_isDeclined) return;

    final before = _filledIn;
    final FilledInTransactions filledIn;
    try {
      filledIn = _filledIn = await _provider.fillInEarlierTransactions(
        transaction,
        earlier: before,
      );
    } catch (_) {
      showAppToast(overlay, message: failed);
      return;
    }
    if (filledIn.isEmpty || filledIn.isSameAs(before)) return;

    final categories = filledIn.given.values.first
        .map((id) => _provider.getCategoryById(id)?.name)
        .whereType<String>()
        .map((name) => AppLocalizations.translateText(language, name))
        .join(', ');
    showAppToast(
      overlay,
      message: (filledIn.count == 1 ? one : many)
          .replaceAll('{category}', categories)
          .replaceAll('{count}', '${filledIn.count}'),
      actionLabel: undoLabel,
      onAction: () {
        _isDeclined = true;
        _filledIn = FilledInTransactions.none;
        unawaited(_provider.takeBackFilledIn(filledIn));
      },
      duration: const Duration(seconds: 5),
    );
  }

  /// The rule is gone again, and what it filled in from this page with it.
  Future<void> drop() async {
    final filledIn = _filledIn;
    _filledIn = FilledInTransactions.none;
    _isDeclined = false;
    await _provider.takeBackFilledIn(filledIn);
  }
}
