import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/shared_expense_group.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';
import 'package:totals/utils/transaction_amounts.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

// Teaching a bank that was taught before, or whose payments came in some
// other way: what the rounds on Teach a bank do to each other.

const _sender = 'COOPayEBIRR';
const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _day(int day, [int hour = 9]) => DateTime(2026, 11, day, hour);

/// Money sent to somebody.
InboxSms _sent(
  int day, {
  String? amount,
  int hour = 9,
  String from = _sender,
  String account = '1000****5678',
}) =>
    sms(
      from,
      'Dear Customer, your account $account has been debited with ETB '
      '${amount ?? '${100 + day}.50'} to ${_names[day % 4]} on $day/11/2026. '
      'Balance: ETB ${9000 - day * 10}.15. Ref: FT26${300 + day}X$hour',
      _day(day, hour),
    );

/// Money taken at a branch: another type of message.
InboxSms _taken(int day, {String amount = '500.00', int hour = 15}) => sms(
      _sender,
      'You have withdrawn ETB $amount from Bole branch teller $day. Your new '
      'balance is ETB ${7000 - day * 10}.15. Receipt CW26${300 + day}Y$hour',
      _day(day, hour),
    );

/// The right answers about a [_sent] or a [_taken].
Map<SmsTemplateField, String> _right(InboxSms sms) {
  String? one(String regex) => RegExp(regex).firstMatch(sms.body)?.group(1);
  return {
    if (one(r'account (\S+) has') case final account?)
      SmsTemplateField.account: account,
    SmsTemplateField.amount: one(r'(?:with|withdrawn) ETB (\S+)')!,
    if (one(r' to (.+?) on ') case final name?)
      SmsTemplateField.counterparty: name,
    SmsTemplateField.balance: one(r'(?:Balance:|balance is) ETB ([\d.]*\d)')!,
    SmsTemplateField.reference: one(r'(?:Ref:|Receipt) (\w+)')!,
  };
}

/// The slip people make: the balance tapped as the amount. And only the first
/// word of the name.
Map<SmsTemplateField, String> _wrong(InboxSms sms) {
  final right = _right(sms);
  return {
    ...right,
    SmsTemplateField.amount: right[SmsTemplateField.balance]!,
    SmsTemplateField.balance: right[SmsTemplateField.amount]!,
    SmsTemplateField.counterparty:
        right[SmsTemplateField.counterparty]!.split(' ').first,
  };
}

Future<Bank> _bank(int id) async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == id);

/// A round up to Save.
Future<SavedPattern> _save(
  List<InboxSms> type,
  Map<SmsTemplateField, String> taps, {
  bool isCredit = false,
  int bankId = listedBankId,
  TeachSource? source,
}) async =>
    teach(
      await _bank(bankId),
      type.first,
      taps,
      isCredit: isCredit,
      type: type,
      source: source,
    );

/// [_save] with answers written out, for a type taps don't get across.
Future<SavedPattern> _saveRegex(
  List<InboxSms> type,
  String regex, {
  InboxSms? example,
  List<InboxSms>? all,
}) async {
  final bank = await _bank(listedBankId);
  return CustomPatternService.instance.savePattern(
    source: sourceOf(all ?? type, bank: bank),
    bank: bank,
    result:
        SmsTemplateBuildResult(regex: regex, skeleton: '', values: const {}),
    isCredit: false,
    exampleBody: (example ?? type.first).body,
    typeMessages: type,
  );
}

Future<PaymentsImportResult> _bringIn(SavedPattern saved) =>
    TaughtHistoryService.instance.bringIn(
      bankId: saved.pattern.bankId,
      saved: [saved.pattern],
      replaced: saved.replaced,
    );

/// A whole round, with the right answers unless others are given.
Future<PaymentsImportResult> _teach(
  List<InboxSms> type, {
  Map<SmsTemplateField, String>? taps,
  bool isCredit = false,
  TeachSource? source,
}) async =>
    _bringIn(
      await _save(
        type,
        taps ?? _right(type.first),
        isCredit: isCredit,
        source: source,
      ),
    );

