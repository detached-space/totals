import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/theme/app_colors.dart';
import 'package:totals/_redesign/theme/app_icons.dart';
import 'package:totals/_redesign/widgets/account_sheet_parts.dart';
import 'package:totals/_redesign/widgets/settled_bottom_sheet.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/account_number.dart';

/// Gives the whole number of one of the user's accounts, for everything that
/// hands it to somebody else. When Totals only has it the way an SMS shows it,
/// "5107******011", the user is asked for it, and the account keeps it.
///
/// Null when the user closes the sheet. With [canDoWithout] they can also go
/// on without: then it is [accountNumber] as it is. That is also what a short
/// number is that the user types again: it was whole after all.
Future<String?> fullAccountNumber(
  BuildContext context, {
  required int bankId,
  required String accountNumber,
  String question = 'Type your full account number to share it.',
  bool canDoWithout = false,
}) async {
  if (isWholeAccountNumber(accountNumber)) return accountNumber;
  final provider = Provider.of<TransactionProvider>(context, listen: false);
  final number = await showSettledBottomSheet<String>(
    context: context,
    useSafeArea: true,
    builder: (_) => _FullAccountNumberSheet(
      bankId: bankId,
      accountNumber: accountNumber,
      question: question,
      canDoWithout: canDoWithout,
    ),
  );
  // The answer doesn't have to wait for every screen to know it too.
  if (number != null && number != accountNumber) {
    unawaited(provider.loadData());
  }
  return number;
}

class _FullAccountNumberSheet extends StatefulWidget {
  const _FullAccountNumberSheet({
    required this.bankId,
    required this.accountNumber,
    required this.question,
    required this.canDoWithout,
  });

  final int bankId;
  final String accountNumber;
  final String question;
  final bool canDoWithout;

  @override
  State<_FullAccountNumberSheet> createState() =>
      _FullAccountNumberSheetState();
}

class _FullAccountNumberSheetState extends State<_FullAccountNumberSheet> {
  final TextEditingController _controller = TextEditingController();
  bool _isSaving = false;
  String? _error;
  String _wrong = '';

  Bank get _bank => AllBanksFromAssets.getAllBanks().firstWhere(
        (bank) => bank.id == widget.bankId,
        orElse: () => BankConfigService.bankOrPlaceholder(widget.bankId),
      );

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final typed = _controller.text.trim();
    if (_isSaving || typed.isEmpty) return;
    final shown = widget.accountNumber;
    // Some account numbers are that short, and the user just said so.
    if (typed == shown && !hasHiddenDigits(shown)) {
      Navigator.of(context).pop(typed);
      return;
    }
    setState(() => _isSaving = true);
    String? error;
    try {
      error = await _complete(typed);
    } catch (failure) {
      debugPrint('debug: Account not completed: ${failure.runtimeType}');
      if (!mounted) return;
      error = context.l10nTextRead(
        "The number couldn't be saved. Please try again.",
      );
    }
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (error == null) {
      Navigator.of(context).pop(typed);
      return;
    }
    setState(() {
      _isSaving = false;
      _error = error;
      _wrong = _controller.text;
    });
  }

  /// Gives the account the number [typed]. Returns what is wrong with it, if
  /// anything is.
  Future<String?> _complete(String typed) async {
    final shown = widget.accountNumber;
    final isStarred = hasHiddenDigits(shown);
    final notWhole = context.l10nTextRead(
      isStarred
          ? 'Type all the digits, also the hidden ones.'
          : 'Type all the digits of the number.',
    );
    final another = context.l10nFilledRead(
      isStarred
          ? "This number doesn't fit {number}. Please check it."
          : "This number doesn't end in {number}. Please check it.",
      {'number': shown},
    );
    final taken = context.l10nTextRead('This account already exists');

    if (!completesAccountNumber(number: shown, typed: typed)) {
      int digits(String number) => RegExp(r'\d').allMatches(number).length;
      return isWholeAccountNumber(typed) && digits(typed) > digits(shown)
          ? another
          : notWhole;
    }
    final account = (await AccountRepository().getAccounts())
        .where((account) =>
            account.bank == widget.bankId && account.accountNumber == shown)
        .firstOrNull;
    if (account == null) return another;
    final completed = await AccountRegistrationService()
        .completeAccount(account, wholeNumber: typed);
    return completed == null ? taken : null;
  }

  @override
  Widget build(BuildContext context) {
    final typed = _controller.text;
    return AccountSheet(
      title: context.l10nText(widget.question),
      onClose: () => Navigator.pop(context),
      children: [
        _AccountLine(bank: _bank, accountNumber: widget.accountNumber),
        const SizedBox(height: 20),
        AccountField(
          controller: _controller,
          label: context.l10nText('Account Number'),
          isNumber: true,
          autofocus: true,
          error: _error != null && _wrong == typed ? _error : null,
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: AccountSheetButton(
            label: context.l10nText('Save'),
            isBusy: _isSaving,
            onPressed: typed.trim().isEmpty ? null : _save,
          ),
        ),
        if (widget.canDoWithout) ...[
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: _isSaving
                  ? null
                  : () => Navigator.of(context).pop(widget.accountNumber),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary(context),
                padding: const EdgeInsets.symmetric(vertical: 14),
                textStyle: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              child: Text(context.l10nText('Go on without it')),
            ),
          ),
        ],
      ],
    );
  }
}

/// Which account the sheet is about.
class _AccountLine extends StatelessWidget {
  const _AccountLine({required this.bank, required this.accountNumber});

  final Bank bank;
  final String accountNumber;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: AppColors.mutedFill(context),
      child: Icon(
        AppIcons.account_balance_outlined,
        size: 20,
        color: AppColors.textSecondary(context),
      ),
    );
    return Row(
      children: [
        ClipOval(
          child: SizedBox(
            width: 40,
            height: 40,
            child: bank.image.isEmpty
                ? placeholder
                : Image.asset(
                    bank.image,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => placeholder,
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10nText(bank.name),
                style: TextStyle(
                  color: AppColors.textPrimary(context),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                accountNumber,
                style: TextStyle(
                  color: AppColors.textSecondary(context),
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
