import 'dart:convert';
import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_export_import_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';

import 'paired_sms_samples.dart';

/// Two SMS about one payment, on a phone that got its payments from a backup
/// and then reads its inbox again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final savings = Account(
    accountNumber: '0070312370219911',
    bank: lakeside.id,
    balance: 0,
    accountHolderName: 'Abebe Kebede',
  );
  final noon = DateTime(2026, 8, 12, 12);
  DateTime at(int seconds) => noon.add(Duration(seconds: seconds));

  setUpAll(() async {
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_joined_backup_test',
    );
  });

  Future<void> teach(Bank bank) async {
    for (final pattern in taughtLakesidePatterns()) {
      await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
        bankId: bank.id,
        senderId: bank.codes.first,
        regex: pattern.regex,
        type: pattern.type,
        skeleton: pattern.skeleton,
        hasAccount: pattern.hasAccount,
        exampleBody: '',
        createdAt: pattern.createdAt,
      ));
    }
    SmsService.invalidateBankCache();
  }

  /// A phone that knows Lakeside Bank, as a bank of Totals' own list.
  Future<void> freshPhone() async {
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
  }

  /// A message arrives.
  Future<void> receive(String body, DateTime sent, {String? sender}) =>
      SmsService.processMessage(
        body,
        sender ?? 'LAKESIDE',
        messageDate: sent,
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      );

  /// "Reparse accounts" reads it from the inbox.
  Future<void> readAgain(String body, DateTime at, int id, {String? sender}) =>
      SmsService.retryFailedParse(
        body,
        sender ?? 'LAKESIDE',
        messageDate: at,
        sourceMessageId: id,
        skipAutoCategorization: true,
      );

  Future<List<String>> shown([int? bankId]) async => [
        for (final payment in await TransactionRepository().getTransactions())
          if (payment.bankId == (bankId ?? lakeside.id))
            '${payment.receiver} ${payment.currentBalance} '
                '${payment.accountNumber}/${payment.ownerAccountNumber}',
      ];

  Future<void> restoreOnNewPhone(String backup) async {
    await freshPhone();
    await DataExportImportService().importAllData(backup);
    SmsService.invalidateBankCache();
  }

  test('nothing doubles when the phone had been off', () async {
    final notice = noticeOut('400', 'SARA ALI', 'EC1');
    final alert = alertOut('400', '14.04');
    for (final newestFirst in [true, false]) {
      await freshPhone();
      await teach(lakeside);
      await AccountRepository().saveAccount(lakesideAccount);
      // Sent at 10:05. The phone was switched on at 13:00, and that's the time
      // the inbox has.
      final sent = DateTime(2026, 8, 12, 10, 5);
      final arrived = DateTime(2026, 8, 12, 13);
      await receive(alert, sent);
      await receive(notice, sent.add(const Duration(seconds: 40)));
      final before = await shown();
      expect(before, ['SARA ALI 14.04 4201/${lakesideAccount.accountNumber}']);

      await restoreOnNewPhone(await DataExportImportService().exportAllData());
      expect(await shown(), before);
      expect(
        await JoinedSmsRepository().getForBank(lakeside.id),
        hasLength(1),
      );
      final inbox = [(alert, arrived, 41), (notice, arrived, 42)];
      for (final (body, time, id) in newestFirst ? inbox.reversed : inbox) {
        await readAgain(body, time, id);
      }
      expect(await shown(), before, reason: 'newest first: $newestFirst');
    }
  });

  test('two accounts keep what is theirs, also without the list', () async {
    await freshPhone();
    await teach(lakeside);
    await AccountRepository().saveAccount(lakesideAccount);
    await AccountRepository().saveAccount(savings);
    final messages = [
      (noticeOut('250', 'SARA ALI', 'EC1'), at(0)),
      (alertOut('250', '88900.00'), at(10)),
      (noticeOut('250', 'DAWIT ALEMU', 'EC2'), at(100)),
      (alertOut('250', '40000.00', account: '00703***70219911'), at(110)),
    ];
    for (final (body, time) in messages) {
      await receive(body, time);
    }
    final before = [
      'DAWIT ALEMU 40000.00 9911/${savings.accountNumber}',
      'SARA ALI 88900.00 4201/${lakesideAccount.accountNumber}',
    ];
    expect(await shown(), before);

    final backup = await DataExportImportService().exportAllData();
    final withoutList = jsonEncode(
      (jsonDecode(backup) as Map<String, dynamic>)..remove('joinedSms'),
    );
    for (final (index, data) in [backup, withoutList].indexed) {
      await restoreOnNewPhone(data);
      for (final (id, (body, time)) in messages.indexed) {
        await readAgain(body, time, 900 + id);
      }
      expect(await shown(), before, reason: 'backup $index');
      final balances = {
        for (final account in await AccountRepository().getAccounts())
          account.accountNumber: account.balance,
      };
      expect(balances[lakesideAccount.accountNumber], 88900);
      expect(balances[savings.accountNumber], 40000);
    }
  });

  test('a phone that has read its inbox already gets nothing twice', () async {
    Future<void> phoneWith(List<String> messages) async {
      await freshPhone();
      await teach(lakeside);
      await AccountRepository().saveAccount(lakesideAccount);
      for (final (index, body) in messages.indexed) {
        await receive(body, at(20 * index));
      }
    }

    final notice = noticeOut('400', 'SARA ALI', 'EC1');
    final alert = alertOut('400', '14.04');
    for (final (first, second) in [(alert, notice), (notice, alert)]) {
      final reason = 'first: ${first.substring(0, 12)}';
      await phoneWith([first, second]);
      final before = await shown();
      final backup = await DataExportImportService().exportAllData();

      // The new phone saved the payment from the other one of the two.
      await phoneWith([second, first]);
      expect(await shown(), before);
      await DataExportImportService().importAllData(backup);
      expect(await shown(), before, reason: reason);

      // Only the one SMS was read on it.
      await phoneWith([second]);
      await DataExportImportService().importAllData(backup);
      expect(await shown(), hasLength(1), reason: reason);

      // The old phone only had the one that came second here.
      await phoneWith([first]);
      final one = await DataExportImportService().exportAllData();
      await phoneWith([second, first]);
      await DataExportImportService().importAllData(one);
      expect(await shown(), before, reason: reason);
    }
  });

  test('the rent of every month comes back', () async {
    await freshPhone();
    await teach(lakeside);
    await AccountRepository().saveAccount(lakesideAccount);
    final rent = plainNotice('4000', 'HANA GIRMA');
    final months = [
      for (final month in [8, 9, 10]) DateTime(2026, month, 1, 9)
    ];
    for (final month in months) {
      await receive(rent, month);
    }
    final before = await shown();
    expect(before, hasLength(3));
    final backup = await DataExportImportService().exportAllData();
    await restoreOnNewPhone(backup);
    expect(await shown(), before);
    // And only once, however often.
    await DataExportImportService().importAllData(backup);
    for (final (id, month) in months.indexed) {
      await readAgain(rent, month, 900 + id);
    }
    expect(await shown(), before);
  });

  test('a bank that gets another number keeps its joined messages', () async {
    Bank added(int id, String name, String sender) => Bank(
          id: id,
          name: name,
          shortName: name,
          codes: [sender],
          image: CustomPatternConstants.customBankImage,
          maskPattern: 4,
          uniformMasking: true,
          simBased: false,
        );
    await freshPhone();
    final qx = added(10000, 'Qx Pay', 'QXPAY');
    await CustomSmsPatternRepository().upsertBank(qx);
    await teach(qx);
    await AccountRepository().saveAccount(Account(
      accountNumber: lakesideAccount.accountNumber,
      bank: qx.id,
      balance: 0,
      accountHolderName: 'Abebe Kebede',
    ));
    final notice = noticeOut('400', 'SARA ALI', 'EC1');
    final alert = alertOut('400', '14.04');
    // The two arrive when the phone is switched on again.
    final sent = DateTime(2026, 8, 12, 10, 5);
    await receive(alert, sent, sender: 'QXPAY');
    await receive(notice, sent, sender: 'QXPAY');
    final before = await shown(qx.id);
    expect(before, hasLength(1));
    final backup = await DataExportImportService().exportAllData();

    // Here the first bank that was added is another one.
    await freshPhone();
    await CustomSmsPatternRepository()
        .upsertBank(added(10000, 'Zed Bank', 'ZEDBANK'));
    await DataExportImportService().importAllData(backup);
    SmsService.invalidateBankCache();
    final moved = (await SmsService.getRelevantBank(
      'QXPAY',
      allowRemoteFetch: false,
    ))!;
    expect(moved.id, 10001);
    expect(await shown(moved.id), before);
    expect(await JoinedSmsRepository().getForBank(moved.id), hasLength(1));

    final arrived = DateTime(2026, 8, 12, 13);
    await readAgain(alert, arrived, 41, sender: 'QXPAY');
    await readAgain(notice, arrived, 42, sender: 'QXPAY');
    expect(await shown(moved.id), before);
  });

  test('the list goes with its bank and its payments', () async {
    await freshPhone();
    await teach(lakeside);
    await AccountRepository().saveAccount(lakesideAccount);
    for (final (month, number) in [(7, 'EC7'), (8, 'EC8')]) {
      final time = DateTime(2026, month, 12, 9);
      await receive(noticeOut('400', 'SARA ALI', number), time);
      await receive(
        alertOut('400', '$month.04'),
        time.add(const Duration(seconds: 20)),
      );
    }
    Future<List<Object?>> exported(DataExportOptions options) async {
      final data = await DataExportImportService().exportAllData(
        options: options,
      );
      return [
        for (final row in (jsonDecode(data) as Map)['joinedSms'] as List)
          (row as Map)['transactionReference'],
      ];
    }

    expect(await exported(const DataExportOptions()), ['EC7', 'EC8']);
    expect(await exported(const DataExportOptions(bankIds: {1})), isEmpty);
    expect(
      await exported(DataExportOptions(transactionStart: DateTime(2026, 8))),
      ['EC8'],
    );

    final backup = await DataExportImportService().exportAllData();
    Map<String, dynamic> imported(Set<int> bankIds) =>
        DataExportImportService.prepareImportPayload(
          backup,
          options: DataImportOptions(bankIds: bankIds),
        );
    expect(imported({lakeside.id})['joinedSms'], hasLength(2));
    expect(imported({1})['joinedSms'], isEmpty);
    // What a message said isn't in it, only which one it was.
    final row = (jsonDecode(backup) as Map)['joinedSms'].first as Map;
    expect(row.keys, isNot(contains('id')));
    expect(jsonEncode(row), isNot(contains('SARA')));
  });
}
