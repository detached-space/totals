import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';

InboxSms _debit(
  int day, {
  required String account,
  String greets = 'Customer',
}) =>
    sms(
      'LAKEPAY',
      'Dear $greets, your account $account has been debited with ETB '
      '${300 + day}.00 on $day/11/2026. Balance: ETB ${5000 - day}.00. '
      'Ref: LP26${300 + day}X9',
      DateTime(2026, 11, day, 9),
    );

/// Teaches a bank that the user named, from messages about [account].
Future<Bank> _teachWallet(String account, {String greets = 'Customer'}) async {
  final type = [
    for (var day = 4; day >= 1; day--)
      _debit(day, account: account, greets: greets),
  ];
  await freshPhone(type);
  final bank = await CustomPatternService.instance
      .newCustomBank(name: 'Lake Pay', address: 'LAKEPAY');
  await teach(
    bank,
    type.first,
    {
      SmsTemplateField.account: account,
      SmsTemplateField.amount: '304.00',
      SmsTemplateField.balance: '4996.00',
      SmsTemplateField.reference: 'LP26304X9',
    },
    isCredit: false,
    type: type,
    source: sourceOf(type),
  );
  return bank;
}

/// Add Account with [number], then one more SMS. What Money shows on it.
Future<(int, double)> _onAccount(Bank bank, String number, InboxSms next) async {
  final done = Completer<void>();
  await AccountRegistrationService().registerAccount(
    accountNumber: number,
    accountHolderName: 'Abebe Kebede',
    bankId: bank.id,
    onSyncComplete: done.complete,
  );
  await done.future;
  final result = await SmsService.processMessage(
    next.body,
    next.address,
    messageDate: next.date,
  );
  expect(result, isNotNull);
  final provider = TransactionProvider();
  addTearDown(provider.dispose);
  await provider.loadData();
  expect(provider.unmatchedTransactionsForBank(bank.id), isEmpty);
  final account = provider.accountSummaries
      .singleWhere((account) => account.bankId == bank.id);
  return (
    provider.transactionsForAccount(bank.id, account.accountNumber).length,
    account.balance,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_account_number_live_test'));

  test('a wallet that writes 2519… and a user who types 09…', () async {
    for (final typed in ['0911223344', '911223344', '+251911223344']) {
      final bank = await _teachWallet('251911223344');
      expect(
        await _onAccount(bank, typed, _debit(9, account: '251911223344')),
        (5, 4991),
        reason: typed,
      );
    }
  });

  test('a bank that writes only the last digits, and a user who types them all',
      () async {
    final bank = await _teachWallet('5678');
    expect(
      await _onAccount(bank, '1000123455678', _debit(9, account: '5678')),
      (5, 4991),
    );
  });

  test('a user who gives the account a name the bank does not use', () async {
    final bank = await _teachWallet('1000****5678', greets: 'HANA GIRMA');
    expect(
      await _onAccount(
        bank,
        '1000123455678',
        _debit(9, account: '1000****5678', greets: 'HANA GIRMA'),
      ),
      (5, 4991),
    );
    // The dashboard and the other phones get the one kept with the account.
    final account = (await AccountRepository().getAccounts())
        .singleWhere((account) => account.bank == bank.id);
    expect(account.accountHolderName, 'Abebe Kebede');
    expect(account.balance, 4991);
  });

  test('a user who types only the last digits', () async {
    final bank = await _teachWallet('1000****5678');
    expect(
      await _onAccount(bank, '5678', _debit(9, account: '1000****5678')),
      (5, 4991),
    );
  });
}
