import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/left_out_sms_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/data_export_import_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _shown = '1000****5678';
const _whole = '1000123455678';
const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA'];

InboxSms _debit(int day, {String account = _shown}) => sms(
      'COOPayEBIRR',
      'Dear Customer, your account $account has been debited with ETB '
      '${100 + day}.50 to ${_names[day % 3]} on $day/11/2026. '
      'Balance: ETB ${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      DateTime(2026, 11, day, 9),
    );

Future<Bank> _coop() async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);

/// Teaches the bank from the newest of [type].
Future<void> _teach(List<InboxSms> type) async {
  final day = type.first.date!.day;
  await teach(
    await _coop(),
    type.first,
    {
      SmsTemplateField.account: _shown,
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.counterparty: _names[day % 3],
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    },
    isCredit: false,
    type: type,
  );
}

/// Add Account, until its old payments are in.
Future<Account?> _add(
  String number, {
  String holder = 'Abebe',
  bool wantsOldPayments = true,
}) async {
  final done = Completer<void>();
  final account = await AccountRegistrationService().registerAccount(
    accountNumber: number,
    accountHolderName: holder,
    bankId: listedBankId,
    syncPreviousSms: wantsOldPayments,
    onSyncComplete: done.complete,
  );
  if (account != null && wantsOldPayments) {
    // When it was there with its payments, nothing comes in.
    await done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
  }
  return account;
}

Future<List<Account>> _accounts() async => [
      for (final account in await AccountRepository().getAccounts())
        if (account.bank == listedBankId) account,
    ];

/// What Money shows for each account: its number and how many payments.
Future<Map<String, int>> _onMoney() async {
  final provider = TransactionProvider();
  addTearDown(provider.dispose);
  await provider.loadData();
  return {
    for (final account in provider.accountSummaries)
      if (account.bankId == listedBankId)
        account.accountNumber: provider
            .transactionsForAccount(listedBankId, account.accountNumber)
            .length,
    if (provider.unmatchedTransactionsForBank(listedBankId)
        case final other when other.isNotEmpty)
      'other': other.length,
  };
}

