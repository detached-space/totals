import 'package:totals/providers/transaction_provider.dart';

import '../data/wrapped_home.dart';
import '../data/wrapped_payment_time.dart';

/// Older editions, legacy imports and a calendar rollover may not have
/// totals from Home. Collect just those totals and yield between batches.
Future<WrappedHome> wrappedPayments(
    TransactionProvider provider, int profile, int year, DateTime today) async {
  final home = provider.wrappedHome;
  final partial = home != null &&
          home.matches(profile, year, today) &&
          home.deferredDates.isNotEmpty
      ? home
      : null;
  final result = partial == null
      ? WrappedHome(profile: profile, year: year, today: today)
      : WrappedHome.fromDaily(partial);
  final salaryId = provider.categories
      .where((c) => c.builtInKey == 'income_salary')
      .firstOrNull
      ?.id;
  final slice = Stopwatch()..start();
  final version = provider.dataVersion;
  for (final tx in partial?.deferredDates ?? provider.allTransactions) {
    if (slice.elapsedMicroseconds >= 2000) {
      await Future<void>.delayed(Duration.zero);
      if (version != provider.dataVersion || provider.isLoading) break;
      slice.reset();
    }
    if (tx.profileId != profile) continue;
    final date = wrappedPaymentTime(tx.time);
    if (date == null) continue;
    if (date.year != year) {
      result.add(tx, date);
    } else if (tx.type == 'CREDIT') {
      result.add(tx, date,
          income: provider.incomeAmountForTransaction(tx), salaryId: salaryId);
    } else if (tx.type == 'DEBIT') {
      result.add(tx, date, spent: provider.netExpenseAmountForTransaction(tx));
    }
  }
  return result;
}
