import 'dart:async';
import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year_source.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_source_sms.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

import 'memory_database.dart';

class _Messages extends TransactionSourceSmsRepository {
  final queries = <Set<String>>[];
  Future<void> Function()? beforeRead;

  @override
  Future<List<TransactionSourceSms>> getForTransactionReferences(
      Iterable<String> transactionReferences) async {
    queries.add(transactionReferences.toSet());
    final callback = beforeRead;
    beforeRead = null;
    await callback?.call();
    return super.getForTransactionReferences(transactionReferences);
  }
}

class _BusyProvider extends TransactionProvider {
  @override
  final allTransactions = List.generate(
      20000,
      (i) => Transaction(
          reference: 'p$i',
          profileId: 1,
          type: 'DEBIT',
          bankId: 1,
          receiver: i.isEven ? 'Ato Dawit' : 'Hana Tesfaye',
          amount: 1,
          time: DateTime(2026, 1, 1 + i % 365).toIso8601String()));
  @override
  int get dataVersion => 1;
  @override
  Future<void> ensureDataLoaded() async {}

  int scanned = 0;
  int? firstBreak;
  @override
  double netExpenseAmountForTransaction(Transaction transaction) {
    if (++scanned == 1) Timer.run(() => firstBreak = scanned);
    return super.netExpenseAmountForTransaction(transaction);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late TransactionProvider provider;
  late WrappedYearSource source;
  late _Messages messages;

  setUpAll(() {
    dotenv.loadFromString(
        envString: 'SHARED_EXPENSES_URL=https://example.invalid');
    sqfliteFfiInit();
    databaseFactory = WrappedMemoryFactory();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'active_profile_id': 1});
    DataSyncSettingsService.cachedEnabled = false;
    db = await DatabaseHelper.instance.database;
    addTearDown(DatabaseHelper.instance.close);
    await db.insert('banks', {
      'id': 1,
      'name': 'Example Bank',
      'shortName': 'Example',
      'codes': '["Example"]',
      'image': '',
    });
    await db.insert('accounts', {
      'accountNumber': '000001',
      'accountHolderName': 'Liya Selam',
      'bank': 1,
      'profileId': 1,
    });
    final categories = await db.query('categories');
    final salary =
        categories.firstWhere((c) => c['builtInKey'] == 'income_salary')['id'];
    final misc =
        categories.firstWhere((c) => c['builtInKey'] == 'expense_misc')['id'];
    final batch = db.batch();
    for (var i = 0; i < 365; i++) {
      final date = DateTime(2026, 1, i + 1, 11);
      final time = date.toIso8601String();
      if (i % 7 != 4) {
        batch.insert('transactions', {
          'reference': 'purchase$i',
          'bankId': 1,
          'profileId': 1,
          'accountNumber': '000001',
          'type': 'DEBIT',
          'time': time,
          'amount': 100 + i % 29 * 7.25,
          'serviceCharge': 1.25,
          'vat': .19,
          'receiver': i % 3 == 0 ? 'Hana Tesfaye' : 'Liya Selam',
          if (i % 17 == 2) 'categoryId': misc,
        });
      }
      if (i % 5 == 2) {
        batch.insert('transactions', {
          'reference': 'cash$i',
          'bankId': 100,
          'profileId': 1,
          'type': 'DEBIT',
          'time': time,
          'amount': 40,
          'receiver': 'Lunch',
        });
      }
      if (date.day == 25) {
        batch.insert('transactions', {
          'reference': 'pay$i',
          'bankId': 1,
          'profileId': 1,
          'accountNumber': '000001',
          'type': 'CREDIT',
          'time': time,
          'amount': 18000,
          'categoryId': salary,
        });
      }
    }
    final march = DateTime(2026, 3, 14, 15).toIso8601String();
    batch.insert('transactions', {
      'reference': 'return',
      'bankId': 1,
      'profileId': 1,
      'type': 'CREDIT',
      'time': march,
      'amount': 55,
    });
    batch.insert('reimbursement_allocations', {
      'expenseTransactionReference': 'purchase0',
      'reimbursementTransactionReference': 'return',
      'appliedAmount': 55,
      'createdAt': march,
      'updatedAt': march,
    });
    batch.insert('transactions', {
      'reference': 'other',
      'bankId': 1,
      'profileId': 2,
      'type': 'DEBIT',
      'time': march,
      'amount': 999999,
    });
    batch.insert('transactions', {
      'reference': 'big',
      'bankId': 1,
      'profileId': 1,
      'type': 'DEBIT',
      'time': march,
      'amount': 38000,
      'serviceCharge': 2,
      'receiver': 'Ato Dawit',
    });
    await batch.commit(noResult: true);
    provider = TransactionProvider();
    addTearDown(provider.dispose);
    messages = _Messages();
    source = WrappedYearSource(provider,
        messages: messages,
        now: () => DateTime(2027, 1, 2),
        config: const WrappedSwitch());
  });

  Future<void> pay(String name, String prefix, int days) async {
    final batch = db.batch();
    for (var i = 0; i < days; i++) {
      batch.insert('transactions', {
        'reference': '$prefix$i',
        'profileId': 1,
        'bankId': 1,
        'type': 'DEBIT',
        'time': DateTime(2026, 6, i + 1).toIso8601String(),
        'amount': 80,
        'receiver': name,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<void> save(String ref, String body) => messages
      .upsert(TransactionSourceSms(transactionReference: ref, body: body));

  test('partial receipts count as evidence, failed batches clear no names',
      () async {
    await provider.ensureDataLoaded();
    await save('purchase0', 'Transfer sent to Hana Tesfaye');
    final partial = (await source.load(2026))!;
    expect(partial.person?.name, 'Hana');
    await save('purchase3', 'Payment for fuel');
    expect((await source.load(2026))!.person, isNull);
    await db.delete('transaction_source_sms',
        where: 'transactionReference = ?', whereArgs: ['purchase3']);
    messages.beforeRead = () async => throw StateError('Unavailable');
    final failed = (await source.load(2026))!;
    expect(failed.person, isNull);
    expect(failed.biggestDayTo, isNull);
    expect(failed.spent, partial.spent);
    expect((await source.load(2026))!.person?.name, 'Hana');
  });

  test('a refresh failure during the last read invalidates the in-flight story',
      () async {
    await provider.ensureDataLoaded();
    final version = provider.dataVersion;
    messages.beforeRead = () async {
      await db.execute('ALTER TABLE accounts RENAME TO unavailable');
      await provider.loadData();
    };
    await expectLater(source.load(2026), throwsStateError);
    expect(provider.dataVersion, version);
    expect(provider.hasCompleteTotals, isFalse);
    await db.execute('ALTER TABLE unavailable RENAME TO accounts');
    await provider.loadData();
    expect(await source.load(2026), isNotNull);
  });

  test('one batch checks every finalist, including both people called Hana',
      () async {
    await db.update('transactions', {'receiver': 'W/ro HANA'},
        where: 'reference = ?', whereArgs: ['purchase0']);
    await pay('Hana Girma', 'otherHana', 9);
    await pay('Marta Tadesse', 'third', 8);
    await save('purchase3', 'You paid ETB 100 for goods purchased from Hana');
    await save('big', 'Merchant payment of 38000 ETB to Dawit.');
    await save('otherHana6', 'You have transferred ETB 80 to Hana Girma');
    await save('third3', 'Ticket purchase');
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.biggestDayTo, isNull);
    expect(y.person?.name, 'Hana');
    expect(y.person?.paid, hasLength(9));
    expect(y.people, isEmpty);
    expect(messages.queries, [
      {
        for (var i = 3; i < 365; i += 3)
          if (i % 7 != 4 && i % 17 != 2) 'purchase$i',
        'big',
        for (var i = 0; i < 9; i++) 'otherHana$i',
        for (var i = 0; i < 8; i++) 'third$i',
      },
    ]);
  });

  test('one merchant message in a shorter spelling disqualifies both scenes',
      () async {
    await db.update('transactions', {'receiver': 'Ato Hana'},
        where: 'reference = ?', whereArgs: ['big']);
    await save('big', 'Account debited for Hana with ETB 38000');
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.biggestDayTo, isNull);
    expect(y.person, isNull);
    expect(messages.queries, hasLength(1));
    expect(messages.queries.single, containsAll(['big', 'purchase0']));
  });

  test('a merchant on a different day also rules out the peak recipient',
      () async {
    await pay('Dawit Alemu', 'd', 2);
    await save('d1', 'ለእቃ ግዢ ከፍለዋል');
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.biggestDayTo, isNull);
    expect(y.person?.name, 'Hana');
    expect(messages.queries.single, containsAll(['big', 'd0', 'd1']));
  });

  test('stop after three batches without naming an unchecked replacement',
      () async {
    await save('purchase0', 'Payment for fuel');
    for (var i = 0; i < 15; i++) {
      await pay('Sara Alemu${String.fromCharCode(65 + i)}', 'shop$i-', 24 - i);
      if (i < 14) await save('shop$i-4', 'POS transaction');
    }
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.person, isNull);
    expect(y.biggestDayTo?.name, 'Dawit');
    expect(y.people, isEmpty);
    expect(messages.queries, hasLength(3));
    expect(
        messages.queries.expand((refs) => refs), isNot(contains('shop14-0')));
    expect(messages.queries.skip(1).expand((refs) => refs),
        isNot(contains('big')));
  });

  test('a rejected leader is replaced by a verified fifth person', () async {
    for (final (i, name) in [
      'Selam Alemu',
      'Sara Tesfa',
      'Dawit Bekele',
      'Marta Girma',
      'Bini Girma',
    ].indexed) {
      await pay(name, 'guest$i-', 15 - i);
    }
    await save('purchase0', 'Payment for fuel');
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    // The peak payment brings Dawit level with Sara on days and ahead on sum.
    expect(y.people.map((p) => p.name),
        ['Selam', 'Dawit', 'Sara', 'Marta', 'Bini']);
    expect(y.people.map((p) => p.paid.length), [15, 14, 14, 12, 11]);
    expect(y.people.first, same(y.person));
    expect(messages.queries, hasLength(2));
    expect(
        messages.queries.first,
        containsAll([
          'purchase0',
          'guest0-0',
          'guest1-0',
          'guest2-0',
          'guest3-0',
          'big'
        ]));
    expect(messages.queries.last, {for (var i = 0; i < 11; i++) 'guest4-$i'});
  });

  test('a hidden name requires no SMS query', () async {
    final hidden = WrappedYearSource(provider,
        messages: messages,
        now: () => DateTime(2027),
        config: const WrappedSwitch(hiddenScenes: {'person', 'biggestDay'}));
    await provider.ensureDataLoaded();
    final y = (await hidden.load(2026))!;
    expect(y.person, isNull);
    expect(y.biggestDayTo, isNull);
    expect(messages.queries, isEmpty);
  });

  test('an unavailable loan ledger cannot turn debt into savings', () async {
    await provider.ensureDataLoaded();
    expect((await source.load(2026))!.hasStayed, isTrue);
    await db.execute('DROP TABLE loan_debt_repayments');
    final year = (await source.load(2026))!;
    expect(year.cameIn, greaterThan(year.spent));
    expect(year.hasStayed, isFalse);
    expect(year.withoutNames().hasStayed, isFalse);
    expect(year.leaves, greaterThan(20));
  });

  test('a payment changed while reading SMS cannot name a stale recipient',
      () async {
    messages.beforeRead = () async {
      await db.update('transactions', {'receiver': 'Berhan Tadesse'},
          where: 'reference = ?', whereArgs: ['big']);
      await provider.loadData();
    };
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.biggestDayTo?.name, 'Berhan');
    expect(messages.queries, hasLength(2));
  });

  test(
      'a full local year agrees with Money every day and in total, before and after Self',
      () async {
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    expect(y.days.length, 365);
    expect(y.person!.name, 'Hana');
    expect(y.paydays, hasLength(12));
    expect(y.biggestDayTo!.name, 'Dawit');
    expect(y.days.first.spent, closeTo(46.44, 1e-8));
    expect(y.person!.paid[0], closeTo(45, 1e-8));
    expect(y.days[2].spent, 40);
    final expenses = <DateTime, double>{};
    final income = <DateTime, double>{};
    for (final tx in provider.allTransactions) {
      expect(tx.profileId, 1);
      final t = DateTime.parse(tx.time!).toLocal();
      final d = DateTime(t.year, t.month, t.day);
      expenses[d] =
          (expenses[d] ?? 0) + provider.netExpenseAmountForTransaction(tx);
      income[d] = (income[d] ?? 0) + provider.incomeAmountForTransaction(tx);
    }
    for (final day in y.days) {
      expect(day.spent, expenses[day.date] ?? 0);
      expect(day.cameIn, income[day.date] ?? 0);
    }
    expect(y.spent, closeTo(expenses.values.reduce((a, b) => a + b), 1e-6));
    expect(y.cameIn, income.values.reduce((a, b) => a + b));
    final q = (await source.question(y))!;
    expect(q.reference, 'big');
    expect(q.to, 'Ato Dawit');
    expect(q.birr, 38002);
    await source.answer(q, wasSpending: false);
    await provider.loadData();
    final tx =
        provider.allTransactions.singleWhere((t) => t.reference == 'big');
    expect(provider.isSelfTransfer(tx), isTrue);
    expect(provider.netExpenseAmountForTransaction(tx), 2);
    final corrected = (await source.load(2026))!;
    expect(corrected.spent, closeTo(y.spent - 38000, 1e-6));
    expect(corrected.biggestDay, isNot(y.biggestDay));
    expect(await source.question(y), isNull);
  });

  test('yes survives reopening, changes no amount and stays with the profile',
      () async {
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    final q = (await source.question(y))!;
    await source.answer(q, wasSpending: true);
    final reopened = WrappedYearSource(provider,
        now: () => DateTime(2027, 4), config: const WrappedSwitch());
    expect(await reopened.question(y), isNull);
    expect((await reopened.load(2026))!.spent, y.spent);
    await ProfileRepository().setActiveProfile(2);
    expect(await reopened.load(2026), isNull);
    await expectLater(reopened.answer(q, wasSpending: false), throwsStateError);
  });

  test('nothing is asked when three payments share the biggest day', () async {
    for (final ref in ['second', 'third']) {
      await db.insert('transactions', {
        'reference': ref,
        'profileId': 1,
        'bankId': 1,
        'type': 'DEBIT',
        'time': DateTime(2026, 3, 14).toIso8601String(),
        'amount': 24000,
      });
    }
    await provider.ensureDataLoaded();
    expect(await source.question((await source.load(2026))!), isNull);
  });

  test('the Home scan gives input a turn before all 20000 payments finish',
      () async {
    final busy = _BusyProvider();
    addTearDown(busy.dispose);
    final source = WrappedYearSource(busy,
        now: () => DateTime(2027, 1, 2), config: const WrappedSwitch());
    final year = (await source.load(2026))!;
    expect(year.spent, 20000);
    expect(busy.firstBreak, inInclusiveRange(1, 19999));
    await source.question(year);
    expect(busy.scanned, 20000);
  });

  test('Money and Wrapped agree across bank, taught bank, cash and splits',
      () async {
    await CustomSmsPatternRepository().upsertBank(Bank(
        id: 1201,
        name: 'Example Savings',
        shortName: 'Ex',
        codes: ['Ex'],
        image: ''));
    await db.insert('accounts', {
      'accountNumber': '000002',
      'accountHolderName': 'Liya Selam',
      'bank': 1201,
      'profileId': 1,
      'includeInTotals': 0,
    });
    final categories = await db.query('categories');
    final ids = [
      for (final key in ['expense_rent', 'expense_utilities'])
        categories.firstWhere((c) => c['builtInKey'] == key)['id']
    ];
    final splits = [
      {'categoryId': ids.first, 'amountMinor': 7000},
      {'categoryId': ids.last, 'amountMinor': 3000}
    ];
    final date = DateTime(2026, 1, 5, 16);
    final base = {
      'profileId': 1,
      'type': 'DEBIT',
      'amount': 100,
      'time': date.toIso8601String(),
      'bankId': 1,
      'accountNumber': '000001'
    };
    for (final fields in [
      {'reference': 'own-out', 'amount': 6400, 'serviceCharge': 3, 'vat': .45},
      {
        'reference': 'own-in',
        'amount': 6400,
        'bankId': 1201,
        'accountNumber': '000002',
        'type': 'CREDIT'
      },
      {'reference': 'atm', 'amount': 500, 'serviceCharge': 5},
      {
        'reference': 'cash_atm_atm',
        'amount': 500,
        'type': 'CREDIT',
        'bankId': 100,
        'accountNumber': 'CASH'
      },
      {
        'reference': 'manual_1201_1',
        'bankId': 1201,
        'accountNumber': '000002',
        'categorySplits': jsonEncode(splits),
        'serviceCharge': 2
      },
      {
        'reference': 'cash_manual_1',
        'bankId': 100,
        'accountNumber': 'CASH',
        'amount': 30
      },
    ]) {
      await db.insert('transactions', {...base, ...fields});
    }
    await provider.ensureDataLoaded();
    final year = (await source.load(2026))!;
    final rows =
        provider.allTransactions.where((tx) => tx.time == base['time']);
    expect(rows.where(provider.isSelfTransfer), hasLength(4));
    expect(rows.where((tx) => tx.hasCategorySplit), hasLength(1));
    final money = rows.fold<double>(0,
        (sum, tx) => sum + provider.amountForCategorySelection(tx, const []));
    expect(money, closeTo(140.45, 1e-8));
    expect(year.days[4].spent, closeTo(money, 1e-8));
    expect(year.days[4].cameIn, 0);
  });

  test('legacy Money dates count once and still allow a Self correction',
      () async {
    final peak = DateTime(2026, 3, 14, 15);
    await db.update(
        'transactions', {'time': '  ${peak.millisecondsSinceEpoch} '},
        where: 'reference = ?', whereArgs: ['big']);
    final times = [
      '${peak.millisecondsSinceEpoch ~/ 1000}',
      '2026/03/14 17:00',
      '14/03/2026 18:00:00',
      'Mar 14, 2026 09:30 PM',
      '  ${peak.toUtc().toIso8601String()} ',
      null,
      'missing',
    ];
    for (final (i, time) in times.indexed) {
      await db.insert('transactions', {
        'reference': 'legacy$i',
        'profileId': 1,
        'bankId': 1,
        'type': 'DEBIT',
        'time': time,
        'amount': 200,
      });
    }
    await provider.ensureDataLoaded();
    final year = (await source.load(2026))!;
    final march = year.days[year.biggestDay!];
    expect(march.date, DateTime(2026, 3, 14));
    final expected = provider.allTransactions
        .where((tx) => const {
              'big',
              'legacy0',
              'legacy1',
              'legacy2',
              'legacy3',
              'legacy4',
              'purchase72',
              'cash72',
            }.contains(tx.reference))
        .fold<double>(
            0, (sum, tx) => sum + provider.netExpenseAmountForTransaction(tx));
    expect(march.spent, closeTo(expected, 1e-8));
    final question = (await source.question(year))!;
    expect(question.reference, 'big');
    await source.answer(question, wasSpending: false);
    expect((await source.load(2026))!.spent, closeTo(year.spent - 38000, 1e-8));
  });

  test(
      'a stale Self answer cannot overwrite a payment moved to another profile',
      () async {
    await provider.ensureDataLoaded();
    final question = (await source.question((await source.load(2026))!))!;
    await db.update('transactions', {'profileId': 2},
        where: 'reference = ?', whereArgs: ['big']);
    await expectLater(
        source.answer(question, wasSpending: false), throwsStateError);
    final row = (await db
            .query('transactions', where: 'reference = ?', whereArgs: ['big']))
        .single;
    expect(row['profileId'], 2);
    expect(row['categoryId'], isNull);
  });

  test('new category choices made after the question survive a stale answer',
      () async {
    await provider.ensureDataLoaded();
    final question = (await source.question((await source.load(2026))!))!;
    final loan = (await db.query('categories',
            where: 'builtInKey = ?', whereArgs: ['expense_loan']))
        .single;
    await db.update('transactions', {'categoryId': loan['id']},
        where: 'reference = ?', whereArgs: ['big']);
    await provider.loadData();
    await expectLater(
        source.answer(question, wasSpending: false), throwsStateError);
    expect(
        (await db.query('transactions',
                where: 'reference = ?', whereArgs: ['big']))
            .single['categoryId'],
        loan['id']);
  });

  test('a payment reassigned to a different account needs a new answer',
      () async {
    await provider.ensureDataLoaded();
    final question = (await source.question((await source.load(2026))!))!;
    await db.update('transactions', {'ownerAccountNumber': '000002'},
        where: 'reference = ?', whereArgs: ['big']);
    await expectLater(
        source.answer(question, wasSpending: false), throwsStateError);
    final row = (await db
            .query('transactions', where: 'reference = ?', whereArgs: ['big']))
        .single;
    expect(row['ownerAccountNumber'], '000002');
    expect(row['categoryId'], isNull);
  });

  test('loan rows join only the active profile and returned money comes in',
      () async {
    final date = DateTime(2026, 4, 1).toIso8601String();
    final loan = (await db.query('categories',
            where: 'builtInKey = ?', whereArgs: ['expense_loan']))
        .single;
    await db.update('transactions', {'categoryId': loan['id']},
        where: 'reference IN (?, ?)', whereArgs: ['big', 'other']);
    for (final ref in ['big', 'other']) {
      await db.insert('loan_debt_entries', {
        'transactionReference': ref,
        'personName': 'Dawit Alemu',
        'direction': 'lent',
        'createdAt': date,
        'updatedAt': date,
      });
    }
    await db.insert('transactions', {
      'reference': 'paid',
      'profileId': 1,
      'type': 'CREDIT',
      'amount': 38000,
      'bankId': 1,
      'time': date,
    });
    await db.insert('loan_debt_repayments', {
      'loanDebtTransactionReference': 'big',
      'repaymentTransactionReference': 'paid',
      'appliedAmount': 38000,
      'createdAt': date,
      'updatedAt': date,
    });
    await provider.ensureDataLoaded();
    final y = (await source.load(2026))!;
    final returned = y.loans.single;
    expect(returned.birr, 38000);
    expect(y.days[returned.backOn!].date, DateTime(2026, 4, 1));
    expect(y.days[returned.backOn!].cameIn, 38000);
    expect(y.cameIn, 12 * 18000 + 38000);
    final paid =
        provider.allTransactions.singleWhere((t) => t.reference == 'paid');
    expect(provider.incomeAmountForTransaction(paid), 38000);
  });

  test('the whole year matches Money Flow with loans and reimbursements',
      () async {
    final categories = await db.query('categories');
    final date = DateTime(2026, 4, 1).toIso8601String();
    for (final (ref, day, type, tag, amount) in [
      ('lent', 1, 'DEBIT', 'expense_loan', 300),
      ('back', 2, 'CREDIT', 'income_repayment', 300),
      ('borrow', 3, 'CREDIT', 'income_debt', 1000),
      ('repay', 4, 'DEBIT', 'expense_repayment', 225),
      ('later', 300, 'DEBIT', 'expense_repayment', 775),
    ]) {
      await db.insert('transactions', {
        'reference': ref,
        'profileId': 1,
        'bankId': 1,
        'type': type,
        'time': DateTime(2026, 4, day).toIso8601String(),
        'amount': amount,
        'categoryId':
            categories.firstWhere((c) => c['builtInKey'] == tag)['id'],
      });
    }
    for (final (ref, direction) in [('lent', 'lent'), ('borrow', 'borrowed')]) {
      await db.insert('loan_debt_entries', {
        'transactionReference': ref,
        'direction': direction,
        'personName': 'Dawit Alemu',
        'createdAt': date,
        'updatedAt': date,
      });
    }
    for (final (loan, ref, amount) in [
      ('lent', 'back', 300),
      ('borrow', 'repay', 225),
      ('borrow', 'later', 775),
    ]) {
      await db.insert('loan_debt_repayments', {
        'loanDebtTransactionReference': loan,
        'repaymentTransactionReference': ref,
        'appliedAmount': amount,
        'createdAt': date,
        'updatedAt': date,
      });
    }
    await provider.ensureDataLoaded();
    final year = (await source.load(2026))!;
    var income = 0.0;
    var expense = 0.0;
    // Money Flow uses an empty category selection for the unfiltered year.
    for (final tx in provider.allTransactions) {
      if (DateTime.parse(tx.time!).toLocal().year != 2026) continue;
      final amount = provider.amountForCategorySelection(tx, const []);
      if (tx.type == 'CREDIT') income += amount;
      if (tx.type == 'DEBIT') expense += amount;
    }
    expect(income, 12 * 18000 + 1300);
    expect(year.cameIn, closeTo(income, 1e-6));
    expect(year.spent, closeTo(expense, 1e-6));
    expect(year.stayed, closeTo(income - expense - 775, 1e-6));
    expect(year.stillOwed, 775);
    expect(year.loansBack, 1);
  });

  test('a payment that accounts for exactly half the day qualifies', () async {
    await db.delete('transactions', where: 'reference = ?', whereArgs: ['big']);
    for (final ref in ['half1', 'half2']) {
      await db.insert('transactions', {
        'reference': ref,
        'profileId': 1,
        'bankId': 1,
        'type': 'DEBIT',
        'time': DateTime(2026, 1, 5).toIso8601String(),
        'amount': 24000,
      });
    }
    await provider.ensureDataLoaded();
    expect((await source.question((await source.load(2026))!))!.birr, 24000);
  });

  test('a running year needs preview, and the switch applies before display',
      () async {
    final live = WrappedYearSource(provider,
        now: () => DateTime(2026, 8), config: const WrappedSwitch());
    expect(await live.load(2026), isNull);
    final preview = WrappedYearSource(provider,
        now: () => DateTime(2026, 8),
        preview: true,
        config: const WrappedSwitch(hiddenScenes: {'person', 'income'}));
    await provider.ensureDataLoaded();
    final y = (await preview.load(2026))!;
    expect(y.complete, isFalse);
    expect(y.person, isNull);
    expect(y.cameIn, 0);
    expect(y.days.last.spent, isNull);
  });
}
