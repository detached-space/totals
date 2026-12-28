import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year_builder.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/utils/loan_debt_utils.dart';

import '../support/odd_years.dart';

final _jan = DateTime(2026);
Transaction _tx(
  int i, {
  String? ref,
  String? to,
  double amount = 10,
  double fee = 0,
  bool credit = false,
  int? tag,
  int bank = 1,
}) =>
    Transaction(
      reference: ref ?? 'tx$i',
      time: DateTime(2026, 1, 1 + i, 12).toIso8601String(),
      amount: amount,
      type: credit ? 'CREDIT' : 'DEBIT',
      receiver: to,
      categoryId: tag,
      bankId: bank,
      serviceCharge: fee,
    );

List<Transaction> _base([int from = 0, int count = 60]) => [
      for (var i = from; i < from + count; i++) _tx(i),
    ];

WrappedYear? _build(
  List<Transaction> all, {
  DateTime? today,
  List<String> me = const [],
  List<LoanDebtEntry> loans = const [],
  List<LoanDebtRepayment> payments = const [],
}) {
  final builder = WrappedYearBuilder(
    year: 2026,
    today: today ?? DateTime(2027, 2),
    netExpenseAmountForTransaction: (tx) =>
        (tx.categoryId == 9 ? 0.0 : tx.amount) + tx.serviceCharge!,
    incomeAmountForTransaction: (tx) => tx.amount,
    resolvePrimaryCounterparty: (tx) => tx.receiver ?? tx.creditor,
    isSelfTransfer: (tx) => tx.categoryId == 9,
    holderNames: me,
    bankNames: [
      'Examplebank',
      'QRS',
      'Addis International Bank',
      'Berhan Bank',
      'Enat Bank',
      'Awash',
    ],
    categories: const [
      Category(
          id: 1, name: 'Pay', essential: false, builtInKey: 'income_salary'),
      Category(
          id: 2, name: 'Debt', essential: false, builtInKey: 'income_debt'),
      Category(
          id: 3,
          name: 'Returned',
          essential: false,
          builtInKey: 'income_repayment'),
      Category(
          id: 4, name: 'Loan', essential: false, builtInKey: 'expense_loan'),
      Category(id: 5, name: 'Salary', essential: false),
    ],
    loans: loans,
    repayments: payments,
  );
  all.forEach(builder.add);
  return builder.finish();
}

LoanDebtEntry _loan(
  String ref, {
  LoanDebtStatus status = LoanDebtStatus.active,
  DateTime? resolved,
  double? principal,
  String name = 'Liya',
  LoanDebtDirection direction = LoanDebtDirection.lent,
}) =>
    LoanDebtEntry(
      transactionReference: ref,
      personName: name,
      direction: direction,
      principalAmount: principal,
      status: status,
      resolvedAt: resolved,
      createdAt: _jan,
      updatedAt: _jan,
    );

LoanDebtRepayment _paid(String ref, double amount, {String loan = 'lent'}) =>
    LoanDebtRepayment(
      loanDebtTransactionReference: loan,
      repaymentTransactionReference: ref,
      appliedAmount: amount,
      createdAt: _jan,
      updatedAt: _jan,
    );

