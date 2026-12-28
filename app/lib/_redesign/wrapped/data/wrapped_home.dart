import 'package:totals/models/transaction.dart';

import '../entry/wrapped_preview.dart';
import 'wrapped_payment_time.dart';
import 'wrapped_season.dart';
import 'wrapped_year_builder.dart';

/// A single profile's daily totals, collected during Home's existing pass.
class WrappedHome extends WrappedCalendar {
  WrappedHome(
      {required this.profile, required super.year, required super.today});
  WrappedHome.fromDaily(WrappedHome other)
      : profile = other.profile,
        super.fromDaily(other);

  final int profile;
  final _deferredDates = <Transaction>[];
  Iterable<Transaction> get deferredDates => _deferredDates;

  DateTime? paymentTime(Transaction tx, DateTime? parsed) {
    final date = wrappedUnixTime(tx.time) ?? parsed;
    if (date != null) return date;
    if (tx.profileId == profile &&
        (tx.type == 'CREDIT' || tx.type == 'DEBIT') &&
        tx.time?.trim().isNotEmpty == true) {
      _deferredDates.add(tx);
    }
    return null;
  }

  // Additional dates can fill gaps and add leaves, never take them away.
  bool? get available =>
      eligible ? true : (_deferredDates.isEmpty ? false : null);

  static WrappedHome? start(DateTime today, int? profile) {
    if (profile == null) return null;
    final season = WrappedSeason(today: today, preview: wrappedPreview());
    if (!season.showOnHome) return null;
    return WrappedHome(profile: profile, year: season.year, today: today);
  }

  bool matches(int id, int edition, DateTime date) =>
      profile == id &&
      year == edition &&
      today.year == date.year &&
      today.month == date.month &&
      today.day == date.day;

  void add(Transaction tx, DateTime time,
      {double spent = 0, double income = 0, int? salaryId}) {
    if (tx.profileId != profile ||
        (tx.type != 'CREDIT' && tx.type != 'DEBIT')) {
      return;
    }
    record(time,
        spent: spent,
        income: income,
        salary: income > 0 && salaryId != null
            ? wrappedSalaryShare(tx, income, [salaryId])
            : 0);
  }
}
