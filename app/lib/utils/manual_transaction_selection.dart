import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/summary_models.dart';
import 'package:totals/models/transaction.dart';

/// Reference prefix for bank transactions the user typed in. Cash wallet
/// entries use [CashConstants.manualReferencePrefix] instead.
const String manualBankReferencePrefix = 'manual_';

List<AccountSummary> manualTransactionBankRepresentatives(
  Iterable<AccountSummary> accounts,
) {
  final bankIds = <int>{};
  return accounts
      .where((account) => bankIds.add(account.bankId))
      .toList(growable: false);
}

List<AccountSummary> manualTransactionAccountsForBank(
  Iterable<AccountSummary> accounts,
  int bankId,
) {
  return accounts
      .where((account) => account.bankId == bankId)
      .toList(growable: false);
}

double resolveManualBalanceAfter({
  required double currentBalance,
  required double amount,
  required bool isDebit,
  double? enteredBalanceAfter,
}) {
  return enteredBalanceAfter ?? currentBalance + (isDebit ? -amount : amount);
}

String buildManualTransactionReference(int bankId, int micros) {
  if (bankId == CashConstants.bankId) {
    return CashConstants.buildManualReference(micros);
  }
  return '$manualBankReferencePrefix${bankId}_$micros';
}

/// Whether the user typed this transaction in, rather than Totals reading it
/// from a bank SMS. Only these can move to another date, since a bank SMS
/// carries the date the bank reported.
bool isManuallyAddedTransaction(Transaction transaction) {
  final reference = transaction.reference.trim();
  final hasManualReference =
      reference.startsWith(CashConstants.manualReferencePrefix) ||
          reference.startsWith(manualBankReferencePrefix);
  return hasManualReference &&
      !_hasText(transaction.sourceType) &&
      !_hasText(transaction.sourceMessageId) &&
      !_hasText(transaction.sourceFingerprint);
}

bool _hasText(String? value) => value != null && value.trim().isNotEmpty;
