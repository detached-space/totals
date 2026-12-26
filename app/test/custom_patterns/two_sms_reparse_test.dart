import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/account.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_transaction_reparse_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';

import 'made_up_inbox.dart';
import 'paired_sms_samples.dart';

/// "Reparse accounts" on a bank that sends two SMS about one payment.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final noon = DateTime(2026, 8, 12, 12);
  DateTime at(int seconds) => noon.add(Duration(seconds: seconds));
  final savings = Account(
    accountNumber: '0070312370219911',
    bank: lakeside.id,
    balance: 0,
    accountHolderName: 'Abebe Kebede',
  );

  setUpAll(() => preparePhone('totals_two_sms_reparse_test'));

  setUp(() async {
    await freshPhone();
    final banks = BankConfigService();
    await banks.saveBanks([
      ...await banks.getBanks(allowRemoteFetch: false),
      lakeside,
    ]);
    for (final pattern in taughtLakesidePatterns()) {
      await CustomSmsPatternRepository().insertPattern(pattern);
    }
    SmsService.invalidateBankCache();
    await AccountRepository().saveAccount(lakesideAccount);
  });

  Future<void> arrive(InboxSms message) => SmsService.processMessage(
        message.body,
        message.address,
        messageDate: message.date,
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      );

  Future<int> reparse(List<InboxSms> inbox, [List<Account>? accounts]) async {
    SmsInbox.instance = MadeUpInbox(inbox);
    var imported = 0;
    for (final account in accounts ?? [lakesideAccount]) {
      final result =
          await AccountTransactionReparseService().reparseAccountTransactions(
        bankId: lakeside.id,
        accountNumber: account.accountNumber,
        transactions: await TransactionRepository().getTransactions(),
      );
      expect(result.errorMessage, isNull);
      imported += result.importedTransactions;
    }
    return imported;
  }

  Future<List<String>> shown() async => [
        for (final payment in await payments())
          '${payment.receiver} ${payment.currentBalance} '
              '${payment.ownerAccountNumber?.substring(12)}',
      ];

  InboxSms message(String body, int second) =>
      sms('LAKESIDE', body, at(second));

  test('equal payments get their own alert', () async {
    final notices = [
      message(noticeOut('5000', 'SARA ALI', 'EC1'), 0),
      message(noticeOut('5000', 'DAWIT ALEMU', 'EC2'), 100),
    ];
    final alerts = [
      message(alertOut('5000', '20000.00'), 10),
      message(alertOut('5000', '15000.00'), 110),
    ];
    // The alerts were missed: they couldn't be read back then.
    for (final notice in notices) {
      await arrive(notice);
    }
    const right = ['SARA ALI 20000.00 4201', 'DAWIT ALEMU 15000.00 4201'];
    expect(await reparse([...notices, ...alerts]), 0);
    expect(await shown(), right);
    expect(await reparse([...notices, ...alerts]), 0);
    expect(await shown(), right);
  });

  test('two accounts keep what is theirs', () async {
    await AccountRepository().saveAccount(savings);
    const other = '00703***70219911';
    final inbox = [
      message(plainNotice('5000', 'SARA ALI'), 0),
      message(alertOut('5000', '20000.00'), 10),
      message(plainNotice('5000', 'DAWIT ALEMU'), 100),
      message(alertOut('5000', '900.00', account: other), 110),
      message(alertOut('75', '825.00', account: other), 9000),
    ];
    for (final sms in inbox.take(4)) {
      await arrive(sms);
    }
    final right = [
      'SARA ALI 20000.00 4201',
      'DAWIT ALEMU 900.00 9911',
      'null 825.00 9911',
    ];
    final accounts = [lakesideAccount, savings];
    expect(await reparse(inbox, accounts), 1, reason: 'one was missed');
    expect(await shown(), right);
    expect(await reparse(inbox, accounts.reversed.toList()), 0);
    expect(await shown(), right);
    final balances = {
      for (final account in await AccountRepository().getAccounts())
        account.accountNumber: account.balance,
    };
    expect(balances[lakesideAccount.accountNumber], 20000);
    expect(balances[savings.accountNumber], 825);
  });

  test('the rent of every month stays, and a missed one comes in', () async {
    final rent = [
      for (var month = 8; month <= 11; month++)
        sms('LAKESIDE', plainNotice('4000', 'HANA GIRMA'),
            DateTime(2026, month, 1, 9)),
    ];
    for (final month in [0, 1, 3]) {
      await arrive(rent[month]);
    }
    expect(await payments(), hasLength(3));
    expect(await reparse(rent), 1);
    expect(
      [for (final payment in await payments()) payment.time!.substring(0, 7)],
      ['2026-08', '2026-09', '2026-10', '2026-11'],
    );
    expect(await reparse(rent), 0);
    expect(await payments(), hasLength(4));
  });
}
