import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/account_transaction_reparse_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'made_up_inbox.dart';

const _number = '1000123455678';

DateTime _day(int day) => DateTime(2026, 11, day, 9);

/// To the phone, "Siinqee Bank" and "SiinqeeBank" are two senders.
InboxSms _debit(int day) => sms(
      day <= 4 ? 'Siinqee Bank' : 'SiinqeeBank',
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${100 + day}.50 on $day/11/2026. Balance: ETB ${9000 - day}.15. Ref: '
      'FT26${300 + day}X9',
      _day(day),
    );

/// Teaches the bank from its first spelling only, so that is the only one
/// saved with it.
Future<Bank> _teach(List<InboxSms> type) async {
  final service = CustomPatternService.instance;
  final siinqee = CustomPatternService.namedBank(
    'SIINQEE',
    await service.catalogBanks(),
  )!;
  final first = [
    for (final sms in type)
      if (sms.address == 'Siinqee Bank') sms,
  ];
  await teach(
    siinqee,
    first.first,
    {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '104.50',
      SmsTemplateField.balance: '8996.15',
      SmsTemplateField.reference: 'FT26304X9',
    },
    isCredit: false,
    type: first,
    source: sourceOf(first),
  );
  return siinqee;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_bank_spellings_test'));

  test('"Reparse accounts" finds the messages of both spellings', () async {
    final type = [for (var day = 6; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    final siinqee = await _teach(type);
    await addAccount(siinqee.id, _number);

    final service = AccountTransactionReparseService();
    Future<AccountTransactionReparseResult> reparse({DateTime? since}) =>
        service.reparseAccountTransactions(
          bankId: siinqee.id,
          accountNumber: _number,
          transactions: const [],
          startDate: since,
          applyAutoCategorization: false,
        );
    final recent = await reparse(since: _day(4));
    expect(recent.errorMessage, isNull);
    expect(recent.scannedMessages, 3);
    expect(recent.importedTransactions, 3);

    final all = await reparse();
    expect(all.scannedMessages, 6);
    expect(await payments(), hasLength(6));
  });

  test('a payment from either spelling gets its account', () async {
    final type = [for (var day = 6; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    final siinqee = await _teach(type);
    await addAccount(siinqee.id, _number);
    // From before it was known whose payment it is.
    await TransactionRepository().saveTransaction(
      Transaction(
        amount: 106.5,
        reference: 'FT26306X9',
        time: _day(6).toIso8601String(),
        bankId: siinqee.id,
        type: 'DEBIT',
        sourceType: 'sms',
        sourceMessageId: '${type.first.id}',
      ),
      skipAutoCategorization: true,
    );
    expect(type.first.address, 'SiinqeeBank');

    await AccountOwnershipService.instance.reconcile(bankId: siinqee.id);
    expect((await payments()).single.ownerAccountNumber, _number);
  });
}
