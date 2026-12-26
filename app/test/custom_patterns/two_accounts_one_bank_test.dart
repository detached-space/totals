import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/account_identity.dart';

import 'paired_sms_samples.dart';

const _cbeId = 1;

final Bank _cbe = Bank(
  id: _cbeId,
  name: 'Commercial Bank of Ethiopia',
  shortName: 'CBE',
  codes: const ['CBE'],
  image: 'assets/images/cbe.png',
  maskPattern: 3,
  uniformMasking: true,
  simBased: false,
);
final Bank _telebirr = Bank(
  id: 6,
  name: 'Telebirr',
  shortName: 'Telebirr',
  codes: const ['127'],
  image: 'assets/images/telebirr.png',
  maskPattern: 0,
  uniformMasking: false,
  simBased: true,
);

Account _account(
  String number,
  String holder, {
  int bank = 98,
  int? subscription,
  bool isDefault = false,
}) =>
    Account(
      accountNumber: number,
      bank: bank,
      balance: 0,
      accountHolderName: holder,
      smsSubscriptionId: subscription,
      isDefault: isDefault,
    );

/// A bank somebody taught, and CBE in the wording Totals reads by itself. Both
/// say whose account it is, and which one.
const _taughtPattern = r'account (?<account>[\d*]+) has been debited with ETB '
    r'(?<amount>\d[\d,]*(?:\.\d+)?) to (?<receiver>.+?) on .+? Balance: ETB '
    r'(?<balance>\d[\d,]*(?:\.\d+)?)\. Ref: (?<reference>[A-Z0-9]+)';

String _taughtSms(
  String hello,
  String account,
  String amount,
  String balance,
  int day,
) =>
    '$hello, your account $account has been debited with ETB $amount to HANA '
    'GIRMA on $day/12/2026 at 09:15. Balance: ETB $balance. Ref: FT2635$day.';