/// The sender's row on Teach a bank.
Future<TeachSource> _sourceFrom(String address) async =>
    (await CustomPatternService.instance.loadSources(force: true))
        .singleWhere((source) => source.address == address);

/// A new SMS, as it comes in. Its text can lose a space on the way.
Future<void> _arrives(InboxSms sms, {String? body}) =>
    SmsService.processMessage(
      body ?? sms.body,
      sms.address,
      messageDate: sms.date!.subtract(const Duration(seconds: 3)),
      allowRemoteBankFetch: false,
      skipAutoCategorization: true,
    );

/// Typed in by hand, the way the app saves it when [account] is chosen.
Future<void> _typeIn(double amount, DateTime at, {String? account}) =>
    TransactionRepository().saveTransaction(
      Transaction(
        amount: amount,
        reference: buildManualTransactionReference(listedBankId, 77),
        receiver: 'Typed in',
        time: at.toIso8601String(),
        bankId: listedBankId,
        type: 'DEBIT',
        accountNumber: account,
        ownerAccountNumber: account,
        ownerAssignmentSource:
            account == null ? null : Transaction.manualOwnerAssignment,
      ),
      skipAutoCategorization: true,
    );

/// Adds the account and waits for its first import.
Future<void> _register(String number) async {
  final done = Completer<void>();
  await AccountRegistrationService().registerAccount(
    accountNumber: number,
    accountHolderName: 'Abebe Kebede',
    bankId: listedBankId,
    onSyncComplete: done.complete,
  );
  await done.future;
}

/// Does [work] while the phone gives no SMS: stands for a closed app.
Future<T> _whileClosed<T>(Future<T> Function() work) async {
  final open = SmsInbox.instance;
  SmsInbox.instance = _ClosedInbox();
  try {
    return await work();
  } finally {
    SmsInbox.instance = open;
  }
}

Future<List<double>> _amounts() async =>
    [for (final payment in await payments()) payment.amount];

Future<List<String?>> _receivers() async =>
    [for (final payment in await payments()) payment.receiver];

/// What's stored as the balance of each of the bank's accounts.
Future<Map<String, double>> _balances() async => {
      for (final account in await AccountRepository().getAccounts())
        if (account.bank == listedBankId)
          account.accountNumber: account.balance,
    };