void main() {
  test('the approved sample round trips without changing the story', () {
    final y = sampleYear();
    expect(y.spent, 561900);
    expect(y.cameIn.round(), 684200);
    expect([y.leaves, y.quietDays, y.loansBack, y.paydays.length],
        [312, 53, 9, 12]);
    expect(y.person!.total, 46800);
    expect(y.days[y.biggestDay!].date, DateTime(2026, 3, 14));
  });

  test('invented years have usable places for every event', () {
    for (final y in [
      ...oddYears().values,
      for (var i = 0; i < 32; i++) randomYear(i)
    ]) {
      for (final day in y.paydays) {
        expect(y.days[day].cameIn, greaterThan(0));
      }
      for (final day in y.person?.paid.keys ?? <int>[]) {
        expect(y.days[day].spent, greaterThan(0));
      }
      for (final l in y.loans) {
        expect(y.days[l.lentOn].spent, greaterThanOrEqualTo(l.birr));
        if (l.isBack) {
          expect(l.backOn, inInclusiveRange(l.lentOn, y.days.length - 1));
        }
      }
    }
    expect(oddYears()['20 leaves']!.leaves, 20);
    expect(oddYears()['365 leaves']!.quietDays, 0);
    expect(randomYear(11).spent, randomYear(11).spent);
  });

  test('no history or unreadable dates give no story', () {
    expect(_build([]), isNull);
    expect(_build([_tx(0).copyWith(time: 'bad date')]), isNull);
  });
  test('59 known days are too few', () {
    expect(_build(_base(0, 59)), isNull);
  });
  test('19 spending days are too few even with daily income', () {
    expect(
        _build([
          ..._base(0, 19),
          for (var i = 19; i < 65; i++) _tx(i, credit: true)
        ]),
        isNull);
  });
  test('exactly 60 known days and 20 leaves pass', () {
    final y = _build(
        [..._base(0, 20), _tx(40, credit: true), _tx(59, credit: true)])!;
    expect([y.leaves, y.quietDays], [20, 40]);
    expect(y.days.last.spent, isNull);
  });
  test('first incoming payment starts the list and changes event indices', () {
    final y = _build([_tx(154, credit: true), ..._base(156)])!;
    expect(y.days.first.date, DateTime(2026, 6, 4));
    expect(y.biggestDay, 2);
    expect(y.days.last.date, DateTime(2026, 12, 31));
  });
  test('30 silent days are quiet, all 31 are unknown', () {
    final y = _build([..._base(), _tx(90), _tx(122)])!;
    expect(y.quietDays, 30);
    expect(y.days.sublist(91, 122).every((d) => !d.isKnown), isTrue);
    expect(y.days[122].spent, 10);
  });
  test('a silence across New Year is measured as one gap', () {
    final y = _build([_tx(-20), ..._base(12), _tx(350), _tx(370)])!;
    expect(y.days.first.spent, isNull);
    expect(y.days.last.spent, 0);
  });
  test('today counts but tomorrow is unknown even with a dated payment', () {
    final y = _build(_base(0, 90), today: DateTime(2026, 3, 1))!;
    expect(y.complete, isFalse);
    expect(y.days[59].spent, 10);
    expect(y.days[60].spent, isNull);
  });
  test('UTC timestamps use the local date', () {
    final time = DateTime(2026, 1, 9, 0, 1).toUtc().toIso8601String();
    final y = _build([..._base(), _tx(0, amount: 50).copyWith(time: time)])!;
    expect(y.biggestDay, 8);
  });
  test('no early rounding of money, but floating point residue is quiet', () {
    final y = _build([
      ..._base(),
      _tx(60, amount: 1e-12),
      _tx(61, amount: -.0001),
      _tx(62, amount: 1.234)
    ])!;
    expect(y.days.skip(60).take(3).map((d) => d.spent), [0, 0, 1.234]);
  });
  test('a leap year includes February 29 and December 31', () {
    final builder = WrappedYearBuilder(
        year: 2028,
        today: DateTime(2029),
        netExpenseAmountForTransaction: (tx) => tx.amount,
        incomeAmountForTransaction: (tx) => tx.amount,
        isSelfTransfer: (_) => false,
        resolvePrimaryCounterparty: (_) => null);
    for (var i = 0; i < 366; i++) {
      builder.add(
          _tx(i).copyWith(time: DateTime(2028, 1, i + 1).toIso8601String()));
    }
    final y = builder.finish()!;
    expect(y.days.length, 366);
    expect(y.days[59].date, DateTime(2028, 2, 29));
    expect(y.complete, isTrue);
  });
  test('one, two and three names unite when only one spelling fits', () {
    final y = _build([
      ..._base(),
      for (var i = 0; i < 9; i++)
        _tx(i, to: ['Hana', 'HANA  TESFAYE', 'W/ro Hana Tesfaye Bekele'][i % 3])
    ])!;
    expect(y.person!.name, 'Hana');
    expect(y.person!.paid.length, 9);
  });
  test('a shared first name never joins two people', () {
    final y = _build([
      ..._base(),
      for (var i = 0; i < 12; i++)
        _tx(i, to: ['Hana', 'Hana Tesfaye', 'Hana Girma'][i % 3])
    ])!;
    expect(y.person, isNull);
  });
  test('an uncorroborated single word could be a shop', () {
    expect(_build([for (var i = 0; i < 60; i++) _tx(i, to: 'Horizon')])!.person,
        isNull);
  });
  test('bank words can be part of a full personal name', () {
    for (final name in [
      'Addis Alemu',
      'Enat Bekele',
      'Berhan Tadesse',
      'Alemu Awash',
    ]) {
      final y = _build([for (var i = 0; i < 60; i++) _tx(i, to: name)])!;
      expect(y.person?.name, name.split(' ').first);
      expect(y.biggestDayTo?.name, y.person!.name);
    }
  });
  test('multiple payments on seven days do not count as eight', () {
    expect(
        _build([
          ..._base(),
          for (var i = 0; i < 40; i++) _tx(i % 7, to: 'Ato Dawit')
        ])!
            .person,
        isNull);
  });
  test('eight days count and amounts are added within each day', () {
    final y = _build([
      ..._base(),
      for (var i = 0; i < 16; i++) _tx(i % 8, to: 'Ato Dawit')
    ])!;
    expect(y.person!.name, 'Dawit');
    expect(y.person!.paid[0], 20);
  });
  test('more days beat more birr, then birr break a tie', () {
    final txs = [
      ..._base(),
      for (var i = 0; i < 9; i++) _tx(i, to: 'Liya Alemu'),
      for (var i = 0; i < 8; i++) _tx(i, to: 'Bini Tesfa', amount: 400)
    ];
    expect(_build(txs)!.person!.name, 'Liya');
    expect(_build([...txs, _tx(10, to: 'Bini Tesfa')])!.person!.name, 'Bini');
  });
  test('a tie on both days and birr leaves both people unnamed', () {
    final y = _build([
      ..._base(),
      for (final name in ['Hana Tesfa', 'Dawit Alem'])
        for (var i = 0; i < 8; i++) _tx(i, to: name),
    ])!;
    expect(y.person, isNull);
  });
  test('holders stay out with titles, reordered, shortened and joined words',
      () {
    for (final name in [
      'MR. TESFA  BEKELE',
      'Bekele Tesfa',
      'Ato Bekele',
      'TesfaBekele',
      'Bekele Tesfa Adugna'
    ]) {
      final y = _build([for (var i = 0; i < 60; i++) _tx(i, to: name)],
          me: ['Dr. Tesfa Bekele Adugna'])!;
      expect(y.person, isNull, reason: name);
      expect(y.biggestDayTo, isNull, reason: name);
    }
  });
  test('businesses, services, codes and placeholders never become names', () {
    for (final name in [
      'Selam Cafe',
      'Selam P.L.C.',
      'Sena Shop',
      'Hana Wallet',
      'Hana Minimart',
      'Marta Stationery',
      'Dawit Butchery',
      'Selam Pastry',
      'Bole Agent',
      'Dashen Bank SC',
      'Ato Enat',
      'Ato Berhan',
      'Addis International',
      'Awash Mobile',
      'Ethio Telecom',
      'CBEBirr subscriber',
      'Addis Water',
      'Electric Utility',
      'Aster School',
      'QRS Mobile',
      'UNKNOWN',
      '251911000000',
      'A1234',
      'Hana (09***123)',
      'Telebirr',
      'ብርሃን ሱቅ',
      'ATM Withdrawal',
      'Disaster Risk Management Fund'
    ]) {
      final y = _build([for (var i = 0; i < 60; i++) _tx(i, to: name)])!;
      expect(y.person, isNull, reason: name);
      expect(y.biggestDayTo, isNull, reason: name);
    }
  });
  test('manual notes, cash and own account fees are never named', () {
    for (final tx in [
      _tx(0, ref: 'manual_1_1'),
      _tx(0, ref: 'cash_manual_1'),
      _tx(0, bank: 100),
      _tx(0, tag: 9, fee: 10)
    ]) {
      final y = _build([
        for (var i = 0; i < 60; i++)
          tx.copyWith(receiver: 'Hana Tesfa', time: _tx(i).time)
      ])!;
      expect(y.leaves, 60);
      expect(y.person, isNull);
      expect(y.biggestDayTo, isNull);
    }
  });
  test('the largest day can go entirely to one person in two payments', () {
    final y = _build(
        [..._base(1), _tx(0, to: 'Ato Dawit'), _tx(0, to: 'DAWIT ALEM')])!;
    expect(y.biggestDayTo!.name, 'Dawit');
    expect(y.biggestDayTo!.gotAll, isTrue);
  });
  test('80 percent is mostly, 79 percent is unnamed', () {
    WrappedRecipient? recipient(double amount) => _build([
          ..._base(1),
          _tx(0, to: 'Ato Dawit', amount: amount),
          _tx(0, amount: 100 - amount)
        ])!
            .biggestDayTo;
    expect(recipient(80)!.gotAll, isFalse);
    expect(recipient(79), isNull);
  });
  test('merchant receipts rule out a person even with a plausible name', () {
    for (final link in [
      'https://example.invalid/BranchReceipt/abc',
      'https://example.invalid/receipt?voucher=abc',
    ]) {
      final y = _build([
        for (var i = 0; i < 60; i++)
          _tx(i, to: 'Hana Tesfaye').copyWith(transactionLink: link),
      ])!;
      expect(y.person, isNull);
      expect(y.biggestDayTo, isNull);
    }
  });
  test('fees do not belong to the person', () {
    final y =
        _build([for (var i = 0; i < 60; i++) _tx(i, to: 'Ato Dawit', fee: 1)])!;
    expect(y.person!.total, 600);
    expect(y.spent, 660);
    expect(y.biggestDayTo!.gotAll, isFalse);
  });

  test('salary needs three months, not just three credits or a matching label',
      () {
    final txs = [
      ..._base(),
      for (final i in [1, 2, 40, 40]) _tx(i, tag: 1, credit: true),
      _tx(70, tag: 5, credit: true)
    ];
    expect(_build(txs)!.paydays, isEmpty);
    expect(_build([...txs, _tx(70, tag: 1, credit: true)])!.paydays,
        [1, 2, 40, 70]);
  });
  test('debt and linked or tagged repayments all count towards income', () {
    final y = _build([
      ..._base(),
      _tx(1, credit: true, tag: 2),
      _tx(2, credit: true, tag: 3),
      _tx(3, credit: true, ref: 'return'),
      _tx(4, credit: true, amount: 4)
    ], payments: [
      _paid('return', 10)
    ])!;
    expect(y.cameIn, 34);
    expect(y.stillOwed, 10);
  });
  test('a split salary keeps the whole provider amount', () {
    final y = _build([
      ..._base(),
      _tx(3, credit: true).copyWith(categorySplits: const [
        TransactionCategorySplit(categoryId: 1, amountMinor: 700),
        TransactionCategorySplit(categoryId: 2, amountMinor: 300),
      ])
    ])!;
    expect(y.cameIn, 10);
  });

  test('only outstanding principal borrowed during the year is still owed', () {
    final y = _build([
      ..._base(),
      _tx(-1, credit: true, ref: 'old', tag: 2),
      _tx(2, credit: true, ref: 'unassigned', tag: 2, amount: 40),
      _tx(3, credit: true, ref: 'borrowed', tag: 2, amount: 100),
      _tx(4, credit: true, ref: 'surplus', tag: 3, amount: 80),
      _tx(5, credit: true, ref: 'stale'),
      _tx(6, credit: true, ref: 'cleared', tag: 2),
      _tx(7, credit: true, ref: 'almost', tag: 2),
      _tx(364, ref: 'partial', amount: 60),
      _tx(365, ref: 'late', amount: 50),
      _tx(20, ref: 'overpaid', amount: 12),
      _tx(21, ref: 'near', amount: 9.996),
    ], loans: [
      for (final ref in ['borrowed', 'stale'])
        _loan(ref, direction: LoanDebtDirection.borrowed),
      _loan('surplus', direction: LoanDebtDirection.borrowed, principal: 12),
    ], payments: [
      _paid('partial', 50, loan: 'borrowed'),
      _paid('late', 50, loan: 'borrowed'),
      _paid('missing', 12, loan: 'surplus'),
      _paid('overpaid', 12, loan: 'cleared'),
      _paid('near', 9.996, loan: 'almost'),
    ])!;
    expect(y.stillOwed, 40 + 50 + 12);
    expect(y.loans, isEmpty);
  });

  test('manual settlement and forgiveness respect the story cutoff', () {
    for (final status in [LoanDebtStatus.settled, LoanDebtStatus.forgiven]) {
      WrappedYear story(DateTime today) => _build(
          [
            ..._base(),
            _tx(1, ref: 'a', credit: true, tag: 2, amount: 100),
            _tx(2, ref: 'b', credit: true, tag: 2, amount: 200),
          ],
          today: today,
          loans: [
            _loan('a',
                direction: LoanDebtDirection.borrowed,
                status: status,
                resolved: DateTime(2026, 12, 31)),
            _loan('b',
                direction: LoanDebtDirection.borrowed,
                status: status,
                resolved: DateTime(2027)),
          ])!;
      expect(story(DateTime(2026, 9)).stillOwed, 300);
      expect(story(DateTime(2027, 2)).stillOwed, 200);
    }
  });
  test('hiding other scenes or names cannot turn borrowing into savings', () {
    final y = _build([
      ..._base(),
      _tx(1, ref: 'debt', credit: true, tag: 2, amount: 1000),
      _tx(2, ref: 'pay', credit: true, tag: 1, amount: 610),
    ])!;
    expect(y.stayed, 1010);
    for (final copy in [
      y,
      y.withoutNames(),
      const WrappedSwitch(hiddenScenes: {'loans'}).apply(y)!,
    ]) {
      expect(copy.stillOwed, 1000);
      expect(copy.hasStayed, isFalse);
    }
  });

  final issued = _tx(4, ref: 'lent', tag: 4, amount: 100);
  final returned = [
    _tx(10, credit: true, ref: 'a', amount: 30),
    _tx(26, credit: true, ref: 'b', amount: 70)
  ];
  final links = [_paid('b', 70), _paid('a', 30)];
  test('Loans and Wrapped share the half-cent settlement tolerance', () {
    LoanDebtBalance balance(double paid) =>
        LoanDebtBalance(issued, null, [_paid('a', paid)]);
    expect(balance(99.996).status, LoanDebtStatus.settled);
    expect(balance(99.994).status, LoanDebtStatus.active);
    expect(balance(102).remainingAmount, 0);
  });
  test('a full return uses the last payment, independent of row order', () {
    final y = _build([..._base(), issued, ...returned],
        loans: [_loan('lent')], payments: links)!;
    expect(y.loans.single.backOn, 26);
    expect(y.cameIn, 100);
  });
  test('forgiven is never back, even with a matching total', () {
    expect(
        _build([..._base(), issued, ...returned],
                loans: [_loan('lent', status: LoanDebtStatus.forgiven)],
                payments: links)!
            .loansBack,
        0);
  });
  test('partial, missing and next-year returns leave an open ring', () {
    for (final more in [
      <Transaction>[],
      [_tx(365, credit: true, ref: 'b')]
    ]) {
      expect(
          _build([..._base(), issued, returned.first, ...more],
                  loans: [_loan('lent')], payments: links)!
              .loansBack,
          0);
    }
  });
  test('manual settlement uses its resolution date only within the year', () {
    WrappedLoan loan(DateTime resolved) => _build([
          ..._base(),
          issued
        ], loans: [
          _loan('lent', status: LoanDebtStatus.settled, resolved: resolved)
        ])!
            .loans
            .single;
    expect(loan(DateTime(2026, 1, 15)).backOn, 14);
    expect(loan(DateTime(2027)).backOn, isNull);
    expect(loan(DateTime(2026, 1, 2)).backOn, isNull);
  });
  test('borrowed, unnamed, untagged and foreign rows are not loans lent', () {
    final y = _build([
      ..._base(),
      issued,
      _tx(1, tag: 4, ref: 'blank'),
      _tx(2, tag: 4, ref: 'borrowed')
    ], loans: [
      _loan('tx3'),
      _loan('missing'),
      _loan('blank', name: ' '),
      _loan('borrowed', direction: LoanDebtDirection.borrowed),
      _loan('lent')
    ])!;
    expect(y.loans.single.birr, 100);
  });
  test('surplus uses its own principal and loans are oldest first', () {
    final y = _build([..._base(), issued],
        loans: [_loan('lent'), _loan('tx3', principal: 4)])!;
    expect(y.loans.map((l) => l.birr), [4, 100]);
  });
  test('20000 payments take under half a second in debug', () {
    final all = [
      for (var i = 0; i < 20000; i++)
        _tx(i % 365,
            ref: 'p$i',
            to: ['Hana Tesfaye', 'Cafe Selam', 'Liya Alemu', null][i % 4],
            credit: i % 7 == 0)
    ];
    final clock = Stopwatch()..start();
    final y = _build(all)!;
    clock.stop();
    expect(y.leaves, 365);
    expect(clock.elapsedMilliseconds, lessThan(500));
  });
}
