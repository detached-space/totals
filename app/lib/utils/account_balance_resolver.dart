import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/utils/account_identity.dart';

String accountBalanceResolverKey(Account account) {
  return '${account.bank}:${account.accountNumber}';
}

double includedAccountBalanceTotal({
  required Iterable<Account> accounts,
  Map<String, double> resolvedBalances = const <String, double>{},
}) {
  return accounts
      .where((account) => account.includeInTotals && !account.isDormant)
      .fold<double>(
        0.0,
        (sum, account) =>
            sum +
            (resolvedBalances[accountBalanceResolverKey(account)] ??
                account.balance),
      );
}

/// The balance to show for [account]: the "balance after" of its own newest
/// SMS, however many accounts the bank has. The stored balance only counts
/// when none of its payments has one.
double resolveDisplayedAccountBalance({
  required Account account,
  required List<Transaction> accountTransactions,
  required double cashBalanceDelta,
  required bool isCashAccount,
}) {
  if (isCashAccount) {
    return account.balance + cashBalanceDelta;
  }

  return latestParsedBalanceAfter(accountTransactions) ?? account.balance;
}

/// The balance to store for [account]: [latestParsedBalanceAfter] of its own
/// payments among [transactions], or null when none of them has one.
double? newestOwnBalance({
  required Account account,
  required Bank bank,
  required Iterable<Account> accounts,
  required Iterable<Transaction> transactions,
}) {
  double? newest;
  DateTime? newestTime;
  for (final transaction in transactions) {
    if (transaction.bankId != bank.id) continue;
    final balance = _parseBalance(transaction.currentBalance);
    if (balance == null) continue;
    final time = _parseTransactionTime(transaction.time);
    // Whose payment it is takes the longest to find out, so older ones aren't
    // looked at: this runs over thousands of payments for every new SMS.
    if (newest != null &&
        (time == null || (newestTime != null && !time.isAfter(newestTime)))) {
      continue;
    }
    if (!transactionBelongsToAccount(
      transaction: transaction,
      account: account,
      bank: bank,
      accounts: accounts,
    )) {
      continue;
    }
    newest = balance;
    newestTime = time;
  }
  return newest;
}

/// Whether the stored balance of [account] is another account's. It was stored
/// while that account's payments were still on this one, and none of its own
/// shows a balance. Left there, the same money counts on both.
///
/// [before] are the payments as they were before they changed hands. When that
/// was earlier, the stored balance has to be exactly what a payment of another
/// account shows.
bool isBalanceOfAnotherAccount({
  required Account account,
  required Bank bank,
  required Iterable<Account> accounts,
  required Iterable<Transaction> transactions,
  Iterable<Transaction> before = const <Transaction>[],
}) {
  if (account.balance.abs() < 0.0001) return false;
  double? ownBalance(Iterable<Transaction> payments) => newestOwnBalance(
        account: account,
        bank: bank,
        accounts: accounts,
        transactions: payments,
      );
  if (ownBalance(transactions) != null) return false;
  if (ownBalance(before) != null) return true;

  return transactions.any((transaction) {
    if (transaction.bankId != bank.id) return false;
    final balance = _parseBalance(transaction.currentBalance);
    if (balance == null || (balance - account.balance).abs() >= 0.0001) {
      return false;
    }
    final owner = resolveTransactionOwnership(
      transaction: transaction,
      bank: bank,
      accounts: accounts,
    );
    return owner != null &&
        !registeredAccountNumbersMatch(
          bank,
          owner.accountNumber,
          account.accountNumber,
        );
  });
}

/// Among payments of the same second, the first one in the list counts: lists
/// of payments come newest first.
double? latestParsedBalanceAfter(Iterable<Transaction> transactions) {
  double? latestBalance;
  DateTime? latestTime;

  for (final transaction in transactions) {
    final parsedBalance = _parseBalance(transaction.currentBalance);
    if (parsedBalance == null) continue;

    final transactionTime = _parseTransactionTime(transaction.time);
    if (latestBalance == null) {
      latestBalance = parsedBalance;
      latestTime = transactionTime;
      continue;
    }

    if (transactionTime == null && latestTime != null) {
      continue;
    }

    if (transactionTime != null &&
        (latestTime == null || transactionTime.isAfter(latestTime))) {
      latestBalance = parsedBalance;
      latestTime = transactionTime;
    }
  }

  return latestBalance;
}

double? _parseBalance(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.trim().replaceAll(',', '');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

DateTime? _parseTransactionTime(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    return DateTime.parse(raw).toLocal();
  } catch (_) {
    return null;
  }
}
