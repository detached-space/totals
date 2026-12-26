import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/sms_transaction_source.dart';

import 'made_up_inbox.dart';
import 'paired_sms_samples.dart';

const _salary = '1000123455678';
const _savings = '1000777779911';

/// One message of the bank, in the inbox and as the payment it was saved as.
class _Sms {
  _Sms(this.body, this.day);

  final String body;
  final int day;

  DateTime get at => DateTime(2026, 12, day, 9, 15);
  String get reference => 'payment $day';

  InboxSms inInbox() =>
      InboxSms(id: 1000 + day, address: 'LAKESIDE', body: body, date: at);

  Transaction saved({String? number, String? owner, String? balance}) {
    final source = SmsTransactionSource.fromParts(
      bankId: lakeside.id,
      messageId: 1000 + day,
      senderAddress: 'LAKESIDE',
      body: body,
    );
    return Transaction(
      amount: 10,
      reference: reference,
      type: 'DEBIT',
      bankId: lakeside.id,
      time: at.toIso8601String(),
      accountNumber: number,
      ownerAccountNumber: owner,
      currentBalance: balance,
      sourceType: source.sourceType,
      sourceMessageId: source.sourceMessageId,
      sourceFingerprint: source.sourceFingerprint,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_account_reconcile_test',
    );
    // SMS access is granted.
    messenger.setMockMethodCallHandler(
      permissions,
      (call) async => call.method == 'checkPermissionStatus' ? 1 : null,
    );
  });

  tearDownAll(() {
    messenger.setMockMethodCallHandler(permissions, null);
    SmsInbox.instance = SmsInbox();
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
  });

  Future<void> addAccounts(Map<String, String> holders) async {
    for (final entry in holders.entries) {
      await AccountRepository().saveAccount(Account(
        accountNumber: entry.key,
        bank: lakeside.id,
        balance: 0,
        accountHolderName: entry.value,
      ));
    }
  }

  /// Brings [messages] in as payments, newest first like the first import
  /// does, then reads their messages again.
  Future<Map<String, String?>> reconcile(
      Map<_Sms, Transaction> messages) async {
    final newestFirst = messages.keys.toList()
      ..sort((a, b) => b.day.compareTo(a.day));
    SmsInbox.instance = MadeUpInbox([
      for (final message in newestFirst) message.inInbox(),
    ]);
    await TransactionRepository().saveAllTransactions([
      for (final message in newestFirst) messages[message]!,
    ]);
    await AccountOwnershipService.instance.reconcile(bankId: lakeside.id);
    return {
      for (final payment in await TransactionRepository().getTransactions())
        payment.reference: payment.ownerAccountNumber,
    };
  }

  Future<Map<String, double>> storedBalances() async => {
        for (final account in await AccountRepository().getAccounts())
          if (account.bank == lakeside.id)
            account.accountNumber: account.balance,
      };

  test('each account gets its own payments and its newest balance', () async {
    await addAccounts({_salary: 'Abebe Kebede', _savings: 'Abebe Kebede'});
    _Sms sms(String mask, int day) =>
        _Sms('Dear Abebe, your account $mask has been debited.', day);
    final salaryOld = sms('1000****5678', 3);
    final salaryNew = sms('1000****5678', 20);
    final savingsOld = sms('1000****9911', 5);
    final savingsNew = sms('1000****9911', 18);
    // The first account got them all while it was the only one, and the
    // pattern didn't read the number.
    final owners = await reconcile({
      salaryOld: salaryOld.saved(owner: _salary, balance: '9670.15'),
      salaryNew: salaryNew.saved(owner: _salary, balance: '8420.15'),
      savingsOld: savingsOld.saved(owner: _salary, balance: '2385.90'),
      savingsNew: savingsNew.saved(owner: _salary, balance: '2310.40'),
    });
    expect(owners, {
      'payment 3': _salary,
      'payment 5': _savings,
      'payment 18': _savings,
      'payment 20': _salary,
    });
    expect(await storedBalances(), {_salary: 8420.15, _savings: 2310.40});
  });

  test('the repair of an old install leaves no balance twice', () async {
    // While the first account was the only one it got every payment, and with
    // the last one the balance. Then the right account was added, and new
    // payments went there.
    await addAccounts({_salary: 'Abebe Kebede', _savings: 'Abebe Kebede'});
    final accounts = await AccountRepository().getAccounts();
    await AccountRepository().saveAccount(Account(
      accountNumber: _salary,
      bank: lakeside.id,
      balance: 9420.15,
      accountHolderName: accounts.first.accountHolderName,
    ));
    _Sms sms(int day) =>
        _Sms('Dear Abebe, your account 1000****9911 was debited, $day.', day);
    final [first, last, fresh] = [sms(10), sms(12), sms(14)];
    final messages = {
      first: first.saved(owner: _salary, balance: '9670.15'),
      last: last.saved(owner: _salary, balance: '9420.15'),
      fresh: fresh.saved(owner: _savings, balance: '8420.15'),
    };
    expect(await reconcile(messages), {
      for (final message in messages.keys) message.reference: _savings,
    });
    expect(await storedBalances(), {_salary: 0, _savings: 8420.15});
  });

  test('a balance that was left behind earlier goes too', () async {
    // An older version had moved the payment, and not the balance.
    await addAccounts({_salary: 'Abebe Kebede', _savings: 'Abebe Kebede'});
    Future<Map<String, double>> repaired(double leftBehind) async {
      await AccountRepository().saveAccount(Account(
        accountNumber: _salary,
        bank: lakeside.id,
        balance: leftBehind,
        accountHolderName: 'Abebe Kebede',
      ));
      final sms =
          _Sms('Dear Abebe, your account 1000****9911 was debited.', 10);
      await reconcile({sms: sms.saved(owner: _savings, balance: '9,670.15')});
      return storedBalances();
    }

    expect(await repaired(9670.15), {_salary: 0, _savings: 9670.15});
    // One that no other payment shows is its own: its payments were deleted.
    expect(await repaired(50), {_salary: 50, _savings: 9670.15});
  });

  test('a payment that is nobody\'s after all takes its balance along',
      () async {
    // KIDIST has no account here, and her payment was put on Abebe's.
    await addAccounts({_salary: 'Abebe Kebede'});
    await AccountRepository().saveAccount(Account(
      accountNumber: _salary,
      bank: lakeside.id,
      balance: 14.04,
      accountHolderName: 'Abebe Kebede',
    ));
    final kidist = _Sms('Dear KIDIST, you sent ETB 10 to ABEBE KEBEDE.', 5);
    expect(
      await reconcile({
        kidist: kidist.saved(owner: _salary, balance: '14.04'),
      }),
      {'payment 5': null},
    );
    expect(await storedBalances(), {_salary: 0});
  });

  test('a payment without a number stays where it is', () async {
    // Two ways to write one name: "Dear Abebe" can be either.
    await addAccounts({_salary: 'Abebe Kebede', _savings: 'Abebe K'});
    final plain = _Sms('Dear Abebe, you received ETB 10.', 3);
    final generic = _Sms('Dear Customer, you received ETB 10.', 4);
    final kidist = _Sms('Dear KIDIST, you sent ETB 10 to ABEBE KEBEDE.', 5);
    // Another account is the default now. That doesn't move what is there.
    await AccountRepository()
        .setDefaultAccount(accountNumber: _savings, bank: lakeside.id);
    final fresh = _Sms('Dear Customer, you sent ETB 10.', 6);
    expect(
      await reconcile({
        plain: plain.saved(owner: _salary),
        generic: generic.saved(owner: _salary),
        kidist: kidist.saved(owner: _salary),
        fresh: fresh.saved(),
      }),
      {
        'payment 3': _salary,
        'payment 4': _salary,
        'payment 5': null,
        'payment 6': _savings,
      },
    );
  });

  test('a payment of two messages keeps the account the second one named',
      () async {
    await addAccounts({_salary: 'Abebe Kebede', _savings: 'Abebe Alemu'});
    final notice = _Sms('Dear Abebe Kebede, you sent ETB 10 to HANA.', 3);
    final payment = notice.saved(number: '9911', owner: _savings);
    final second = SmsReading(
      pattern: 'alert',
      textKey: 'alert',
      payment: Transaction(
        amount: 10,
        reference: '98_alert',
        type: 'DEBIT',
        bankId: lakeside.id,
        sourceFingerprint: 'alert',
      ),
    );
    await JoinedSmsRepository().apply(
      PairedSmsPlan(toRemember: [joinedSmsFor(second, payment)]),
    );
    expect(await reconcile({notice: payment}), {'payment 3': _savings});
  });
}