const _first = '1000123455678';
const _second = '1000777779911';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_taught_rounds_test'));

  group('a sender that is new to a bank with an account', () {
    test('writes the same words: all its old payments come in', () async {
      final old = [for (var day = 6; day >= 1; day--) _sent(day)];
      final fresh = [
        for (var day = 15; day >= 10; day--) _sent(day, from: '8080'),
      ];
      await freshPhone([...fresh, ...old]);
      await addAccount(listedBankId, _first);
      expect((await _teach(old)).added, 6);
      // Totals doesn't know 8080, so nothing of it was read.
      for (final sms in fresh.reversed) {
        await _arrives(sms);
      }
      expect(await payments(), hasLength(6));

      final result = await _teach(fresh, source: await _sourceFrom('8080'));
      expect(result.added, 6);
      expect(await _amounts(), [
        for (var day = 1; day <= 6; day++) 100.5 + day,
        for (var day = 10; day <= 15; day++) 100.5 + day,
      ]);
    });

    test('and answers with more in them put the others right as well',
        () async {
      final old = [for (var day = 6; day >= 1; day--) _sent(day)];
      final fresh = [
        for (var day = 15; day >= 10; day--) _sent(day, from: '8080'),
      ];
      await freshPhone([...fresh, ...old]);
      await addAccount(listedBankId, _first);
      await _teach(
        old,
        taps: _right(old.first)..remove(SmsTemplateField.counterparty),
      );
      final result = await _teach(fresh, source: await _sourceFrom('8080'));
      expect(result.added, 6);
      expect(result.fixed, 6);
      expect(await _receivers(), isNot(contains(null)));
    });

    test("what Totals' own patterns read of it comes in too", () async {
      // Totals knows this bank as "Awash Bank".
      InboxSms known(int day) => sms(
            'Awash',
            'Dear Customer, your account 0132********500 has been debited '
                'with ETB-${100 + day}.50 applied on $day-11-2026 10:00:00. '
                'Current balance: ETB${9000 - day}.15',
            _day(day),
          );
      InboxSms other(int day) => sms(
            'Awash',
            'ETB ${200 + day}.00 went out of 0132********500 for your card. '
                'You have ETB ${8000 - day}.15 left.',
            _day(day),
          );
      final cards = [for (var day = 3; day >= 1; day--) other(day)];
      await freshPhone(
          [for (var day = 9; day >= 4; day--) known(day), ...cards]);
      await addAccount(2, '0132012345500');
      final saved = await _save(
        cards,
        const {
          SmsTemplateField.amount: '203.00',
          SmsTemplateField.account: '0132********500',
          SmsTemplateField.balance: '7997.15',
        },
        bankId: 2,
        source: await _sourceFrom('Awash'),
      );
      expect((await _bringIn(saved)).added, 9);
    });
  });

  group('payments that are not in Totals', () {
    test('come in with the next round when Totals never had them', () async {
      final type = [for (var day = 6; day >= 1; day--) _sent(day)];
      final inbox = await freshPhone(type.sublist(4));
      await addAccount(listedBankId, _first);
      final nameless = _right(type[4])..remove(SmsTemplateField.counterparty);
      expect((await _teach(type.sublist(4), taps: nameless)).added, 2);

      // The phone didn't let Totals run for four days.
      inbox.messages = type;
      final result = await _teach(type);
      expect(result.added, 4);
      expect(result.fixed, 2);
      expect(await _amounts(), [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
    });

    test('stay away when the user deleted them, however they came in',
        () async {
      InboxSms thanks(int day) => sms(
            _sender,
            'ETB ${100 + day}.50 debited from 1000****5678. Left ETB '
            '${900 - day}.15. Thank you for banking with us.',
            _day(day),
          );
      const regex = r'ETB (?<amount>[\d.]+) debited from (?<account>[\d*]+)\. '
          r'Left ETB (?<balance>[\d.]*\d)\. Thank';
      final type = [for (var day = 5; day >= 1; day--) thanks(day)];
      final inbox = await freshPhone(type.sublist(2));
      await addAccount(listedBankId, _first);
      expect((await _bringIn(await _saveRegex(type, regex))).added, 3);
      // Two more arrive, one without a space it has in the inbox.
      inbox.messages = type;
      await _arrives(
        type[1],
        body: type[1].body.replaceFirst('Thank you', 'Thankyou'),
      );
      await _arrives(type[0]);
      final all = await payments();
      expect(all, hasLength(5));
      await deleteLikeTheUser([all[1], all[3], all[4]]);

      final again = await _bringIn(await _saveRegex(type, '$regex you'));
      expect(again.added, 0);
      expect(await _amounts(), [101.5, 103.5]);
      // Another account at the bank doesn't bring them back either.
      await _register(_second);
      expect(await _amounts(), [101.5, 103.5]);

      // Without its account, the bank starts over.
      for (final number in [_first, _second]) {
        await AccountRepository().deleteAccount(number, listedBankId);
      }
      await _register(_first);
      expect(await payments(), hasLength(5));
    });

    test('come in with the first import of the account they are about',
        () async {
      final type = [
        for (var day = 4; day >= 1; day--)
          _sent(day, account: day.isEven ? '1000****9911' : '1000****5678'),
      ];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      expect((await _teach(type)).added, 4);
      // Two of them were on no account, and the user cleaned that up.
      final others = [
        for (final payment in await payments())
          if (payment.ownerAccountNumber == null) payment,
      ];
      expect(others, hasLength(2));
      await deleteLikeTheUser(others);
      expect((await _teach(type)).added, 0);

      await _register(_second);
      expect(await payments(), hasLength(4));
      expect(notifications.last, 'CBO: 2 payments added.');
    });

    test('and the same words weeks later are not the deleted one', () async {
      InboxSms fee(DateTime at) => sms(
            _sender,
            'Dear Customer, ETB 30.00 was taken for this month.',
            at,
          );
      const regex = r'ETB (?<amount>[\d.]+) was taken';
      final october = fee(DateTime(2026, 10, 3, 9));
      final inbox = await freshPhone([october]);
      await addAccount(listedBankId, _first);
      await _bringIn(await _saveRegex([october], regex));
      await deleteLikeTheUser(await payments());
      final november = fee(DateTime(2026, 11, 3, 9));
      inbox.messages = [november, october];
      final again =
          await _bringIn(await _saveRegex([november], '$regex for this'));
      expect(again.added, 1);
      expect((await payments()).single.time, startsWith('2026-11-03'));
    });

    test('come in when a word that repeats was taken for the number', () async {
      InboxSms branch(int day) => sms(
            _sender,
            'Branch TT2026: ETB ${100 + day}.50 debited from your account '
            '1000****5678. Balance ETB ${9000 - day}.15.',
            _day(day),
          );
      final type = [for (var day = 6; day >= 1; day--) branch(day)];
      // There is one when it's taught, so nothing shows that it repeats.
      final inbox = await freshPhone([type.last]);
      await addAccount(listedBankId, _first);
      const right = {
        SmsTemplateField.amount: '101.50',
        SmsTemplateField.account: '1000****5678',
        SmsTemplateField.balance: '8999.15',
      };
      await _teach(
        [type.last],
        taps: {...right, SmsTemplateField.reference: 'TT2026'},
      );
      for (final sms in type.reversed.skip(1)) {
        await _arrives(sms);
      }
      expect(await payments(), hasLength(1), reason: 'all have one number');

      inbox.messages = type;
      final saved = await teach(
        await _bank(listedBankId),
        type.last,
        right,
        isCredit: false,
        type: type,
      );
      expect((await _bringIn(saved)).added, 5);
    });
  });

  group('a payment typed in by hand', () {
    test('stands for one SMS, not for one more with every round', () async {
      // Two of 500 on 3 November, in two types of message.
      final sent = [_sent(3, amount: '500.00', hour: 11), _sent(2)];
      final taken = [_taken(3, hour: 18), _taken(1, amount: '60.00')];
      await freshPhone([...sent, ...taken]);
      await addAccount(listedBankId, _first);
      await _typeIn(500, _day(3, 12));

      expect((await _teach(sent)).added, 1);
      expect((await _teach(taken)).added, 2);
      expect(await _amounts(), [60, 102.5, 500, 500]);
      // The one it stood for doesn't come in later on either.
      expect((await _teach(sent)).added, 0);
      expect((await _teach(taken)).added, 0);
    });

    test('never stands for one of another account', () async {
      final type = [
        _sent(3, amount: '500.00', hour: 11, account: '1000****9911'),
        _sent(2),
      ];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      await addAccount(listedBankId, _second);
      await _typeIn(500, _day(3, 12), account: _first);
      expect((await _teach(type)).added, 2);
    });

    test("unless the SMS doesn't say which account it is about", () async {
      final type = [_taken(3, hour: 11), _taken(2, amount: '60.00')];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      await addAccount(listedBankId, _second);
      await _typeIn(500, _day(3, 12), account: _second);
      expect((await _teach(type)).added, 1);
      expect(await _amounts(), [60, 500]);
    });

    test("doesn't stand for one that turns out to be another payment",
        () async {
      // 500 came in and went out again the same day. The one that came in was
      // taught as money out first.
      final into = [_taken(3, hour: 11), _taken(2, amount: '60.00')];
      final sent = [_sent(3, amount: '500.00', hour: 18)];
      await freshPhone([...sent, ...into]);
      await addAccount(listedBankId, _first);
      await _typeIn(500, _day(3, 12));
      expect((await _teach(into)).added, 1);
      expect((await _teach(into, isCredit: true)).added, 1);
      expect([for (final p in await payments()) '${p.type} ${p.amount}'],
          ['CREDIT 60.0', 'CREDIT 500.0', 'DEBIT 500.0']);
      // And it is free for the one it was typed in for.
      expect((await _teach(sent)).added, 0);
    });

    test('stands for nothing any more once it is deleted', () async {
      final type = [_sent(3, amount: '500.00', hour: 11), _sent(2)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      await _typeIn(500, _day(3, 12));
      expect((await _teach(type)).added, 1);
      await deleteLikeTheUser([
        for (final payment in await payments())
          if (payment.receiver == 'Typed in') payment,
      ]);
      expect((await _teach(type)).added, 1);
      expect(await _receivers(), ['HANA GIRMA', 'DAWIT ALEMU']);
    });
  });

  group('what older answers read wrong', () {
    /// Nine of one type, three of them worded differently. Points, no fees.
    InboxSms points(int day) => sms(
          _sender,
          'Dear Customer, ETB ${100 + day}.50 debited from 1000****5678 to '
          '${_names[day % 4]}${day > 3 ? ' on $day/11/2026' : ' at Bole branch'}'
          '. Points: ${500 + day}.25.',
          _day(day),
        );
    const start = r'ETB (?<amount>[\d.]+) debited from (?<account>[\d*]+) to ';
    const wrong =
        '$start(?<receiver>\\w+) .*?Points: (?<serviceCharge>[\\d.]*\\d)';
    const right = '$start(?<receiver>.+?) on ';
    const rightForTheRest = '$start(?<receiver>.+?) at Bole branch';

    Future<double> spent() async => (await payments()).fold<double>(
          0,
          (sum, payment) =>
              sum + payment.amount + transactionFeeAmount(payment),
        );

    test('is put right in rounds, also what only they could read', () async {
      final type = [for (var day = 9; day >= 1; day--) points(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      expect((await _bringIn(await _saveRegex(type, wrong))).added, 9);
      expect((await _bringIn(await _saveRegex(type, right))).fixed, 6);
      // The three that are left get a round of their own, much later.
      final rest = await _saveRegex(type, rightForTheRest, example: type[6]);
      expect(rest.replaced, isEmpty);
      expect((await _bringIn(rest)).fixed, 3);
      expect(await _receivers(), [
        for (var day = 1; day <= 9; day++) _names[day % 4],
      ]);
      expect(await spent(), 949.5);
    });

    test('is put right when they were deleted first', () async {
      final type = [for (var day = 9; day >= 4; day--) points(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      final saved = await _saveRegex(type, wrong);
      await _bringIn(saved);
      await CustomPatternService.instance.deletePattern(saved.pattern);
      expect((await _bringIn(await _saveRegex(type, right))).fixed, 6);
      expect(await _receivers(), [
        for (var day = 4; day <= 9; day++) _names[day % 4],
      ]);
      expect(await spent(), 642);
    });

    test('is put right when the SMS is gone from the phone', () async {
      final type = [for (var day = 4; day >= 1; day--) _sent(day)];
      final inbox = await freshPhone(type);
      await addAccount(listedBankId, _first);
      await _teach(type, taps: _wrong(type.first));
      await deleteLikeTheUser([(await payments()).first]);

      // A new phone with a backup, or old messages were cleaned up.
      inbox.messages = [type.first];
      final result = await _teach([type.first]);
      expect(result.fixed, 3);
      expect(result.added, 0);
      expect(await _amounts(), [102.5, 103.5, 104.5]);
      expect(await _receivers(), [_names[2], _names[3], _names[0]]);
      // Nothing left to do, and nothing to do over and over.
      expect((await _teach([type.first])).isEmpty, isTrue);
    });

    test('leaves the card with the balance when that was none', () async {
      InboxSms limit(int day) => sms(
            _sender,
            'You sent ETB ${100 + day}.50 to ${_names[day % 4]} on '
            '$day/11/2026. Limit left today: ${50000 + day}.25.',
            _day(day),
          );
      final type = [for (var day = 4; day >= 1; day--) limit(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      final right = {
        SmsTemplateField.amount: '104.50',
        SmsTemplateField.counterparty: _names[0],
      };
      await _teach(
        type,
        taps: {...right, SmsTemplateField.balance: '50004.25'},
      );
      expect(await _balances(), {_first: 50004.25});
      expect((await _teach(type, taps: right)).fixed, 4);
      expect(await _balances(), {_first: 0});
    });
  });

  group('two accounts at the bank', () {
    InboxSms second(int day) => sms(
          _sender,
          'Dear Customer, A/C 1000****9911 debited with ETB ${100 + day}.50 to '
          '${_names[day % 4]} on $day/11/2026. Balance: ETB '
          '${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
          _day(day),
        );
    final right = {
      SmsTemplateField.account: '1000****9911',
      SmsTemplateField.amount: '104.50',
      SmsTemplateField.counterparty: _names[0],
      SmsTemplateField.balance: '8960.15',
      SmsTemplateField.reference: 'FT26304X9',
    };

    /// The account question skipped: all goes to the first account.
    Future<List<InboxSms>> begin() async {
      final type = [for (var day = 4; day >= 1; day--) second(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      await addAccount(listedBankId, _second);
      await _teach(type, taps: {...right}..remove(SmsTemplateField.account));
      expect(await _balances(), {_first: 8960.15, _second: 0});
      return type;
    }

    test('payments that move take the balance along', () async {
      final type = await begin();
      expect((await _teach(type, taps: right)).fixed, 4);
      expect(
          {for (final p in await payments()) p.ownerAccountNumber}, {_second});
      expect(await _balances(), {_first: 0, _second: 8960.15});
    });

    test('also when the app is closed before the balances are stored',
        () async {
      final type = await begin();
      final saved = await _save(type, right);
      final db = await DatabaseHelper.instance.database;
      await db.execute('''
        CREATE TRIGGER closed BEFORE UPDATE ON accounts
        BEGIN SELECT RAISE(ABORT, 'closed'); END
      ''');
      await _bringIn(saved);
      expect(
          {for (final p in await payments()) p.ownerAccountNumber}, {_second});
      await db.execute('DROP TRIGGER closed');
      await TaughtHistoryService.instance.finishUnfinished();
      expect(await _balances(), {_first: 0, _second: 8960.15});
      expect(await UnfinishedImports.left(), isEmpty);
    });

    test('the balance stays when its payments were deleted', () async {
      final type = await begin();
      await _teach(type, taps: right);
      await deleteLikeTheUser(await payments());
      // As the last message left it, though no payment shows it any more.
      await _teach(type, taps: right);
      expect(await _balances(), {_first: 0, _second: 8960.15});
    });

    test('one that was deleted from the wrong account stays away', () async {
      final type = await begin();
      await deleteLikeTheUser([(await payments()).first]);
      final result = await _teach(type, taps: right);
      expect(result.fixed, 3);
      expect(result.added, 0);
    });

    test("answers that don't tell the account move nothing", () async {
      final type = await begin();
      await _teach(type, taps: right);
      await _teach(type, taps: {...right}..remove(SmsTemplateField.account));
      expect(
          {for (final p in await payments()) p.ownerAccountNumber}, {_second});
      expect(await _balances(), {_first: 0, _second: 8960.15});
    });
  });

  group('work that was cut short and is finished weeks later', () {
    test("a first import doesn't bring back what was deleted since", () async {
      final sent = [for (var day = 5; day >= 1; day--) _sent(day)];
      final taken = [
        _taken(9, amount: '60.00'),
        _taken(8, amount: '61.00'),
      ];
      await freshPhone([...taken, ...sent]);
      await _save(sent, _right(sent.first));
      await _whileClosed(() => _register(_first));
      expect(await UnfinishedImports.left(), hasLength(1));
      for (final sms in sent.reversed) {
        await _arrives(sms);
      }
      await deleteLikeTheUser((await payments()).take(2));

      expect((await _teach(taken)).added, 2);
      expect(await _amounts(), [103.5, 104.5, 105.5, 61, 60]);
    });

    test('what the saved answers read in the meantime is put right', () async {
      final type = [for (var day = 6; day >= 1; day--) _sent(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      // Closed right after Save, and never opened while these arrive.
      await _save(type, _wrong(type.first));
      for (final sms in type.reversed) {
        await _arrives(sms);
      }
      final arrived = await payments();
      expect(arrived, hasLength(6));
      expect(await _receivers(), isNot(contains(_names[1])));
      await deleteLikeTheUser([arrived.first]);

      final result = await _teach(type);
      // The deleted one was about another amount: what it is really about was
      // never there.
      expect((result.added, result.fixed), (1, 5));
      expect(await _amounts(), [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
      expect(await _receivers(), [
        for (var day = 1; day <= 6; day++) _names[day % 4],
      ]);

      // Deleted now, it is that payment, and it stays away.
      await deleteLikeTheUser([(await payments()).first]);
      final again = await _teach(type);
      expect((again.added, again.fixed), (0, 0));
      expect(await _amounts(), [102.5, 103.5, 104.5, 105.5, 106.5]);
    });
  });

  test('two saves at the same moment: the later answers win, all comes in',
      () async {
    final type = [for (var day = 6; day >= 1; day--) _sent(day)];
    await freshPhone(type);
    await addAccount(listedBankId, _first);
    final results = await Future.wait([
      _save(type, _wrong(type.first)).then(_bringIn),
      _save(type, _right(type.first)).then(_bringIn),
    ]);
    expect(results.fold<int>(0, (sum, result) => sum + result.added), 6);
    expect(await _amounts(), [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
    expect(await CustomPatternService.instance.customPatterns(), hasLength(1));
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test("messages put away as 'not a payment' don't come in", () async {
    InboxSms at(int day) => sms(
          _sender,
          'Dear Customer, ETB ${100 + day}.50 debited from 1000****5678 to '
          '${_names[day % 4]} at branch. Balance: ETB ${9000 - day}.15.',
          _day(day),
        );
    InboxSms reminder(int day) => sms(
          _sender,
          'Reminder: ETB ${700 + day}.00 debited from 1000****5678 to LOAN '
          'will be due soon at branch. Balance: ETB 9.15.',
          _day(day),
        );
    final type = [for (var day = 20; day >= 17; day--) at(day)];
    final reminders = [for (var day = 10; day >= 8; day--) reminder(day)];
    final all = [...type, ...reminders];
    await freshPhone(all);
    await addAccount(listedBankId, _first);
    await CustomPatternService.instance.ignoreKind(
      source: sourceOf(all, bank: await _bank(listedBankId)),
      example: reminders.first,
    );
    // Loosely worded: it reads the reminders as well.
    const regex = r'ETB (?<amount>[\d.]+) debited from (?<account>[\d*]+) to '
        r'(?<receiver>.+?) at branch\. Balance: ETB (?<balance>[\d.]*\d)';
    expect((await _bringIn(await _saveRegex(type, regex, all: all))).added, 4);
    // Nor with the first import of an account.
    await AccountRepository().deleteAccount(_first, listedBankId);
    await _register(_first);
    expect(await payments(), hasLength(4));

    // Until the user teaches that very type: then it is a payment after all.
    final taught = await _saveRegex(
      reminders,
      '$regex\\.',
      all: all,
    );
    expect((await _bringIn(taught)).added, 3);
  });

  test('the profile is switched while the payments come in: they still do',
      () async {
    final type = [for (var day = 5; day >= 1; day--) _sent(day)];
    final inbox = await freshPhone(type);
    final profiles = ProfileRepository();
    Future<int> profile(String name) => profiles
        .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
    final home = await profile('Home');
    final shop = await profile('Shop');
    await profiles.setActiveProfile(home);
    await addAccount(listedBankId, _first);
    await _typeIn(103.5, _day(3, 12));
    final gate = Completer<void>();
    inbox.gate = gate.future;
    final coming = _teach(type);
    while (inbox.reads == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await profiles.setActiveProfile(shop);
    gate.complete();

    expect((await coming).added, 4);
    expect(await payments(), isEmpty, reason: 'nothing for this one');
    await profiles.setActiveProfile(home);
    expect(await _amounts(), [101.5, 102.5, 103.5, 104.5, 105.5]);
    expect(await _balances(), {_first: 8950.15});
    expect(
      await TransactionSourceSmsRepository().getForTransaction('FT26305X9'),
      isNotNull,
    );
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('a new SMS that arrives while old payments come in is saved once',
      () async {
    // Without a transaction number, so only the SMS tells it is the same.
    InboxSms at(int day) => sms(
          _sender,
          'Dear Customer, ETB ${100 + day}.50 debited from 1000****5678 to '
          '${_names[day % 4]} at branch. Balance: ETB ${9000 - day}.15.',
          DateTime(2026, 11, 1, 9).add(Duration(hours: 7 * day)),
        );
    const regex = r'ETB (?<amount>[\d.]+) debited from (?<account>[\d*]+) to '
        r'(?<receiver>.+?) at branch\. Balance: ETB (?<balance>[\d.]*\d)';
    for (final wait in [0, 10, 25, 50, 90, 150, 300]) {
      final type = [for (var day = 60; day >= 1; day--) at(day)];
      await freshPhone(type);
      await addAccount(listedBankId, _first);
      final coming = _bringIn(await _saveRegex(type, regex));
      await Future<void>.delayed(Duration(milliseconds: wait));
      await _arrives(type.first);
      await coming;
      expect(await payments(), hasLength(60), reason: 'after $wait ms');
    }
  });

  test('a payment in a shared expense is left alone, and counted', () async {
    final type = [for (var day = 3; day >= 1; day--) _sent(day)];
    await freshPhone(type);
    await addAccount(listedBankId, _first);
    await _teach(type, taps: _wrong(type.first));
    final before = (await payments()).first;
    final group = SharedExpenseGroup(
      id: 'group',
      name: 'Trip',
      myDisplayName: 'Abebe',
      createdAt: _day(4),
      status: SharedExpenseGroupStatus.ready,
      members: const [],
      approvedMemberKeys: const {},
      expenses: [
        SharedExpense(
          id: 'expense',
          amount: before.amount,
          currency: 'ETB',
          reason: 'Dinner',
          paidBy: 'me',
          splitAmong: const ['me', 'friend'],
          timestamp: _day(4).millisecondsSinceEpoch,
          linkedTxRef: before.reference,
        ),
      ],
    );
    final db = await DatabaseHelper.instance.database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS shared_expense_groups (
        id TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL
      )
    ''');
    await db.insert('shared_expense_groups', {
      'id': group.id,
      'payload': jsonEncode(group.toJson()),
      'createdAt': _day(4).toIso8601String(),
      'updatedAt': _day(4).toIso8601String(),
    });

    final result = await _teach(type);
    expect(result.fixed, 2);
    expect(result.leftAlone, 1);
    expect((await payments()).first.amount, before.amount);
  });
}

class _ClosedInbox extends SmsInbox {
  @override
  Future<Set<String>> senders() async => throw StateError('closed');
}
