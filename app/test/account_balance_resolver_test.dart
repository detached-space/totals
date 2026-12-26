import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/account_balance_resolver.dart';

import 'custom_patterns/paired_sms_samples.dart';

final Account _salary = lakesideAccount;
final Account _savings = Account(
  accountNumber: '0070312370219911',
  bank: lakeside.id,
  balance: 50,
  accountHolderName: 'Abebe Kebede',
);

Transaction _payment(
  String time, {
  String? balance,
  Account? owner,
  String? reference,
}) =>
    Transaction(
      amount: 10,
      reference: reference ?? 'payment $time $balance',
      type: 'DEBIT',
      bankId: lakeside.id,
      time: time,
      currentBalance: balance,
      ownerAccountNumber: owner?.accountNumber,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the balance on the card', () {
    double shown(List<Transaction> payments, {bool isCash = false}) =>
        resolveDisplayedAccountBalance(
          account: _savings,
          accountTransactions: payments,
          cashBalanceDelta: 7,
          isCashAccount: isCash,
        );

    test("is the one of the account's newest message that shows one", () {
      expect(
        shown([
          _payment('2026-12-21T09:15:00.000'),
          _payment('2026-12-20T09:15:00.000', balance: '2,310.40'),
          _payment('2026-12-03T09:15:00.000', balance: '9,670.15'),
        ]),
        2310.40,
      );
      expect(
        shown([
          _payment('2026-12-03T09:15:00.000', balance: '9670.15'),
          _payment('2026-12-20T09:15:00.000', balance: '0.00'),
        ]),
        0,
        reason: 'nothing left is a balance too',
      );
    });

    test('is the stored one when no message shows one', () {
      expect(shown([]), 50);
      expect(shown([_payment('2026-12-20T09:15:00.000')]), 50);
      expect(
        shown([_payment('2026-12-20T09:15:00.000', balance: 'n/a')]),
        50,
      );
    });

    test('is the one on top of two in the same second', () {
      expect(
        shown([
          _payment('2026-12-20T09:15:00.000', balance: '80'),
          _payment('2026-12-20T09:15:00.000', balance: '90'),
        ]),
        80,
      );
    });

    test('of Cash is what was put in and taken out', () {
      expect(
        shown(
          [_payment('2026-12-20T09:15:00.000', balance: '80')],
          isCash: true,
        ),
        57,
      );
    });
  });

  group('two accounts at one bank', () {
    setUpAll(() async {
      dotenv.loadFromString(
        envString: 'SHARED_EXPENSES_URL=https://example.invalid',
      );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      // A folder of its own: other test files open totals.db at the same time.
      await databaseFactoryFfi.setDatabasesPath(
        '${Directory.systemTemp.path}/totals_account_balance_test',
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
      for (final pattern in taughtLakesidePatterns()) {
        await CustomSmsPatternRepository().insertPattern(pattern);
      }
    });

    Future<void> addAccounts() async {
      await AccountRepository().saveAccount(_salary);
      await AccountRepository().saveAccount(_savings);
    }

    Future<List<double>> stored() async {
      final accounts = await AccountRepository().getAccounts();
      return [
        for (final account in [_salary, _savings])
          accounts
              .singleWhere(
                  (item) => item.accountNumber == account.accountNumber)
              .balance,
      ];
    }

    Future<List<double>> cards() async {
      final provider = TransactionProvider();
      await provider.loadData();
      final shown = [
        for (final account in [_salary, _savings])
          provider.accountSummaries
              .singleWhere(
                  (card) => card.accountNumber == account.accountNumber)
              .balance,
      ];
      provider.dispose();
      return shown;
    }

    test('reading old messages later never brings an old balance back',
        () async {
      final messages = [
        (_salary, '900.00', 1),
        (_savings, '70.00', 2),
        (_salary, '800.00', 3),
        (_savings, '30.00', 4),
      ];
      // "Reparse accounts" starts with the newest, and a message that waited
      // in Failed Parsings can be read at any time.
      for (final order in [
        [3, 2, 1, 0],
        [2, 0, 3, 1],
      ]) {
        await addAccounts();
        expect(await stored(), [0, 50]);
        for (final index in order) {
          final (account, balance, day) = messages[index];
          final number = account.accountNumber;
          final result = await SmsService.retryFailedParse(
            alertOut(
              '10',
              balance,
              account: '${number.substring(0, 5)}***${number.substring(8)}',
            ),
            'LAKESIDE',
            messageDate: DateTime(2026, 12, day, 9, 15),
            skipAutoCategorization: true,
          );
          expect(result.transaction?.ownerAccountNumber, number);
        }
        expect(await stored(), [800, 30], reason: '$order');
        expect(await cards(), [800, 30], reason: '$order');
        await TransactionRepository().deleteTransactionsByReferences([
          for (final payment in await TransactionRepository().getTransactions())
            payment.reference,
        ]);
      }
    });

    test('after an import, the stored one is of the newest message', () async {
      await addAccounts();
      // Newest first, the way the inbox gives them.
      await TransactionRepository().saveAllTransactions([
        _payment('2026-12-23T09:15:00.000', owner: _savings),
        _payment('2026-12-20T09:15:00.000', balance: '800', owner: _salary),
        _payment('2026-12-03T09:15:00.000', balance: '900', owner: _salary),
      ]);
      await AccountOwnershipService.instance
          .refreshStoredBalances(bankId: lakeside.id);
      expect(await stored(), [800, 50]);
      expect(
        await cards(),
        [800, 50],
        reason: 'the second account has no message with a balance',
      );
    });
  });
}
