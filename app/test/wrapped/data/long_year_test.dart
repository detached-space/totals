import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_home.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year_builder.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/utils/transaction_amounts.dart';

import '../support/odd_years.dart';

Transaction _tx(int day,
        {double amount = 10,
        int? tag,
        bool credit = false,
        int bank = 1,
        String? number = '001234',
        double fee = 0,
        double vat = 0,
        String? name,
        String? source,
        String? ref,
        int hour = 12,
        int minute = 0}) =>
    Transaction(
      reference: ref ?? 't$day',
      type: credit ? 'CREDIT' : 'DEBIT',
      time: DateTime(2026, 1, day + 1, hour, minute).toIso8601String(),
      amount: amount,
      bankId: bank,
      ownerAccountNumber: number,
      receiver: name,
      categoryId: tag,
      serviceCharge: fee,
      vat: vat,
      sourceType: source,
    );

WrappedYear _year(List<Transaction> rows, {DateTime? today}) {
  final builder = WrappedYearBuilder(
    year: 2026,
    today: today ?? DateTime(2027),
    categories: [
      for (var i = 1; i < 9; i++)
        Category(id: i, name: 'Category $i', essential: false),
      const Category(id: 9, name: 'Self', essential: false),
      const Category(
          id: 10, name: 'Misc', essential: false, uncategorized: true),
      const Category(
          id: 11,
          name: 'Salary',
          essential: false,
          builtInKey: 'income_salary'),
    ],
    bankShortNames: const {1: 'CBE', 2: 'telebirr'},
    holderNames: const ['Sara Bekele'],
    netExpenseAmountForTransaction: (tx) => transactionNetExpenseAmount(tx,
        isSelfTransfer: tx.categoryId == 9,
        reimbursedAmount: tx.reference == 'refunded' ? 20 : 0),
    incomeAmountForTransaction: (tx) => tx.amount,
    isSelfTransfer: (tx) => tx.categoryId == 9,
    resolvePrimaryCounterparty: (tx) => tx.receiver,
    accountNumber: (tx) => tx.ownerAccountNumber,
  );
  rows.forEach(builder.add);
  return builder.finish()!;
}

List<Transaction> _base({int start = 0, int count = 60}) =>
    [for (var i = start; i < start + count; i++) _tx(i)];