String _cbeSms(
  String hello,
  String account,
  String amount,
  String balance,
  int day,
) =>
    '$hello your Account $account has been debited with ETB $amount. Your '
    'Current Balance is ETB $balance. Thank you for Banking with CBE!';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('whose account an SMS is about', () {
    final salary = _account('1000123455678', 'Abebe Kebede', isDefault: true);
    final savings = _account('1000777779911', 'Abebe Kebede');
    final hana = _account('1000555554477', 'Hana Girma');

    Account? owner(
      String body,
      List<Account> accounts, {
      String? parsed,
      int? subscription,
      Bank? bank,
    }) =>
        resolveSmsOwnership(
          bank: bank ?? lakeside,
          accounts: accounts,
          messageBody: body,
          parsedAccountNumber: parsed,
          sourceSubscriptionId: subscription,
        );

    test('the account number decides between two accounts of one person', () {
      final accounts = [salary, savings];
      for (final body in const [
        'Dear Abebe, your account 1000****9911 has been debited with ETB 40.',
        'Dear Abebe your Account 1*********9911 has been debited with ETB 40.',
        'Dear Abebe, your account 1000777779911 has been debited with ETB 40.',
        'Dear Abebe Kebede, Your A/C 1000***779911 has been Debited with ETB 40',
        'Dear Abebe, your Acc 1*79911 has been debited ETB 40 on 13/08/2026.',
        'Dear Abebe, your Lakeside account ****9911 was debited with ETB 40.',
        'Dear Abebe, your savings account No. 1000****9911 500.00 ETB debited',
        "Dear Abebe, ETB 40 came to your bank account '1000****9911'.",
      ]) {
        expect(owner(body, accounts), same(savings), reason: body);
      }
      // The pattern read the number, but the message doesn't say "your".
      expect(
        owner('Dear Abebe, A/C 1000****9911 debited.', accounts,
            parsed: '9911'),
        same(savings),
      );
      // From one own account to the other: the pattern knows which is which.
      expect(
        owner(
          'Dear Abebe, ETB 40 went from your account 1000****5678 to your '
          'account 1000****9911.',
          accounts,
          parsed: '5678',
        ),
        same(salary),
      );
      // Nothing says which of the two it is.
      expect(owner('Dear Abebe, you received ETB 40.', accounts), isNull);
    });

    test('it also decides against the greeting', () {
      final accounts = [salary, hana];
      expect(
        owner(
          'Dear Abebe, your account 1000****4477 has been debited.',
          accounts,
          parsed: '4477',
        ),
        same(hana),
      );
      // A number the pattern read can be the other person's.
      expect(
        owner(
          'Dear Abebe, you sent ETB 40 to HANA GIRMA 1000****4477.',
          accounts,
          parsed: '4477',
        ),
        same(salary),
      );
      expect(
        owner(
          'Dear Abebe, your transfer to account 1000****4477 was successful.',
          accounts,
        ),
        same(salary),
        reason: 'not his account, but the one the money went to',
      );
      // Without a comma, the greeting ends where the sentence starts.
      expect(
        owner(
          'Dear Abebe your Account 1*********0000 has been Credited with ETB '
          '500.00 from Hana Girma, on 12/12/2026.',
          accounts,
        ),
        same(salary),
      );
    });

    test('a number that fits nobody changes nothing: people mistype', () {
      const body = 'Dear Abebe, your account 1000****9911 has been debited.';
      expect(owner(body, [salary]), same(salary));
      expect(owner(body, [salary, hana]), same(salary));
    });

    test('someone who is not registered never gets anything', () {
      const body = 'Dear KIDIST, your account 1000****9911 has been debited '
          'with ETB 50.00 to ABEBE KEBEDE.';
      expect(owner(body, [salary, savings], parsed: '9911'), isNull);
      expect(greetsSomeoneElse(body, [salary, savings]), isTrue);
      expect(
        greetsSomeoneElse('Dear Abebe, hello.', [salary, savings]),
        isFalse,
      );
      expect(greetsSomeoneElse('Dear Customer, hello.', [salary]), isFalse);
    });

    test('the SIM of a bank account says nothing about which one it is', () {
      final bound = _account('1000123455678', 'Abebe Kebede', subscription: 1);
      expect(
        owner(
          'Dear Customer, A/C 1000****9911 has been debited.',
          [bound, savings],
          parsed: '9911',
          subscription: 1,
        ),
        same(savings),
      );
    });

    test('wallets still go by the greeting and the SIM', () {
      final abebe = _account('0911223344', 'Abebe', bank: 6, subscription: 1);
      final other = _account('0922334455', 'Hana', bank: 6, subscription: 2);
      expect(
        owner(
          'Dear Abebe, ETB 40 left your telebirr account 251922334455.',
          [abebe, other],
          bank: _telebirr,
          parsed: '251922334455',
        ),
        same(abebe),
      );
      expect(
        owner(
          'Your transfer was successful.',
          [abebe, other],
          bank: _telebirr,
          parsed: '0922334455',
          subscription: 1,
        ),
        same(abebe),
      );
    });
  });

  group('adding the second account', () {
    setUpAll(() async {
      dotenv.loadFromString(
        envString: 'SHARED_EXPENSES_URL=https://example.invalid',
      );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      // A folder of its own: other test files open totals.db at the same time.
      await databaseFactoryFfi.setDatabasesPath(
        '${Directory.systemTemp.path}/totals_two_accounts_test',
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
      await CustomSmsPatternRepository().insertPattern(CustomSmsPattern(
        bankId: lakeside.id,
        senderId: 'LAKESIDE',
        regex: _taughtPattern,
        type: 'DEBIT',
        skeleton: 'debited',
        hasAccount: true,
        exampleBody: '',
        createdAt: DateTime(2026, 12, 1),
      ));
    });

    Future<void> add(int bankId, String number, {String? holder}) async {
      final made = await AccountRegistrationService().registerAccount(
        accountNumber: number,
        accountHolderName: holder ?? 'Abebe Kebede',
        bankId: bankId,
        // The old messages aren't read again: what is there gets sorted.
        syncPreviousSms: false,
      );
      expect(made, isNotNull);
    }

    /// What the cards on Money show: the end of the number, how many payments
    /// and the balance. The web dashboard shows the stored balance.
    Future<List<String>> cards(int bankId) async {
      final provider = TransactionProvider();
      await provider.loadData();
      final shown = [
        for (final card in provider.accountSummaries)
          if (card.bankId == bankId)
            '${card.accountNumber.substring(card.accountNumber.length - 4)}: '
                '${card.totalTransactions.round()}, ${card.balance}',
      ];
      provider.dispose();
      final stored = {
        for (final account in await AccountRepository().getAccounts())
          if (account.bank == bankId)
            account.accountNumber.substring(account.accountNumber.length - 4):
                account.balance,
      };
      for (final card in shown) {
        final number = card.split(':').first;
        expect(card, endsWith(' ${stored[number]}'), reason: 'stored');
      }
      return shown..sort();
    }

    for (final (bank, sms, sender, masks) in [
      (lakeside, _taughtSms, 'LAKESIDE', ['1000****5678', '1000****9911']),
      (_cbe, _cbeSms, 'CBE', ['1*********5678', '1*********9911']),
    ]) {
      for (final hello in const ['Dear Abebe', 'Dear Customer']) {
        for (final numbers in [
          const ['1000123455678', '1000777779911'],
          masks,
        ]) {
          test(
              '${bank.shortName}, "$hello", ${numbers.last}: each gets its own',
              () async {
            Future<Transaction?> receive(
              String mask,
              String amount,
              String balance,
              int day,
            ) =>
                SmsService.processMessage(
                  sms(hello, mask, amount, balance, day),
                  sender,
                  messageDate: DateTime(2026, 12, day, 9, 15),
                  allowRemoteBankFetch: false,
                  skipAutoCategorization: true,
                );

            await add(bank.id, numbers.first);
            await receive(masks.last, '40.00', '2,385.90', 17);
            await receive(masks.first, '300.00', '9,670.15', 19);
            await receive(masks.last, '75.50', '2,310.40', 21);
            await receive(masks.first, '1,250.00', '8,420.15', 23);

            await add(bank.id, numbers.last);
            expect(await cards(bank.id), [
              '5678: 2, 8420.15',
              '9911: 2, 2310.4',
            ]);

            final fresh = await receive(masks.last, '20.00', '2,290.40', 24);
            expect(fresh?.ownerAccountNumber, numbers.last);
            expect(await cards(bank.id), [
              '5678: 2, 8420.15',
              '9911: 3, 2290.4',
            ]);
          });
        }
      }
    }

    /// What Money shows for the bank as a whole.
    Future<double> total(int bankId) async {
      final provider = TransactionProvider();
      await provider.loadData();
      final shown = provider.bankSummaries
          .singleWhere((summary) => summary.bankId == bankId)
          .totalBalance;
      provider.dispose();
      return shown;
    }

    test('an account that loses all its payments keeps no balance of them',
        () async {
      // All messages are about ...9911. The person added another account
      // first, or mistyped the number.
      await add(_cbeId, '1000123455678');
      Future<void> receive(String amount, String balance, int day) =>
          SmsService.processMessage(
            _cbeSms('Dear Abebe', '1*********9911', amount, balance, day),
            'CBE',
            messageDate: DateTime(2026, 12, day, 9, 15),
            allowRemoteBankFetch: false,
            skipAutoCategorization: true,
          );
      await receive('300.00', '9,670.15', 19);
      await receive('1,250.00', '8,420.15', 23);
      expect(await cards(_cbeId), ['5678: 2, 8420.15']);

      await add(_cbeId, '1000777779911');
      expect(await cards(_cbeId), ['5678: 0, 0.0', '9911: 2, 8420.15']);
      expect(await total(_cbeId), 8420.15);

      await receive('20.00', '8,400.15', 24);
      expect(await cards(_cbeId), ['5678: 0, 0.0', '9911: 3, 8400.15']);
      expect(await total(_cbeId), 8400.15);
    });

    test('also when the payment that brought the balance was deleted',
        () async {
      await add(_cbeId, '1000123455678');
      for (final (balance, day) in [('9,670.15', 19), ('8,420.15', 23)]) {
        await SmsService.processMessage(
          _cbeSms('Dear Abebe', '1*********9911', '300.00', balance, day),
          'CBE',
          messageDate: DateTime(2026, 12, day, 9, 15),
          allowRemoteBankFetch: false,
          skipAutoCategorization: true,
        );
      }
      final newest = (await TransactionRepository().getTransactions())
          .firstWhere((payment) => payment.bankId == _cbeId);
      await TransactionRepository()
          .deleteTransactionsByReferences([newest.reference]);
      await add(_cbeId, '1000777779911');
      expect(await cards(_cbeId), ['5678: 0, 0.0', '9911: 1, 9670.15']);
    });

    test('nor one that keeps payments without a balance', () async {
      for (final pattern in taughtLakesidePatterns()) {
        await CustomSmsPatternRepository().insertPattern(pattern);
      }
      Future<void> receive(String body, int day) => SmsService.processMessage(
            body,
            'LAKESIDE',
            messageDate: DateTime(2026, 12, day, 9),
            allowRemoteBankFetch: false,
            skipAutoCategorization: true,
          );
      const other = '00703***70219911';
      await add(lakeside.id, '0070312370214201');
      await receive(alertOut('400', '9000.00', account: other), 1);
      await receive(plainNotice('75', 'HANA GIRMA'), 2);
      await receive(alertOut('100', '8825.00', account: other), 3);
      expect(await cards(lakeside.id), ['4201: 3, 8825.0']);

      await add(lakeside.id, '0070312370219911');
      expect(await cards(lakeside.id), ['4201: 1, 0.0', '9911: 2, 8825.0']);
      expect(await total(lakeside.id), 8825);
    });

    test('nor when the person moves the payments by hand', () async {
      const first = '1000123455678';
      const second = '1000777779911';
      await add(lakeside.id, first);
      await add(lakeside.id, second);
      Future<void> receive(String balance, int day) =>
          SmsService.processMessage(
            _taughtSms('Dear Abebe', '1000****5678', '40', balance, day),
            'LAKESIDE',
            messageDate: DateTime(2026, 12, day, 9, 15),
            allowRemoteBankFetch: false,
            skipAutoCategorization: true,
          );
      await receive('960.00', 11);
      await receive('920.00', 12);
      await receive('880.00', 13);
      expect(await cards(lakeside.id), ['5678: 3, 880.0', '9911: 0, 0.0']);

      final provider = TransactionProvider();
      addTearDown(provider.dispose);
      await provider.loadData();
      Transaction from(int day) => provider.allTransactions
          .singleWhere((payment) => payment.reference == 'FT2635$day');
      await provider.updateAccountForTransaction(from(13), second);
      expect(await cards(lakeside.id), ['5678: 2, 920.0', '9911: 1, 880.0']);
      await provider.updateAccountForTransactions([from(11), from(12)], second);
      expect(await cards(lakeside.id), ['5678: 0, 0.0', '9911: 3, 880.0']);
      expect(await total(lakeside.id), 880);
    });

    Transaction payment(
      String reference, {
      String? number,
      String? owner,
      String? source,
      int bank = 98,
    }) =>
        Transaction(
          amount: 10,
          reference: reference,
          type: 'DEBIT',
          bankId: bank,
          time: '2026-12-20T09:15:00.000',
          accountNumber: number,
          ownerAccountNumber: owner,
          ownerAssignmentSource: source,
          sourceType: 'sms',
        );
    Future<Map<String, String?>> owners() async => {
          for (final item in await TransactionRepository().getTransactions())
            item.reference: item.ownerAccountNumber,
        };

    test('from the first import, without their messages', () async {
      const first = '1000123455678';
      const second = '1000777779911';
      await add(lakeside.id, first);
      await TransactionRepository().saveAllTransactions([
        payment('own', number: '5678', owner: first),
        payment('theirs', number: '9911', owner: first),
        payment('by hand',
            number: '9911',
            owner: first,
            source: Transaction.manualOwnerAssignment),
        payment('no number', owner: first),
        payment('unassigned', number: '9911'),
        payment('someone else',
            number: '9911', source: Transaction.conflictingOwnerAssignment),
        payment('mistyped', number: '0000', owner: first),
      ]);
      await add(lakeside.id, second);
      expect(await owners(), {
        'own': first,
        'theirs': second,
        'by hand': first,
        'no number': first,
        'unassigned': second,
        'someone else': null,
        'mistyped': first,
      });
    });

    test('a number that fits both stays where it is', () async {
      await add(lakeside.id, '1000123455678');
      await TransactionRepository().saveAllTransactions([
        payment('either', number: '5678', owner: '1000123455678'),
      ]);
      await add(lakeside.id, '2000999995678');
      expect(await owners(), {'either': '1000123455678'});
    });

    test('wallets stay as they are', () async {
      await add(_telebirr.id, '0911223344');
      await TransactionRepository().saveAllTransactions([
        payment('wallet', number: '0922334455', owner: '0911223344', bank: 6),
      ]);
      await add(_telebirr.id, '0922334455', holder: 'Hana Girma');
      expect(await owners(), {'wallet': '0911223344'});
      expect(
        await AccountOwnershipService.instance
            .movePaymentsToTheirAccount(_telebirr.id),
        0,
      );
    });
  });
}