Future<void> _pause() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_complete_account_test'));

  test('the whole number completes an account with stars, and everything that '
      'hangs on it comes along', () async {
    final type = [for (var day = 6; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await _teach(type);
    await _add(_shown);
    final repository = AccountRepository();
    await repository.updateAccountPreferences(
      accountNumber: _shown,
      bank: listedBankId,
      includeInTotals: false,
    );
    final typed = Transaction(
      amount: 77,
      reference: buildManualTransactionReference(listedBankId, 1),
      bankId: listedBankId,
      type: 'DEBIT',
      time: DateTime(2026, 11, 9).toIso8601String(),
      accountNumber: _shown,
      ownerAccountNumber: _shown,
      ownerAssignmentSource: Transaction.manualOwnerAssignment,
    );
    await TransactionRepository().saveTransaction(typed);
    await deleteLikeTheUser([(await payments()).first]);
    final db = await DatabaseHelper.instance.database;
    final rule = <String, Object?>{
      'destinationId': 1,
      'name': 'Mine',
      'entity': 'transactions',
      'filterJson': jsonEncode({
        'accountKeys': ['$_shown|$listedBankId', '5107******011|4'],
      }),
      'pathTemplate': '/',
      'createdAt': '',
      'updatedAt': '',
    };
    await db.insert('sync_rules', rule);
    expect(await _onMoney(), {_shown: 6});

    final account = await _add(_whole, holder: 'Abebe Kebede');
    expect(account?.accountNumber, _whole);
    final now = (await _accounts()).single;
    expect(now.accountNumber, _whole);
    expect(now.accountHolderName, 'Abebe Kebede');
    expect(now.isDefault, isTrue);
    expect(now.includeInTotals, isFalse);
    expect(now.balance, closeTo(8940.15, 0.001));

    expect(await _onMoney(), {_whole: 6});
    final saved = await payments();
    expect({for (final payment in saved) payment.ownerAccountNumber}, {_whole});
    // The number in the SMS stays what the SMS says.
    expect(
      {
        for (final payment in saved)
          isManuallyAddedTransaction(payment): payment.accountNumber,
      },
      {true: _whole, false: '5678'},
    );
    expect(
      saved.singleWhere(isManuallyAddedTransaction).ownerAssignmentSource,
      Transaction.manualOwnerAssignment,
    );
    // The payment that was deleted still belongs to it.
    expect(
      (await LeftOutSmsRepository()
              .getForBank(listedBankId, profileId: now.profileId))
          .single
          .accountNumber,
      _whole,
    );
    expect(
      jsonDecode(
        (await db.query('sync_rules')).single['filterJson']! as String,
      ),
      {
        'accountKeys': ['$_whole|$listedBankId', '5107******011|4'],
      },
    );
  });

  test('the other way round, and any other number of an account, is refused',
      () async {
    await freshPhone();
    final service = AccountRegistrationService();
    await addAccount(listedBankId, _whole);
    for (final number in [_shown, '5678', _whole, '1000 1234 55678']) {
      expect(await service.useOf(number, listedBankId),
          AccountNumberUse.isThere,
          reason: number);
      expect(await _add(number), isNull, reason: number);
    }
    expect((await _accounts()).single.accountNumber, _whole);

    // A second account at the bank, first with stars and then in full. The
    // first one isn't touched.
    expect(await service.useOf('1000****9911', listedBankId),
        AccountNumberUse.isNew);
    await _add('1000****9911', wantsOldPayments: false);
    expect(await service.useOf('1000987659911', listedBankId),
        AccountNumberUse.completes);
    // The digits that show are not the whole number.
    expect(await service.useOf('10009911', listedBankId),
        AccountNumberUse.isThere);
    await _add('1000987659911', wantsOldPayments: false);
    expect(
      {for (final account in await _accounts()) account.accountNumber},
      {_whole, '1000987659911'},
    );
  });

  test('a phone number is there already however it is typed', () async {
    await freshPhone();
    await addAccount(listedBankId, '0911223344');
    for (final number in [
      '911223344',
      '251911223344',
      '+251911223344',
      '2519****3344',
    ]) {
      expect(await _add(number), isNull, reason: number);
    }
    expect((await _accounts()).single.accountNumber, '0911223344');
  });

  test('the last four digits can be completed too', () async {
    await freshPhone();
    await addAccount(listedBankId, '5678', holder: 'Abebe Kebede');
    // The name the form filled in says less than what is there.
    await _add(_whole);
    final account = (await _accounts()).single;
    expect(account.accountNumber, _whole);
    expect(account.accountHolderName, 'Abebe Kebede');
  });

  test("another profile's account keeps its number", () async {
    await freshPhone();
    final profiles = ProfileRepository();
    Future<int> newProfile(String name) => profiles.saveProfile(
          Profile(name: name, createdAt: DateTime(2026, 11)),
        );
    final own = await newProfile('Abebe');
    final other = await newProfile('Hana');
    await profiles.setActiveProfile(own);
    await addAccount(listedBankId, _shown);
    await AccountHistoryChoice.remember(
      bankId: listedBankId,
      accountNumber: _shown,
      wantsOldPayments: false,
    );
    await profiles.setActiveProfile(other);
    await addAccount(listedBankId, _whole, holder: 'Hana Girma');
    await profiles.setActiveProfile(own);

    expect(await _add(_whole), isNull);
    expect((await _accounts()).single.accountNumber, _shown);
    expect(
      await AccountHistoryChoice.startOf(
        bankId: listedBankId,
        accountNumber: _whole,
      ),
      isNull,
      reason: "what Abebe chose isn't Hana's choice",
    );
    await profiles.setActiveProfile(other);
    expect((await _accounts()).single.accountHolderName, 'Hana Girma');
  });

  test('a backup from before, or from after, is about the same account',
      () async {
    final type = [_debit(3), _debit(2), _debit(1)];
    final service = DataExportImportService();
    Future<String> backupOf(String number, List<InboxSms> messages) async {
      await freshPhone(messages);
      await _teach(messages);
      await _add(number);
      return service.exportAllData();
    }

    final before = await backupOf(_shown, type);
    await freshPhone();
    await addAccount(listedBankId, _whole);
    await service.importAllData(before);
    expect((await _accounts()).single.accountNumber, _whole);
    expect(await _onMoney(), {_whole: 3});

    final after = await backupOf(_whole, type);
    await freshPhone();
    await addAccount(listedBankId, _shown);
    await service.importAllData(after);
    expect((await _accounts()).single.accountNumber, _whole);
    expect(await _onMoney(), {_whole: 3});
  });

  test('typed while the old payments come in: none is lost, and there is one '
      'account', () async {
    final type = [for (var day = 9; day >= 1; day--) _debit(day)];
    final inbox = await freshPhone(type);
    await _teach(type);
    final open = Completer<void>();
    inbox.gate = open.future;
    final service = AccountRegistrationService();
    final done = Completer<void>();
    final account = await service.registerAccount(
      accountNumber: _shown,
      accountHolderName: 'Abebe',
      bankId: listedBankId,
      onSyncComplete: done.complete,
    );
    await _pause();

    final completed =
        await service.completeAccount(account!, wholeNumber: _whole);
    expect(completed?.accountNumber, _whole);
    // Also when the app is closed now and the import is done next time.
    expect(
      (await UnfinishedImports.left(bankId: listedBankId)).single.accountNumber,
      _whole,
    );
    open.complete();
    await done.future;
    await BankImportQueue.run(listedBankId, () async {});

    expect((await _accounts()).single.accountNumber, _whole);
    expect((await _accounts()).single.balance, closeTo(8910.15, 0.001));
    expect(await _onMoney(), {_whole: 9});
    expect(
      {for (final payment in await payments()) payment.ownerAccountNumber},
      {_whole},
    );
  });

  test('without its old payments it stays that way, until the form is asked '
      'to bring them in', () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await _teach(type);
    final account = await _add('5678', wantsOldPayments: false);
    // Typed to share it, not to get old payments.
    await AccountRegistrationService()
        .completeAccount(account!, wholeNumber: _whole);
    expect(await payments(), isEmpty);
    expect(
      await AccountHistoryChoice.startOf(
        bankId: listedBankId,
        accountNumber: _whole,
      ),
      isNotNull,
    );
    expect(
      await AccountHistoryChoice.startOf(
        bankId: listedBankId,
        accountNumber: '5678',
      ),
      isNull,
    );

    await freshPhone(type);
    await _teach(type);
    await _add('5678', wantsOldPayments: false);
    await _add(_whole);
    expect(await _onMoney(), {_whole: 5});
  });
}