void main() {
  test('a one-birr day is eligible and sub-birr days cannot set the ratio', () {
    WrappedYear story(double big) => _year([
          _tx(0, amount: .15),
          _tx(1, amount: .99),
          _tx(2, amount: 1),
          _tx(3, amount: big),
          ..._base(start: 4),
        ]);
    expect(story(25).smallestDay, 2);
    expect(story(24.99).smallestDay, isNull);
    expect(
        _year([for (var i = 0; i < 60; i++) _tx(i, amount: .99)]).smallestDay,
        isNull);
  });

  test('Money rounds each payment before each leaf and category is added', () {
    final y = _year([
      for (var i = 0; i < 300; i++)
        _tx(i % 60, amount: 100.004, tag: 1 + i % 3),
      for (var i = 0; i < 60; i++) _tx(i, credit: true, amount: 100.006),
    ]);
    expect(y.spent, 30000);
    expect(y.days.first.spent, 500);
    expect(y.cameIn, closeTo(6000.60, 1e-8));
    expect(y.categories.map((c) => c.total), [10000, 10000, 10000]);
  });

  test('category leaders and the sixth rank are decided before cutting', () {
    WrappedYear story(List<double> amounts) => _year([
          for (var i = 0; i < 60; i++) _tx(i, amount: 0.01),
          for (final (i, amount) in amounts.indexed)
            _tx(i, amount: amount, tag: i + 1),
        ]);
    expect(story(List.filled(7, 100)).categories, isEmpty);
    expect(story([100, 100, 100, 100]).categories, isEmpty);
    expect(story([100, 100, 100, 99.99]).categories.where((c) => !c.isRest),
        hasLength(4));
    final tied = story([70, 60, 50, 40, 30, 20, 20]);
    expect(tied.categories.where((c) => !c.isRest), hasLength(5));
    expect(tied.categories.last.total, closeTo(40.60, 1e-8));
    expect(
        story([70, 60, 50, 40, 30, 20, 19.99])
            .categories
            .where((c) => !c.isRest),
        hasLength(6));
  });

  test('people keep a joint rank and namesakes get a second initial', () {
    WrappedYear story(List<int> counts) => _year([
          ..._base(),
          for (final (k, count) in counts.indexed)
            for (var i = 0; i < count; i++)
              _tx(i,
                  name: [
                    'Hana Tesfa',
                    'Hana Bekele',
                    'Marta Abebe',
                    'Dawit Alemu',
                    'Liya Selam',
                    'Bini Girma'
                  ][k]),
        ]);
    expect(story(List.filled(6, 9)).people, isEmpty);
    expect(story([9, 9, 9, 9]).people, isEmpty);
    expect(story([9, 9, 9, 8]).people, hasLength(4));
    final tied = story([11, 10, 9, 8, 7, 7]);
    expect(tied.people.map((p) => p.name),
        ['Hana T.', 'Hana B.', 'Marta', 'Dawit']);
    expect(tied.person, same(tied.people.first));
    expect(story([11, 10, 9, 8, 7, 6]).people, hasLength(5));
  });

  test('fees include unassigned payments in reporting and coverage', () {
    WrappedYear story(int missing, {double fee = 0}) => _year([
          for (var i = 0; i < 60; i++)
            _tx(i, fee: 1, number: i.isEven ? '001234' : '005678'),
          for (var i = 0; i < missing; i++)
            _tx(i, bank: 2, number: null, fee: i == 0 ? fee : 0),
        ]);
    expect(story(15).fees, 60);
    expect(story(16).fees, 0);
    expect(story(120, fee: 100).fees, 0);
    expect(story(15, fee: 1).fees, 60);
    expect(story(15, fee: 1.01).fees, 0);
    expect(story(15, fee: 1.01).accounts, hasLength(2));
  });

  test('non-outgoing rows affect only the comparison with Money', () {
    WrappedYear story(double creditFee) => _year([
          for (var i = 0; i < 60; i++)
            _tx(i, fee: 1, number: i.isEven ? '001234' : '005678'),
          _tx(0, credit: true, fee: creditFee),
          _tx(0, bank: 100, fee: .25),
        ]);
    expect(story(.75).fees, 60);
    expect(story(.76).fees, 0);
  });

  test('fees on the ninth account can only be missing up to one birr', () {
    WrappedYear story(double last) => _year([
          for (var i = 0; i < 60; i++) _tx(i, fee: 1),
          for (var b = 2; b <= 8; b++)
            for (var i = 0; i < 3; i++) _tx(i, bank: b, fee: 1),
          _tx(0, bank: 9, fee: last),
        ]);
    expect(story(1).accounts, hasLength(8));
    expect(story(1).fees, 81);
    expect(story(1.01).fees, 0);
    expect(story(120).fees, 0);
  });

  test('only a real two-hour peak counts, including across midnight', () {
    WrappedYear story(List<int> hours) => _year([
          for (final (i, hour) in hours.indexed)
            _tx(i, hour: hour, minute: 15, source: 'sms')
        ]);
    expect(story([for (var i = 0; i < 72; i++) i % 24]).openedAt, isEmpty);
    expect(story([for (var i = 0; i < 60; i++) i.isEven ? 6 : 12]).openedAt,
        isEmpty);
    WrappedYear border(int n) => story([
          for (var i = 0; i < n; i++) i.isEven ? 23 : 0,
          for (var i = n; i < 100; i++) 2 + i % 20,
        ]);
    expect(border(17).openedAt, isEmpty);
    final y = border(18);
    expect(y.openedAt, hasLength(100));
    expect((y.peakFromHour, y.peakToHour, y.peakLeaves), (23, 1, 18));
    expect(y.withoutNames().peakLeaves, 18);
    expect(const WrappedSwitch(hiddenScenes: {'hour'}).apply(y)!.peakLeaves, 0);
    final sameHour = story(List.filled(60, 0));
    expect((sameHour.peakFromHour, sameHour.peakToHour, sameHour.peakLeaves),
        (23, 1, 60));
  });

  test(
      'only strictly later debits count on payday, and day three is the minimum',
      () {
    WrappedYear story(int hour, int after) => _year([
          for (var i = 0; i < 90; i++) _tx(i, amount: 1, credit: true),
          for (var i = 0; i < 20; i++) _tx(5 + i),
          for (final day in [0, 31, 60]) ...[
            _tx(day, amount: 550, hour: hour),
            _tx(day + after, amount: 500),
            _tx(day, credit: true, amount: 1000, tag: 11, hour: 20),
          ],
        ]);
    expect(story(8, 2).payGone, [3, 3, 3, 3]);
    expect(story(20, 2).payGone, [3, 3, 3, 3]);
    expect(story(21, 2).payGone, isEmpty);
    expect(story(8, 1).payGone, isEmpty);
  });

  test('salary instalments combine through day ten, including across months',
      () {
    WrappedYear story(int gap) => _year([
          ..._base(count: 125),
          for (final day in [27, 56, 86]) ...[
            _tx(day + gap, credit: true, amount: 60, tag: 11, hour: 8),
            _tx(day, credit: true, amount: 60, tag: 11, hour: 8),
          ],
        ]);
    final y = story(10);
    expect(y.paydays, [27, 56, 86]);
    expect(y.salaryByDay.values, [120, 120, 120]);
    expect(y.payGone, [2, 3, 5, 6]);
    expect(story(11).paydays, hasLength(6));
    expect(story(11).payGone.last, 3);
  });

  test('pay cycles use only the salary split and exclude unrelated income', () {
    final payments = [
      ..._base(count: 90),
      for (final day in [0, 31, 60]) ...[
        _tx(day, amount: 1000, credit: true, hour: 8)
            .copyWith(categorySplits: const [
          TransactionCategorySplit(categoryId: 11, amountMinor: 10000),
          TransactionCategorySplit(categoryId: 1, amountMinor: 90000),
        ]),
        _tx(day, amount: 600, credit: true),
      ],
    ];
    final y = _year(payments);
    final home = WrappedHome(profile: 1, year: 2026, today: DateTime(2027));
    for (final tx in payments) {
      home.add(tx.copyWith(profileId: 1), DateTime.parse(tx.time!),
          spent: tx.type == 'DEBIT' ? tx.amount : 0,
          income: tx.type == 'CREDIT' ? tx.amount : 0,
          salaryId: 11);
    }
    expect(home.cover!.salaryByDay, y.salaryByDay);
    expect(y.cameIn, 4800);
    expect(y.salaryByDay, {0: 100, 31: 100, 60: 100});
    expect(y.payGone, [2, 3, 4, 5]);
    expect(y.withoutNames().salaryByDay, y.salaryByDay);
    expect(const WrappedSwitch(hiddenScenes: {'income'}).apply(y)!.salaryByDay,
        isEmpty);
  });

  test('an incomplete third cycle cannot send the first petal backwards', () {
    final y = _year([
      for (var i = 0; i < 90; i++) _tx(i, credit: true),
      for (final day in [0, 31, 60])
        _tx(day, credit: true, tag: 11, amount: 800, hour: 8),
      for (var i = 0; i < 20; i++) _tx(10 + i, amount: 1),
      _tx(0, amount: 400),
      _tx(39, amount: 400),
      _tx(70, amount: 100),
    ]);
    expect(y.payGone, [5, 5, 5, 5]);
  });

  test('the first smallest leaf must be at most a twenty-fifth of the peak',
      () {
    WrappedYear story(double peak) => _year([
          _tx(154, credit: true),
          _tx(155, amount: peak),
          ..._base(start: 156),
        ]);
    expect(story(250).smallestDay, 2);
    expect(story(249.99).smallestDay, isNull);
  });

  test('three filed categories covering exactly 60 percent of spending', () {
    WrappedYear story(int filed, int categories) => _year([
          for (var i = 0; i < 60; i++)
            _tx(i,
                tag: i < filed
                    ? 1 + i % categories
                    : i.isEven
                        ? 10
                        : null),
        ]);
    final y = story(36, 3);
    expect(y.categories.map((c) => c.total), [120, 120, 120, 240]);
    expect(y.categories.last.isRest, isTrue);
    expect(story(35, 3).categories, isEmpty);
    expect(story(60, 2).categories, isEmpty);
    expect(story(60, 3).categories, hasLength(3));
  });

  test('six leaders and the rest reconcile every leaf, including net splits',
      () {
    final split = _tx(154, amount: 100, fee: 3, vat: .45, ref: 'refunded')
        .copyWith(categorySplits: const [
      TransactionCategorySplit(categoryId: 1, amountMinor: 7000),
      TransactionCategorySplit(categoryId: 2, amountMinor: 3000),
    ]);
    final y = _year([
      split,
      _tx(155, amount: 999, tag: 9, fee: 100),
      _tx(156, amount: 1.234, tag: 99),
      for (var i = 1; i <= 60; i++) _tx(156 + i, tag: 1 + i % 8),
    ]);
    expect(y.days.first.date, DateTime(2026, 6, 4));
    expect(y.categories, hasLength(7));
    expect(y.categories.last.isRest, isTrue);
    final byName = {for (final c in y.categories) c.name: c.paid};
    expect(byName['Category 1']![0], closeTo(58.41, 1e-8));
    expect(byName['Category 2']![0], closeTo(25.04, 1e-8));
    expect(byName['Fees & VAT']![1], 100);
    expect(y.categories.last.paid[2], 1.23);
    final totals = y.categories.take(6).map((c) => c.total).toList();
    expect(totals, [...totals]..sort((a, b) => b.compareTo(a)));
    expect(y.categories.fold<double>(0, (s, c) => s + c.total),
        closeTo(y.spent, 1e-8));
    for (final (i, day) in y.days.indexed) {
      expect(y.categories.fold<double>(0, (s, c) => s + (c.paid[i] ?? 0)),
          closeTo(day.spent ?? 0, 1e-8));
    }
  });

  test('the largest payment needs SMS evidence on three quarters of leaves',
      () {
    WrappedYear story(int messages) => _year([
          for (var i = 0; i < 60; i++)
            _tx(154 + i, source: i < messages ? 'sms' : null),
          _tx(154, amount: 30, source: 'sms').copyWith(
              time: DateTime(2026, 6, 4, 23, 59).toUtc().toIso8601String()),
          _tx(155, amount: 30, source: 'sms', hour: 0, minute: 1),
          _tx(156, amount: 30, source: 'sms')
              .copyWith(time: DateTime(2026, 6, 6, 0, 0, 12).toIso8601String()),
          _tx(157, amount: 30, source: 'sms', hour: 0),
          _tx(158, amount: 30, ref: 'manual_7_4'),
          _tx(159, amount: 30, bank: 100, ref: 'cash_manual_2'),
          _tx(160, amount: 30, source: 'import'),
          _tx(161, amount: 30, hour: 18).copyWith(sourceMessageId: '123'),
          _tx(162, amount: 30, hour: 6)
              .copyWith(sourceFingerprint: 'fingerprint'),
        ]);
    final times = story(49).openedAt;
    expect(times, hasLength(45));
    expect(times[0], 1439);
    expect(times[1], 1);
    expect(times[2], 0);
    expect(times[7], 1080);
    expect(times[8], 360);
    for (final day in [3, 4, 5, 6, 49]) {
      expect(times.containsKey(day), isFalse);
    }
    expect(story(48).openedAt, isEmpty);
  });

  test('three people with three days each, ranked by days then total', () {
    WrappedYear story(int thirdDays, {bool more = false}) => _year([
          ..._base(),
          for (final (name, n, amount) in [
            ('Sara Bekele', 30, 20.0),
            ('Bole Cafe', 25, 20.0),
            ('Ato CBE', 19, 20.0),
            ('Hana Tesfa', 9, 2.0),
            ('Marta Girma', 3, 10.0),
            ('Liye Bekele', thirdDays, 15.0),
            if (more) ...[
              ('Addis Alemu', 5, 1.0),
              ('Bini Tesfa', 5, 2.0),
              ('Meron Tesfa', 4, 2.0)
            ],
          ])
            for (var i = 0; i < n; i++) _tx(i, name: name, amount: amount),
          _tx(0, name: 'Liye Bekele', amount: 3),
        ]);
    final y = story(3);
    expect(y.people.map((p) => p.name), ['Hana', 'Liye', 'Marta']);
    expect(y.people.first, same(y.person));
    expect(y.people[1].paid[0], 18);
    expect(story(2).people, isEmpty);
    expect(story(3, more: true).people.map((p) => p.name),
        ['Hana', 'Bini', 'Addis', 'Meron', 'Liye']);
    final tied = _year([
      ..._base(),
      for (final name in ['Alem Tesfa', 'Marta Abebe', 'Dawit Abebe'])
        for (var i = 0; i < 8; i++) _tx(i, name: name),
    ]);
    expect(tied.person, isNull);
    expect(tied.people, hasLength(3));
  });

  test('two accounts at a bank need three distinct days on the second', () {
    WrappedYear story(int days) => _year([
          ..._base(start: 154),
          for (var i = days - 1; i >= 0; i--)
            _tx(154 + i, credit: true, number: '009876'),
          _tx(154, number: '009876', tag: 9),
          for (var i = 0; i < 20; i++) ...[
            _tx(154 + i, number: null),
            _tx(154 + i, bank: 100, number: 'CASH'),
          ],
        ]);
    expect(story(2).accounts, isEmpty);
    final accounts = story(3).accounts;
    expect(accounts.map((a) => a.bank), ['CBE', 'CBE']);
    expect(accounts.map((a) => a.ending), ['1234', '9876']);
    expect(accounts.last.days, [0, 1, 2]);
    final many = _year([
      ..._base(),
      for (var b = 2; b <= 10; b++)
        for (var i = 0; i < 12 - b; i++) _tx(i, bank: b, tag: 9),
    ]);
    expect(many.accounts, hasLength(8));
    expect(many.accounts.last.days, hasLength(4));
    expect(many.accounts.every((a) => a.ending == null), isTrue);
    expect(_year(_base()).accounts, isEmpty);
  });

  test('fees need 20% reporting per bank, 80% coverage, and 50 birr', () {
    WrappedYear story({int first = 40, int reported = 8, double extra = 2}) =>
        _year([
          for (var i = 0; i < 60; i++) _tx(i, credit: true),
          for (var i = 0; i < 50; i++)
            _tx(i ~/ 2,
                bank: i < first ? 1 : 2,
                number: i < first && i.isOdd ? '005678' : '001234',
                fee: i < reported ? 5 : 0,
                vat: i < reported ? 1 : 0,
                tag: i == 0 ? 9 : null),
          _tx(0, bank: 100),
          _tx(0, bank: 2, fee: extra, ref: 'remaining'),
          _tx(-1, fee: 100),
          _tx(365, fee: 100),
        ]);
    final y = story(first: 41, reported: 9, extra: 0);
    expect(y.fees, 54);
    expect(y.accounts.first.fees[0], 6);
    expect(y.accounts[1].fees[0], 6);
    expect(y.accounts.last.ending, isNull);
    expect(story(first: 40, reported: 9).fees, 0);
    expect(story(first: 41, reported: 8, extra: 20).fees, 0);
    expect(
        story(first: 41, reported: 9, extra: 0)
            .accounts
            .expand((a) => a.fees.values)
            .reduce((a, b) => a + b),
        y.fees);
  });

  test('one account keeps one fee sum per day across payments and transfers',
      () {
    final y = _year([
      ..._base(),
      for (var i = 0; i < 12; i++) _tx(i, fee: 4),
      _tx(0, tag: 9, fee: 3, vat: .45),
      _tx(0, fee: 2, vat: .30),
      for (var i = 0; i < 3; i++) _tx(i, bank: 2, credit: true),
      for (var i = 12; i < 15; i++) _tx(i, fee: 1),
    ]);
    expect(y.accounts.first.fees[0], closeTo(9.75, 1e-8));
    expect(y.fees, closeTo(56.75, 1e-8));
  });

  test('exact coverage and sum include fees at banks below a fifth', () {
    WrappedYear story(double last) => _year([
          for (var i = 0; i < 60; i++) _tx(i, credit: true),
          for (var i = 0; i < 50; i++)
            _tx(i,
                bank: i < 40 ? 1 : 2,
                fee: i < 8
                    ? 6
                    : i == 49
                        ? last
                        : 0),
        ]);
    expect(story(2).fees, 50);
    expect(story(2).accounts.last.fees, {49: 2});
    expect(story(1.99).accounts.every((a) => a.fees.isEmpty), isTrue);
  });

  test(
      'pay counts payday as day one, excludes other credits and stops at the next',
      () {
    WrappedYear story(int reached) => _year([
          for (var i = 0; i < 90; i++) _tx(154 + i),
          for (var i = 0; i < 3; i++) ...[
            _tx(154 + 30 * i,
                credit: true, tag: 11, hour: 8, amount: i < reached ? 80 : 602),
            _tx(154 + 30 * i, credit: true, amount: 10000),
          ],
        ], today: DateTime(2026, 1, 154 + 90));
    final y = story(2);
    expect(y.complete, isFalse);
    expect(y.paydays, [0, 30, 60]);
    expect(y.payGone, [1, 2, 3, 4]);
    expect(story(1).payGone, isEmpty);
    expect(story(0).payGone, isEmpty);
    expect(
        _year([
          ..._base(),
          for (final day in [1, 31]) _tx(day, credit: true, tag: 11)
        ]).payGone,
        isEmpty);
  });

  test(
      'medians round half-days up, unknown or future spending cannot finish a pay',
      () {
    WrappedYear story(int secondPay) => _year([
          ..._base(count: 25),
          ..._base(start: 61, count: 50),
          _tx(0, credit: true, amount: 560, tag: 11, hour: 8),
          _tx(65, credit: true, amount: secondPay.toDouble(), tag: 11, hour: 8),
          _tx(95, credit: true, amount: 80, tag: 11, hour: 8),
        ], today: DateTime(2026, 1, 99));
    final y = story(140);
    expect(y.days[30].spent, isNull);
    expect(y.days[99].spent, isNull);
    expect(y.payGone, [2, 3, 5, 6]);
    expect(story(800).payGone, isEmpty);
  });

  test(
      'all optional scenes can be switched independently and names stay hidden',
      () {
    final y = fullYear();
    final hidden = y.withoutNames();
    expect(
        hidden.places.map((p) => p.name), y.places.map((p) => p.area).toSet());
    expect(hidden.people, isEmpty);
    expect(hidden.person, isNull);
    expect(hidden.billFriends, y.billFriends);
    expect(hidden.accounts, y.accounts);
    final present = <String, bool Function(WrappedYear)>{
      'smallestDay': (y) => y.smallestDay != null,
      'categories': (y) => y.categories.isNotEmpty,
      'places': (y) => y.places.isNotEmpty,
      'hour': (y) => y.openedAt.isNotEmpty,
      'people': (y) => y.people.isNotEmpty,
      'shared': (y) => y.bills.isNotEmpty,
      'accounts': (y) => y.accounts.isNotEmpty,
      'fees': (y) => y.fees > 0,
      'pay': (y) => y.payGone.isNotEmpty,
    };
    for (final scene in present.keys) {
      final changed = WrappedSwitch(hiddenScenes: {scene}).apply(y)!;
      expect(changed.spent, y.spent);
      for (final entry in present.entries) {
        expect(entry.value(changed),
            entry.key != scene && !(scene == 'accounts' && entry.key == 'fees'),
            reason: '$scene / ${entry.key}');
      }
      if (scene == 'smallestDay') {
        expect(changed.withoutNames().smallestDay, isNull);
      }
    }
    expect(const WrappedSwitch(hiddenScenes: {'income'}).apply(y)!.payGone,
        isEmpty);
  });

  test('film fixtures cover minimal and oversized lists', () {
    final small = minimalYear(), large = largeYear();
    expect(small.leaves, 20);
    expect(small.openedAt, hasLength(15));
    expect(large.accounts, hasLength(8));
    expect(large.places, hasLength(40));
    expect(large.bills, hasLength(60));
    expect(large.bills.map((b) => b.people), contains(9));
    expect(large.people.map((p) => p.paid.length), [90, 90, 90, 90, 90]);
    expect(large.categories.first.total, greaterThan(large.spent * .99));
  });
}
