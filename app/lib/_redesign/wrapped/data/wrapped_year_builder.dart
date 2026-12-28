import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:totals/_redesign/wrapped/data/wrapped_payment_time.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_peak.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/services/transaction_sms_source_service.dart';
import 'package:totals/utils/loan_debt_utils.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/transaction_amounts.dart';

part 'wrapped_accounts.dart';
part 'wrapped_categories.dart';
part 'wrapped_loans.dart';
part 'wrapped_openings.dart';
part 'wrapped_pay.dart';
part 'wrapped_people.dart';
part 'wrapped_timeline.dart';

/// Accumulates one profile a few transactions at a time while the intro opens.
class WrappedYearBuilder {
  WrappedYearBuilder({
    required this.year,
    required DateTime today,
    required this.netExpenseAmountForTransaction,
    required this.incomeAmountForTransaction,
    required this.isSelfTransfer,
    required this.resolvePrimaryCounterparty,
    Iterable<String> holderNames = const [],
    Iterable<String> bankNames = const [],
    this.categories = const [],
    String? Function(Transaction)? accountNumber,
    Map<int, String> bankShortNames = const {},
    this.trackPlaces = false,
    this.isExcludedFromTotals,
    this.loans = const [],
    this.repayments = const [],
  })  : _calendar = WrappedCalendar(year: year, today: today),
        _accounts = _YearAccounts(accountNumber, bankShortNames),
        _categories = _YearCategories(categories),
        _recipients = _Recipients(holderNames, bankNames) {
    for (final category in categories) {
      final id = category.id;
      if (id == null) continue;
      if (category.builtInKey == 'income_salary') _salary.add(id);
    }
  }

  final int year;
  final double Function(Transaction) netExpenseAmountForTransaction;
  final double Function(Transaction) incomeAmountForTransaction;
  final bool Function(Transaction) isSelfTransfer;
  final String? Function(Transaction) resolvePrimaryCounterparty;
  final List<Category> categories;
  final List<LoanDebtEntry> loans;
  final List<LoanDebtRepayment> repayments;

  final WrappedCalendar _calendar;
  final _Recipients _recipients;
  final _YearCategories _categories;
  final _YearAccounts _accounts;
  final bool trackPlaces;
  final bool Function(Transaction)? isExcludedFromTotals;
  final _openings = _Openings();
  final _payments = <String, ({int day, int time, double amount})>{};
  final _salary = <int>{};
  // Multi-part transfers and imported rows often share a timestamp.
  final _times = <String, ({DateTime date, int day})>{};
  late final _ledger = _YearLoans(loans, repayments, categories);

  void add(Transaction tx) {
    if (tx.type != 'DEBIT' && tx.type != 'CREDIT') return;
    final raw = tx.time;
    if (raw == null) return;
    var stamp = _times[raw];
    if (stamp == null) {
      final date = wrappedPaymentTime(raw);
      if (date == null) return;
      if (_times.length >= 512) _times.clear();
      stamp = _times[raw] = (date: date, day: _calendar._index(date));
    }
    final (:day, :date) = stamp;
    final bucket = _calendar._observe(day);
    if (bucket == null) return;
    if (isExcludedFromTotals?.call(tx) != true) _accounts.add(tx, day);
    if (tx.type == 'CREDIT') {
      _ledger.add(tx, day);
      final amount = _money(incomeAmountForTransaction(tx));
      if (amount <= 0) return;
      bucket.income += amount;
      final salary = wrappedSalaryShare(tx, amount, _salary);
      if (salary > 0) {
        bucket.salary += salary;
        if (bucket.paidAt == null || date.isBefore(bucket.paidAt!)) {
          bucket.paidAt = date;
        }
      }
      return;
    }

    final own = isSelfTransfer(tx);
    _ledger.add(tx, day, own: own);
    if (trackPlaces && _positive(tx.amount.abs())) {
      // The map uses the debit's face value, before reimbursements and fees.
      _payments[tx.reference] = (
        day: day,
        time: date.microsecondsSinceEpoch,
        amount: tx.amount.abs()
      );
    }
    final expense = _money(netExpenseAmountForTransaction(tx));
    if (expense <= 0) return;
    bucket.spent += expense;
    if (_salary.isNotEmpty) (bucket.debits ??= []).add((date, expense));
    _categories.add(tx, day, expense, own);
    if (expense > bucket.largest) {
      bucket.largest = expense;
      bucket.payment = tx;
      _openings.record(day, tx, date);
    }
    if (own ||
        tx.bankId == CashConstants.bankId ||
        _merchantReceipt.hasMatch(tx.transactionLink ?? '') ||
        isManuallyAddedTransaction(tx)) {
      return;
    }
    // A bank's fee grows the leaf but never goes to the person.
    final paid = _money(expense - transactionFeeAmount(tx));
    if (_positive(paid)) {
      _recipients.add(resolvePrimaryCounterparty(tx), day, paid, tx.reference);
    }
  }

