import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/paired_sms.dart';

import 'paired_sms_samples.dart';

final DateTime _noon = DateTime(2026, 8, 12, 11, 47, 49);
DateTime _at(int seconds) => _noon.add(Duration(seconds: seconds));

final String _notice = noticeOut('400', 'HANA GIRMA DESTA', 'EC100028708889');
final String _alert = alertOut('400', '14.04');

/// A message arrives, or is read from the inbox when it has an [id].
Future<Transaction?> _receive(
  String body,
  int second, {
  int? id,
  bool notifyUser = false,
}) =>
    SmsService.processMessage(
      body,
      'LAKESIDE',
      messageDate: _at(second),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
      sourceMessageId: id,
      notifyUser: notifyUser,
    );

Future<List<Transaction>> _payments() async => [
      for (final payment in await TransactionRepository().getTransactions())
        if (payment.bankId == lakeside.id) payment,
    ];

Future<Account> _account([String? number]) async =>
    (await AccountRepository().getAccounts()).singleWhere((account) =>
        account.bank == lakeside.id &&
        (number == null || account.accountNumber == number));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_two_sms_one_payment_test',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;

    final banks = BankConfigService();
    await banks.saveBanks([
      ...await banks.getBanks(allowRemoteFetch: false),
      lakeside,
    ]);
    SmsService.invalidateBankCache();
    SmsService.invalidateIgnoredKinds();
    for (final pattern in taughtLakesidePatterns()) {
      await CustomSmsPatternRepository().insertPattern(pattern);
    }
    await AccountRepository().saveAccount(lakesideAccount);
  });

  Future<void> expectNothingToReport() async {
    expect(await FailedParseRepository().getAll(), isEmpty);
  }

  test('a notice, then the alert: one payment with everything', () async {
    final first = await _receive(_notice, 0);
    expect(first, isNotNull);
    expect(first!.currentBalance, isNull);

    expect(
      await _receive(_alert, 77),
      isNull,
      reason: 'nothing new came in',
    );
    final payment = (await _payments()).single;
    expect(payment.reference, 'EC100028708889');
    expect(payment.amount, 400);
    expect(payment.type, 'DEBIT');
    expect(payment.receiver, 'HANA GIRMA DESTA');
    expect(payment.currentBalance, '14.04');
    expect(payment.accountNumber, '4201');
    expect(payment.ownerAccountNumber, lakesideAccount.accountNumber);
    expect((await _account()).balance, 14.04);
    await expectNothingToReport();
  });

  test('an alert, then the notice: one payment with everything', () async {
    await _receive(alertIn('500', '1059.24'), 54);
    expect(await _receive(noticeIn('500', 'SELAM TESFAYE', 'EC1'), 60), isNull);
    final payment = (await _payments()).single;
    expect(payment.type, 'CREDIT');
    expect(payment.creditor, 'SELAM TESFAYE');
    expect(payment.currentBalance, '1059.24');
    expect(payment.time, _at(54).toIso8601String());
    expect((await _account()).balance, 1059.24);
    await expectNothingToReport();
  });

  test('four messages about two equal payments become two', () async {
    await _receive(alertOut('400', '600.00'), 0);
    await _receive(noticeOut('400', 'HANA GIRMA', 'EC1001'), 20);
    await _receive(alertOut('400', '200.00'), 70);
    await _receive(noticeOut('400', 'SELAM TESFAYE', 'EC1002'), 95);
    expect(
      [
        for (final payment in await _payments())
          '${payment.receiver} ${payment.currentBalance}',
      ],
      ['SELAM TESFAYE 200.00', 'HANA GIRMA 600.00'],
    );
    expect((await _account()).balance, 200);
    await expectNothingToReport();
  });

  test('the same four, one type after the other', () async {
    // The way "Reparse accounts" and Failed Parsings bring in what was missed:
    // the messages of one type are there, then the others are read, each time
    // the oldest first.
    for (final (start, noticesFirst) in [(0, true), (90000, false)]) {
      final alerts = [
        (alertOut('400', '600.00'), 10),
        (alertOut('400', '200.00'), 100),
      ];
      final notices = [
        (noticeOut('400', 'HANA GIRMA', 'EC1$start'), 0),
        (noticeOut('400', 'SELAM TESFAYE', 'EC2$start'), 90),
      ];
      for (final (body, second) in [
        if (noticesFirst) ...notices,
        ...alerts,
        if (!noticesFirst) ...notices,
      ]) {
        await _receive('$body $start', start + second);
      }
      expect(
        [
          for (final payment in (await _payments()).take(2))
            '${payment.receiver} ${payment.currentBalance}',
        ],
        ['SELAM TESFAYE 200.00', 'HANA GIRMA 600.00'],
        reason: '$start',
      );
      expect((await _account()).balance, 200);
      await TransactionRepository().deleteTransactionsByReferences([
        for (final payment in await _payments()) payment.reference,
      ]);
    }
  });

  test('the rent has the same words every month, and counts every month',
      () async {
    final rent = plainNotice('4000', 'HANA GIRMA');
    const month = 30 * 24 * 3600;
    Future<List<String>> shown() async => [
          for (final payment in await _payments())
            '${payment.time!.substring(0, 7)} ${payment.receiver} '
                '${payment.currentBalance}',
        ];
    // First the alert, then the notice. In September there is no alert, and
    // in October the notice comes first.
    await _receive(alertOut('4000', '9000.00'), 0);
    await _receive(rent, 40);
    await _receive(rent, month);
    await _receive(rent, 2 * month);
    await _receive(alertOut('4000', '1000.00'), 2 * month + 40);
    const payments = [
      '2026-10 HANA GIRMA 1000.00',
      '2026-09 HANA GIRMA null',
      '2026-08 HANA GIRMA 9000.00',
    ];
    expect(await shown(), payments);
    await expectNothingToReport();

    // Reading the inbox again adds nothing.
    for (final (index, second) in [40, month, 2 * month].indexed) {
      await _receive(rent, second + 2, id: 50 + index);
    }
    expect(await shown(), payments);
  });

  test('three people get the same amount in one second', () async {
    const names = ['HANA GIRMA', 'SARA ALI', 'DAWIT ALEMU'];
    for (final name in names) {
      await _receive(plainNotice('500', name), 0);
    }
    for (final name in names) {
      await _receive(plainNotice('500', name), 0, id: names.indexOf(name) + 1);
    }
    expect(
      [for (final payment in await _payments()) payment.receiver],
      unorderedEquals(names),
    );
    await expectNothingToReport();
  });

  test('the transaction number of the second message is kept', () async {
    await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
      bankId: lakeside.id,
      senderId: 'LAKESIDE',
      regex: r'Receipt for ETB (?<amount>\d+): number (?<reference>[A-Z0-9]+)',
      type: 'DEBIT',
      skeleton: 'receipt',
      hasAccount: false,
      exampleBody: '',
      createdAt: DateTime(2026, 8, 1),
    ));
    await _receive(_alert, 0);
    await _receive(alertOut('400', '2.00'), 30);
    await _receive(_notice, 77);
    final [other, payment] = await _payments();
    expect(payment.receiver, 'HANA GIRMA DESTA');
    // It's in Totals under the reference it got first.
    expect(payment.reference, startsWith('98_2026-08-12T'));
    final repository = JoinedSmsRepository();
    expect(await repository.numberOf(payment), 'EC100028708889');
    expect(await repository.numberOf(other), isNull);

    // A third message about it is no payment, nor is it about the other one.
    expect(
      await _receive('Receipt for ETB 400: number EC100028708889.', 90),
      isNull,
    );
    expect(await _payments(), hasLength(2));
    expect(await repository.getForBank(lakeside.id), hasLength(1));
    expect(
      (await FailedParseRepository().getAll()).single.reason,
      'Duplicate transaction EC100028708889',
    );
  });

  test('two people who pay the same a minute apart stay two', () async {
    final hana = Account(
      accountNumber: '0070312370219911',
      bank: lakeside.id,
      balance: 0,
      accountHolderName: 'Hana Girma',
    );
    Future<List<String>> owners() async => [
          for (final payment in await _payments())
            '${payment.receiver} ${payment.ownerAccountNumber}',
        ];
    String dear(String name) => plainNotice('400', 'SARA ALI')
        .replaceFirst('Dear customer', 'Dear $name');

    // KIDIST has no account here, but she gets an alert of her own.
    await _receive(dear('KIDIST ALEMU'), 0);
    await _receive(alertOut('400', '77.00', account: '00703***70215555'), 30);
    await _receive(_alert, 60);
    expect(
      [
        for (final payment in await _payments())
          '${payment.receiver} ${payment.currentBalance}',
      ],
      ['null 14.04', 'SARA ALI 77.00'],
    );

    // Hana has.
    await AccountRepository().saveAccount(hana);
    await _receive(alertOut('400', '3.04'), 9000);
    await _receive(
      noticeOut('400', 'SARA ALI', 'EC1', greeted: 'HANA GIRMA'),
      9060,
    );
    await _receive(alertOut('400', '5.00', account: '00703***70219911'), 9070);
    expect((await owners()).take(2), [
      'SARA ALI ${hana.accountNumber}',
      'null ${lakesideAccount.accountNumber}',
    ]);
  });

  test('two notices of a bank Totals reads are two payments', () async {
    // A transfer and one to telebirr at Hibret, with and without the alerts.
    const transfer =
        'Funds transfer successful. Amount transfered ETB:500.00 From account '
        '1********1234 To account 1000123456789 of CBE.';
    const toTelebirr =
        'Dear Customer, you have transferred ETB 500.00 from your account '
        '1********1234 to telebirr 2519****4321. Your Reference No is TX778899.';
    String alert(String balance) =>
        'Dear Customer, Please be informed that ETB 500.00 withdrawal is made '
        'from your account 1********1234. Available Balance: $balance, Current '
        'Balance: $balance.';
    await AccountRepository().saveAccount(
      Account(
        accountNumber: '1000123451234',
        bank: 19,
        balance: 0,
        accountHolderName: 'Abebe Kebede',
      ),
    );
    for (final (index, order) in [
      {transfer: 0, toTelebirr: 240},
      // Both alerts late.
      {
        transfer: 0,
        toTelebirr: 100,
        alert('1,500.00'): 110,
        alert('1,000.00'): 112,
      },
      {
        transfer: 0,
        alert('900.00'): 5,
        toTelebirr: 240,
        alert('400.00'): 245,
      },
    ].indexed) {
      for (final MapEntry(key: body, value: second) in order.entries) {
        await SmsService.processMessage(
          body,
          'HibretBank',
          messageDate: _noon.add(Duration(days: index, seconds: second)),
          allowRemoteBankFetch: false,
          skipAutoCategorization: true,
        );
      }
      final made = [
        for (final payment in await TransactionRepository().getTransactions())
          if (payment.bankId == 19) payment.amount,
      ];
      expect(made, List.filled(2 * (index + 1), 500), reason: '$order');
    }
  });

  test('two alerts in the same second are two payments', () async {
    // A message says when it was sent to the second, and without a number in
    // it the payment's reference is made from that.
    await _receive(alertOut('400', '600.00'), 0);
    await _receive(noticeOut('400', 'HANA GIRMA', 'EC1001'), 5);
    await _receive(plainNotice('5.75', 'SMS FEE'), 6);
    await _receive(alertOut('5.75', '594.25'), 0);
    expect(
      [
        for (final payment in await _payments())
          '${payment.amount} ${payment.receiver} ${payment.currentBalance}',
      ],
      unorderedEquals(['5.75 SMS FEE 594.25', '400.0 HANA GIRMA 600.00']),
    );
    await _receive(alertOut('30', '564.25'), 60);
    await _receive(alertOut('2', '562.25'), 60);
    expect(await _payments(), hasLength(4));
    expect((await _account()).balance, 562.25);
    await expectNothingToReport();
  });

  test('another bank can have a payment with the same number', () async {
    // From an account at one bank to one at another: both show the number.
    await TransactionRepository().saveTransaction(
      Transaction(
        amount: 400,
        reference: 'EC1001',
        type: 'DEBIT',
        bankId: 1,
        time: _at(0).toIso8601String(),
        ownerAccountNumber: '1000123455678',
        sourceType: 'sms',
      ),
      skipAutoCategorization: true,
    );
    await _receive(alertIn('400', '900.00'), 5);
    await _receive(noticeIn('400', 'ABEBE KEBEDE', 'EC1001'), 20);
    final payment = (await _payments()).single;
    expect(payment.creditor, 'ABEBE KEBEDE');
    expect(payment.currentBalance, '900.00');

    // One that comes alone can't be saved, and leaves the other bank's alone.
    await _receive(noticeIn('90', 'ABEBE KEBEDE', 'EC1001'), 9000);
    final others = (await TransactionRepository().getTransactions())
        .where((payment) => payment.bankId == 1);
    expect(others.single.ownerAccountNumber, '1000123455678');
    expect(
      await TransactionSourceSmsRepository().getForTransaction('EC1001'),
      isNull,
    );
  });

  test('a payment stays with its account when its message is read again',
      () async {
    final hana = Account(
      accountNumber: '0070312370219911',
      bank: lakeside.id,
      balance: 0,
      accountHolderName: 'Hana Girma',
    );
    await AccountRepository().saveAccount(hana);
    Future<List<String?>> owners() async =>
        [for (final payment in await _payments()) payment.ownerAccountNumber];

    // "Dear customer" says nothing, the alert has Hana's number.
    final notice = plainNotice('400', 'SARA ALI');
    await _receive(notice, 0);
    expect(await owners(), [lakesideAccount.accountNumber]);
    await _receive(alertOut('400', '14.04', account: '00703***70219911'), 20);
    expect(await owners(), [hana.accountNumber]);
    // Today's messages are read again whenever the app opens.
    await _receive(notice, 1, id: 41);
    expect(await owners(), [hana.accountNumber]);

    // By default it went to one account, and now another one is the default.
    final other = plainNotice('75', 'SARA ALI');
    await _receive(other, 4000);
    await AccountRepository().setDefaultAccount(
      accountNumber: hana.accountNumber,
      bank: lakeside.id,
    );
    await _receive(other, 4001, id: 42);
    expect(await owners(), [lakesideAccount.accountNumber, hana.accountNumber]);

    // The greeting fits one account best, the alert has another one's number.
    const second = '0070312370213344';
    await AccountRepository().saveAccount(Account(
      accountNumber: second,
      bank: lakeside.id,
      balance: 0,
      accountHolderName: 'Abebe Alemu Kebede',
    ));
    final greeted = plainNotice('90', 'SARA ALI')
        .replaceFirst('Dear customer', 'Dear Abebe Kebede');
    await _receive(greeted, 9000);
    expect((await owners()).first, lakesideAccount.accountNumber);
    await _receive(alertOut('90', '7.04', account: '00703***70213344'), 9020);
    expect((await owners()).first, second);
    await _receive(greeted, 9001, id: 43);
    expect((await owners()).first, second);
  });

  test('a payment that goes to another account takes its balance along',
      () async {
    const second = '0070312370219911';
    await AccountRepository().saveAccount(Account(
      accountNumber: second,
      bank: lakeside.id,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
    ));
    for (final (regex, account) in [
      (r'you paid (?<amount>\d+) Birr, (?<balance>[\d.]+) left', false),
      (
        r'your account (?<account>[\d*]+) was charged (?<amount>\d+) Birr',
        true
      ),
    ]) {
      await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
        bankId: lakeside.id,
        senderId: 'LAKESIDE',
        regex: regex,
        type: 'DEBIT',
        skeleton: regex,
        hasAccount: account,
        exampleBody: '',
        createdAt: DateTime(2026, 8, 1),
      ));
    }
    Future<List<double>> balances() async => [
          (await _account(lakesideAccount.accountNumber)).balance,
          (await _account(second)).balance,
        ];
    // Nothing says whose it is, so it's on the default account at first.
    await _receive('Dear customer, you paid 60 Birr, 940.00 left.', 0);
    expect(await balances(), [940, 0]);
    await _receive(
        'Hello, your account 00703***70219911 was charged 60 Birr.', 5);
    final payment = (await _payments()).single;
    expect(payment.ownerAccountNumber, second);
    expect(await balances(), [0, 940]);
  });

  test('so does one whose message is read again, for an account added since',
      () async {
    final alert = alertOut('60', '940.00', account: '00703***70219911')
        .replaceFirst('Dear Customer', 'Dear Abebe');
    await _receive(alert, 0);
    expect((await _account()).balance, 940);
    const second = '0070312370219911';
    await AccountRepository().saveAccount(Account(
      accountNumber: second,
      bank: lakeside.id,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
    ));
    await _receive(alert, 1, id: 41);
    expect((await _payments()).single.ownerAccountNumber, second);
    expect((await _account(lakesideAccount.accountNumber)).balance, 0);
    expect((await _account(second)).balance, 940);
  });

  test('two banks can send the same words', () async {
    final riverside = Bank(
      id: 97,
      name: 'Riverside Bank',
      shortName: 'Riverside',
      codes: const ['RIVERSIDE'],
      image: lakeside.image,
      maskPattern: 4,
      uniformMasking: true,
    );
    final banks = BankConfigService();
    await banks.saveBanks([
      ...await banks.getBanks(allowRemoteFetch: false),
      riverside,
    ]);
    SmsService.invalidateBankCache();
    await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
      bankId: riverside.id,
      senderId: 'RIVERSIDE',
      regex: lakesidePatterns.last.regex,
      type: 'DEBIT',
      skeleton: 'moved',
      hasAccount: false,
      exampleBody: '',
      createdAt: DateTime(2026, 8, 1),
    ));
    await AccountRepository().saveAccount(Account(
      accountNumber: '0070312370214201',
      bank: riverside.id,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
    ));
    final words = plainNotice('400', 'SARA ALI');
    await _receive(_alert, 0);
    await _receive(words, 20);
    final other = await SmsService.processMessage(
      words,
      'RIVERSIDE',
      messageDate: _at(25),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );
    expect(other?.bankId, riverside.id);
    expect(await _payments(), hasLength(1));
  });

  test('two real transfers of the same amount within minutes stay two',
      () async {
    await _receive(noticeOut('400', 'HANA GIRMA', 'EC1001'), 0);
    await _receive(noticeOut('400', 'HANA GIRMA', 'EC1002'), 30);
    await _receive(alertOut('75', '900.00'), 60);
    await _receive(alertOut('75', '825.00'), 90);
    expect(await _payments(), hasLength(4));

    // Two types of message, but too far apart.
    await _receive(alertOut('90', '735.00'), 1000);
    await _receive(noticeOut('90', 'SARA ALI', 'EC1003'), 1181);
    expect(await _payments(), hasLength(6));
    expect(await JoinedSmsRepository().getForBank(lakeside.id), isEmpty);
  });

  test('both arrive in the same moment', () async {
    await Future.wait([
      _receive(_alert, 0),
      _receive(_notice, 0),
      _receive(alertOut('75', '900.00'), 1),
    ]);
    expect(await _payments(), hasLength(2));
    final payment =
        (await _payments()).singleWhere((payment) => payment.amount == 400);
    expect(payment.receiver, 'HANA GIRMA DESTA');
    expect(payment.currentBalance, '14.04');
    // The newest SMS has the last word on the balance.
    expect((await _account()).balance, 900);
  });

  test('reading the inbox again never adds the second message', () async {
    await _receive(_notice, 0);
    await _receive(_alert, 77);
    final rows = await JoinedSmsRepository().getForBank(lakeside.id);
    expect(rows.single.transactionReference, 'EC100028708889');
    expect(rows.single.fingerprint, isNotEmpty);

    Future<void> readInbox() async {
      await _receive(_notice, 1, id: 41);
      await _receive(_alert, 78, id: 42);
    }

    await readInbox();
    expect(await _payments(), hasLength(1));
    expect(await JoinedSmsRepository().getForBank(lakeside.id), hasLength(1));

    // The person changes the payment, and it stays changed.
    await TransactionRepository().saveTransaction(
      (await _payments()).single.copyWith(receiver: 'Hana', note: 'rent'),
      skipAutoCategorization: true,
    );
    await readInbox();
    expect((await _payments()).single.receiver, 'Hana');
    expect((await _payments()).single.note, 'rent');

    // The person deletes the payment. The alert must not come in its place.
    await TransactionRepository()
        .deleteTransactionsByReferences(['EC100028708889']);
    await _receive(_alert, 78, id: 42);
    expect(await _payments(), isEmpty);
    await expectNothingToReport();

    // When the payment itself is brought back, it's complete again.
    await readInbox();
    final back = (await _payments()).single;
    expect(back.receiver, 'HANA GIRMA DESTA');
    expect(back.currentBalance, '14.04');
  });

  test('nor after a backup, which has the payments but not that list',
      () async {
    await _receive(_notice, 0);
    await _receive(_alert, 77);
    final db = await DatabaseHelper.instance.database;
    await db.delete(JoinedSmsRepository.table);
    await _receive(_alert, 78, id: 42);
    await _receive(_notice, 1, id: 41);
    expect(await _payments(), hasLength(1));
    expect(await JoinedSmsRepository().getForBank(lakeside.id), hasLength(1));
  });

  test('a long message that lost a space on arrival is not read twice',
      () async {
    // The phone joins the parts of a long SMS and drops a space in between;
    // the copy in the inbox still has it.
    String glued(String body) =>
        body.replaceFirst('Lakeside Bank!', 'LakesideBank!');
    final other = alertOut('75', '900.00');
    await _receive(glued(other), -500);
    await _receive(other, -497, id: 40);
    expect(await _payments(), hasLength(1), reason: 'the same SMS');

    await _receive(_notice, 0);
    await _receive(glued(_alert), 77);
    await _receive(_alert, 80, id: 42);
    expect(await _payments(), hasLength(2));
    expect(await JoinedSmsRepository().getForBank(lakeside.id), hasLength(1));

    // Weeks later, the same letters are another message.
    await _receive(_alert, 30 * 24 * 3600, id: 90);
    expect(await _payments(), hasLength(3));
  });

  group('old messages that were taught just now', () {
    Future<PairedSmsPlan> bringIn(List<SmsReading> readings) async {
      final repository = JoinedSmsRepository();
      final plan = await repository.plan(
        bank: lakeside,
        accounts: [lakesideAccount],
        patterns: lakesidePatterns,
        readings: readings,
        savedPayments: await TransactionRepository().getTransactions(),
      );
      await repository.apply(plan);
      await TransactionRepository().saveAllTransactions(plan.toSave);
      return plan;
    }

    Future<List<String>> shown() async => [
          for (final payment in await _payments())
            '${payment.amount.round()} ${payment.receiver} '
                '${payment.currentBalance}',
        ];

    test('find the payments of the type that was taught before', () async {
      await _receive(alertOut('400', '600.00'), 0);
      await _receive(alertOut('75', '525.00'), 4000);
      // The batch has notices only.
      final notices = [
        await readSms(noticeOut('400', 'HANA GIRMA', 'EC1001'), _at(20)),
        await readSms(noticeOut('75', 'SARA ALI', 'EC1002'), _at(4030)),
        await readSms(noticeOut('30', 'DAWIT ALEMU', 'EC1003'), _at(9000)),
      ];
      final plan = await bringIn(notices);
      expect(plan.toSave.single.reference, 'EC1003');
      expect(plan.toUpdate, hasLength(2));
      const payments = [
        '30 DAWIT ALEMU null',
        '75 SARA ALI 525.00',
        '400 HANA GIRMA 600.00',
      ];
      expect(await shown(), payments);

      final again = await bringIn(notices);
      expect(again.toSave, isEmpty);
      expect(again.toUpdate, isEmpty);
      expect(again.toRemember, isEmpty);
      expect(await shown(), payments);

      // A message that arrives knows about them too.
      expect(
        await _receive(noticeOut('75', 'SARA ALI', 'EC1002'), 4031, id: 7),
        isNull,
      );
      expect(await shown(), payments);
    });

    test('come in whoever has the same number', () async {
      final profiles = ProfileRepository();
      final [mine, other] = [
        for (final name in ['Mine', 'Shop'])
          await profiles.saveProfile(Profile(name: name, createdAt: _noon)),
      ];
      await profiles.setActiveProfile(mine);
      // Another bank's payment, and one of another profile on this phone.
      for (final (reference, bank, profile) in [
        ('EC1001', 1, mine),
        ('EC1002', lakeside.id, other),
      ]) {
        await TransactionRepository().saveTransaction(
          Transaction(
            amount: 10,
            reference: reference,
            type: 'DEBIT',
            bankId: bank,
            profileId: profile,
            time: _at(0).toIso8601String(),
          ),
          skipAutoCategorization: true,
        );
      }
      await bringIn([
        await readSms(alertOut('400', '600.00'), _at(0)),
        await readSms(noticeOut('400', 'HANA GIRMA', 'EC1001'), _at(20)),
        await readSms(alertOut('75', '525.00'), _at(4000)),
        await readSms(noticeOut('75', 'SARA ALI', 'EC1002'), _at(4030)),
      ]);
      expect(await shown(), ['75 SARA ALI 525.00', '400 HANA GIRMA 600.00']);
    });

    test('are payments of their own when the other message is not kept',
        () async {
      await _receive(_alert, 0);
      final db = await DatabaseHelper.instance.database;
      await db.delete('transaction_source_sms');
      await bringIn([await readSms(_notice, _at(77))]);
      expect(await _payments(), hasLength(2));
    });
  });

  test('removing the last account of the bank starts over', () async {
    await _receive(_notice, 0);
    await _receive(_alert, 77);
    await AccountRepository()
        .deleteAccount(lakesideAccount.accountNumber, lakeside.id);
    expect(await JoinedSmsRepository().getForBank(lakeside.id), isEmpty);

    await AccountRepository().saveAccount(lakesideAccount);
    await _receive(_alert, 78, id: 42);
    expect((await _payments()).single.currentBalance, '14.04');
  });

  test('only the first message sends a notification', () async {
    final shown = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'show') {
        shown.add((call.arguments as Map)['payload'] as String? ?? '');
      }
      return call.method == 'initialize' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await _receive(_notice, 0, notifyUser: true);
    await _receive(_alert, 77, notifyUser: true);
    expect(await _payments(), hasLength(1));
    expect(shown, ['tx:EC100028708889']);
  });

  test('a message that waited in Failed Parsings is dealt with', () async {
    await _receive(_alert, 0);
    final result = await SmsService.retryFailedParse(
      _notice,
      'LAKESIDE',
      messageDate: _at(77),
      skipAutoCategorization: true,
    );
    expect(result.status, ParseStatus.duplicate);
    expect(result.isResolved, isTrue);
    expect(result.joinedTo?.receiver, 'HANA GIRMA DESTA');
  });

  test('the category that goes with the name comes with the name', () async {
    final db = await DatabaseHelper.instance.database;
    final category = (await db.query(
      'categories',
      columns: ['id'],
      where: "flow = 'expense'",
      limit: 1,
    ))
        .single['id'] as int;
    await NotificationSettingsService.instance
        .setAutoCategorizationEnabled(true);
    await AutoCategorizationService.instance.upsertRule(
      counterparty: 'HANA GIRMA DESTA',
      flow: 'expense',
      categoryId: category,
    );

    Future<void> receive(String body, int second) => SmsService.processMessage(
          body,
          'LAKESIDE',
          messageDate: _at(second),
          allowRemoteBankFetch: false,
        );
    await receive(_alert, 0);
    expect((await _payments()).single.categoryId, isNull);
    await receive(_notice, 77);
    expect((await _payments()).single.categoryId, category);
  });

  test('cash from an ATM is counted, whichever message says so', () async {
    await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
      bankId: lakeside.id,
      senderId: 'LAKESIDE',
      regex: r'you withdrew cash: (?<amount>\d+) Birr',
      type: 'DEBIT',
      skeleton: 'cash',
      hasAccount: false,
      exampleBody: '',
      createdAt: DateTime(2026, 8, 1),
    ));
    // Withdrawals from before the profile was made don't count as cash.
    final soon = DateTime.now().add(const Duration(days: 1));
    Future<void> receive(String body, int second) => SmsService.processMessage(
          body,
          'LAKESIDE',
          messageDate: soon.add(Duration(seconds: second)),
          allowRemoteBankFetch: false,
          skipAutoCategorization: true,
        );
    await receive(alertOut('300', '20.00'), 0);
    await receive(
      'Dear Customer, you withdrew cash: 300 Birr. ATM withdrawal at Bole.',
      30,
    );
    expect(await _payments(), hasLength(1));
    final all = await TransactionRepository().getTransactions();
    final cash = all.where((payment) => payment.bankId == CashConstants.bankId);
    expect(cash.single.amount, 300);
  });
}