  // The SMS rounds reuse the same dates and ranking.
  _Timeline? get _timeline => _calendar._timeline;
  Transaction? get biggestPayment => _timeline?.biggestPayment;
  DateTime? get firstDate => _timeline?.days.first.date;

  ({int day, int time, double amount})? paymentAt(String reference) {
    final payment = _payments[reference];
    if (payment == null) return null;
    return (
      day: payment.day - _timeline!.first,
      time: payment.time,
      amount: payment.amount
    );
  }

  /// Canonical keys keep people with the same first name separate for SMS checks.
  Set<String> namesToCheck(Set<String> excluded, Set<String> hiddenScenes) {
    final names = _recipients.select(excluded);
    return {
      if (!hiddenScenes.contains('person') && names.person != null)
        names.person!.key,
      if (!hiddenScenes.contains('biggestDay') && names.peak != null)
        names.peak!.key,
      if (!hiddenScenes.contains('people'))
        for (final person in names.people) person.key,
    };
  }

  Iterable<String> referencesFor(String key) => _recipients.referencesFor(key);

  Iterable<String> get openingReferences =>
      _openings.references(_timeline!.leaves);
  void readOpening(TransactionSourceSms sms) => _openings.read(sms);

  Iterable<void> preparePeople() sync* {
    final t = _timeline;
    if (t != null) yield* _recipients.prepare(t.first, t.peak, t.biggest);
  }

  WrappedYear? finish({
    Set<String> excludeNames = const {},
    Set<String>? checkedNames,
    bool hideStayed = false,
    List<WrappedPlace> places = const [],
    List<WrappedBill> bills = const [],
  }) {
    final t = _timeline;
    if (t == null) return null;
    if (!_recipients.prepared) {
      for (final _ in preparePeople()) {}
    }
    final names = _recipients.select(excludeNames, checked: checkedNames);
    final peak = names.peak;
    final days = _calendar._days;
    final through = math.min(_calendar._now, days.length - 1);
    final balances = _ledger.finish(t.first, through, _calendar._index);
    return WrappedYear(
      year: year,
      days: t.days,
      complete: _calendar._now >= days.length,
      hideSmallestDay: t.hideSmallestDay,
      biggestDayTo: peak == null
          ? null
          : WrappedRecipient(
              name: peak.person.name,
              gotAll: peak.person.paid[t.peak]! + 1e-8 >= t.biggest,
            ),
      person: names.person?.person,
      people: [for (final candidate in names.people) candidate.person],
      paydays: t.paydays,
      salaryByDay: t.salaryByDay,
      loans: balances.lent,
      stillOwed: balances.owed,
      hideStayed: hideStayed,
      categories: _categories.finish(t.first, t.days),
      accounts: _accounts.finish(t.first),
      openedAt: _openings.finish(t.first, t.leaves),
      payGone: _payGone(days, t.first, t.salaryByDay, through),
      places: places,
      bills: bills,
    );
  }
}

bool _positive(double amount) => amount.isFinite && amount > 1e-8;

double _money(double amount) =>
    amount > 0 ? TransactionCategorySplit.toMinorUnits(amount) / 100 : 0;

// Look one place beyond the limit so a shared rank is never cut in half.
int _rankedCount<T>(List<T> ranked, int limit, bool Function(T, T) tied) {
  if (ranked.length >= 4 && tied(ranked.first, ranked[3])) return 0;
  if (ranked.length <= limit) return ranked.length;
  var count = limit;
  while (count > 0 && tied(ranked[count - 1], ranked[limit])) {
    count--;
  }
  return count;
}

Map<int, double> _shift(Map<int, double> days, int first) => {
      for (final entry in days.entries) entry.key - first: entry.value,
    };
