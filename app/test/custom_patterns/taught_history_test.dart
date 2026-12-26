import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _sender = 'COOPayEBIRR';
const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA', 'DAWIT ALEMU'];

DateTime _day(int day, [int hour = 9]) => DateTime(2026, 11, day, hour);

InboxSms _debit(
  int day, {
  String? amount,
  String? name,
  int hour = 9,
  DateTime? at,
}) =>
    sms(
      _sender,
      'Dear Customer, your account 1000****5678 has been debited with ETB '
      '${amount ?? '${100 + day}.50'} to ${name ?? _names[day % 4]} on '
      '$day/11/2026. Balance: ETB ${9000 - day * 10}.15. '
      'Ref: FT26${300 + day}X$hour',
      at ?? _day(day, hour),
    );

InboxSms _credit(int day) => sms(
      _sender,
      'Dear Customer, your account 1000****5678 has been credited with ETB '
      '${200 + day}.75 by ${_names[day % 4]} on $day/11/2026. Balance: ETB '
      '${9000 - day * 10}.15. Ref: FT26${300 + day}C9',
      _day(day),
    );

/// The right answers about a [_debit] or [_credit].
Map<SmsTemplateField, String> _right(InboxSms sms) {
  final words = sms.body.split(RegExp(r'\s+'));
  String after(String word, [int from = 0]) =>
      words[words.indexOf(word, from) + 1].replaceFirst(RegExp(r'\.$'), '');
  final name = RegExp(r' (?:to|by) (.+?) on ').firstMatch(sms.body)!.group(1)!;
  return {
    SmsTemplateField.account: '1000****5678',
    SmsTemplateField.amount: after('ETB'),
    SmsTemplateField.counterparty: name,
    SmsTemplateField.balance: after('ETB', words.indexOf('Balance:')),
    SmsTemplateField.reference: after('Ref:'),
  };
}

Future<Bank> _coop() async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);

Future<PaymentsImportResult> _bringIn(SavedPattern saved) =>
    TaughtHistoryService.instance.bringIn(
      bankId: saved.pattern.bankId,
      saved: [saved.pattern],
      replaced: saved.replaced,
    );

Future<SavedPattern> _teachRight(
  List<InboxSms> type, {
  bool isCredit = false,
}) async =>
    teach(
      await _coop(),
      type.first,
      _right(type.first),
      isCredit: isCredit,
      type: type,
    );

/// The first import of a new account, until it's done.
Future<void> _register({bool wantsOldPayments = true}) async {
  final done = Completer<void>();
  final account = await AccountRegistrationService().registerAccount(
    accountNumber: '1000123455678',
    accountHolderName: 'Abebe Kebede',
    bankId: listedBankId,
    syncPreviousSms: wantsOldPayments,
    onSyncComplete: done.complete,
  );
  expect(account, isNotNull);
  if (wantsOldPayments) await done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_taught_history_test'));

  test(
      'teaching a type on a bank that has an account brings its old payments '
      'in, and tells the app', () async {
    final type = [for (var day = 6; day >= 1; day--) _debit(day)];
    await freshPhone([
      ...type,
      sms(_sender, 'Your verification code is 482913.', _day(7)),
    ]);
    await addAccount(listedBankId, '1000123455678');
    BackgroundRefreshSignalService.instance.ensureListening();
    var reloads = 0;
    final listening =
        BackgroundRefreshSignalService.instance.stream.listen((_) => reloads++);
    addTearDown(listening.cancel);

    final saved = await _teachRight(type);
    final coming = _bringIn(saved);
    final tracker = PaymentsImportTracker.instance;
    expect(tracker.isRunning(listedBankId), isTrue, reason: 'at once');
    expect(tracker.takeResult(listedBankId), isNull);
    final result = await coming;

    expect(result.added, 6);
    expect(result.fixed, 0);
    expect(tracker.isRunning(listedBankId), isFalse);
    expect(tracker.takeResult(listedBankId)?.added, 6);
    expect(AccountSyncStatusService.instance.hasAnyAccountSyncing(14), isFalse);
    final all = await payments();
    expect([for (final p in all) p.amount],
        [101.5, 102.5, 103.5, 104.5, 105.5, 106.5]);
    expect(all.last.type, 'DEBIT');
    expect(all.last.receiver, 'HANA GIRMA');
    expect(all.last.currentBalance, '8940.15');
    expect(all.last.reference, 'FT26306X9');
    expect(all.last.time, _day(6).toIso8601String());
    expect(all.last.ownerAccountNumber, '1000123455678');
    // The message stays with its payment, for "Source SMS".
    final source = await TransactionSourceSmsRepository()
        .getForTransaction(all.last.reference);
    expect(source?.body, type.first.body);
    expect(source?.messageId, '${type.first.id}');
    // The card shows the balance of the newest payment.
    final account = (await AccountRepository().getAccounts())
        .singleWhere((account) => account.bank == listedBankId);
    expect(account.balance, 8940.15);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(reloads, greaterThan(0), reason: 'the app loads its payments');
    expect(notifications, isEmpty, reason: 'only for a new account');
  });

  test('a bank that writes its name in two ways: every payment comes in',
      () async {
    // To the phone these are two senders.
    final type = [
      for (var day = 19; day >= 1; day--)
        InboxSms(
          address: day <= 12 ? 'Siinqee Bank' : 'SiinqeeBank',
          body: _debit(day).body,
          date: _day(day),
          id: 5000 + day,
        ),
    ];
    await freshPhone(type);
    final service = CustomPatternService.instance;
    final source = (await service.loadSources()).single;
    expect(source.messages, hasLength(19));
    final siinqee = CustomPatternService.namedBank(
      source.address,
      await service.catalogBanks(),
    )!;
    await addAccount(siinqee.id, '1000123455678');

    final saved = await teach(
      siinqee,
      type.first,
      _right(type.first),
      isCredit: false,
      type: type,
      source: source,
    );
    expect((await _bringIn(saved)).added, 19);
    expect(await payments(), hasLength(19));
  });

  test('a payment typed in by hand holds back one of two equal SMS', () async {
    final type = [
      _debit(3, amount: '500.00', name: 'SELAM CAFE PLC', hour: 18),
      _debit(3, amount: '500.00', name: 'HANA GIRMA', hour: 11),
      _debit(2, amount: '500.00'),
      _debit(1),
    ];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    await TransactionRepository().saveTransaction(
      Transaction(
        amount: 500,
        reference: buildManualTransactionReference(listedBankId, 77),
        receiver: 'Lunch',
        time: _day(3, 12).toIso8601String(),
        bankId: listedBankId,
        type: 'DEBIT',
      ),
      skipAutoCategorization: true,
    );

    final saved = await _teachRight(type);
    expect((await _bringIn(saved)).added, 3);
    // The one nearest in time is the one that was typed in.
    expect([for (final p in await payments()) p.receiver],
        ['SELAM CAFE PLC', 'HANA GIRMA', 'Lunch', 'SELAM CAFE PLC']);

    // It still does after another save, and holds back no more than that.
    final again = await _teachRight(type);
    expect((await _bringIn(again)).added, 0);
    expect(await payments(), hasLength(4));
  });

  test('one that differs in any way holds nothing back', () async {
    final type = [_debit(3, amount: '500.00')];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    var number = 0;
    Future<void> add({
      int bankId = listedBankId,
      double amount = 500,
      String type = 'DEBIT',
      int day = 3,
      bool typed = true,
    }) {
      number++;
      return TransactionRepository().saveTransaction(
        Transaction(
          amount: amount,
          reference: typed
              ? buildManualTransactionReference(bankId, number)
              : 'FT$number',
          time: _day(day, 12).toIso8601String(),
          bankId: bankId,
          type: type,
        ),
        skipAutoCategorization: true,
      );
    }

    await add(bankId: 1);
    await add(amount: 500.5);
    await add(type: 'CREDIT');
    await add(day: 2);
    await add(typed: false);
    expect((await _bringIn(await _teachRight(type))).added, 1);
  });

  test("a payment Totals knows by its number doesn't use up a typed one",
      () async {
    final type = [
      _debit(3, amount: '500.00', name: 'HANA GIRMA', hour: 18),
      _debit(3, amount: '500.00', name: 'SELAM CAFE PLC', hour: 11),
    ];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    // The one nearest to it in time came in long ago, before Totals kept
    // where a payment came from.
    for (final reference in [
      'FT26303X11',
      buildManualTransactionReference(listedBankId, 77),
    ]) {
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 500,
          reference: reference,
          time: _day(3, 12).toIso8601String(),
          bankId: listedBankId,
          type: 'DEBIT',
        ),
        skipAutoCategorization: true,
      );
    }
    expect((await _bringIn(await _teachRight(type))).added, 0);
  });

  test(
      'an account added without its old payments gets none of them, only what '
      'came after it was added', () async {
    final now = DateTime.now();
    final old = [
      for (var day = 3; day >= 1; day--)
        _debit(day, at: now.subtract(Duration(days: 10 - day))),
    ];
    final inbox = await freshPhone(old);
    await _register(wantsOldPayments: false);
    expect(await payments(), isEmpty);

    // This one came in before Totals could read it. It isn't old.
    final later = _debit(9, at: now.add(const Duration(minutes: 5)));
    inbox.messages = [later, ...old];
    final saved = await _teachRight(inbox.messages);
    expect((await _bringIn(saved)).added, 1);
    expect((await payments()).single.amount, 109.5);

    // Added again with the switch on, it gets everything.
    await AccountRepository().deleteAccount('1000123455678', listedBankId);
    await _register();
    expect(await payments(), hasLength(4));
  });

  test('the answer about old payments goes along with a completed number',
      () async {
    final now = DateTime.now();
    final old = [
      for (var day = 3; day >= 1; day--)
        _debit(day, at: now.subtract(Duration(days: 10 - day))),
    ];
    await freshPhone(old);
    await registerWithoutOldPayments(listedBankId, '1000****5678');
    await AccountRepository().deleteAccount('1000****5678', listedBankId);
    await addAccount(listedBankId, '1000123455678');
    Future<void> move() => AccountHistoryChoice.move(
          bankId: listedBankId,
          from: '1000****5678',
          to: '1000123455678',
        );
    await move();
    // Once more has nothing to move, and doesn't lose the answer.
    await move();
    expect((await _bringIn(await _teachRight(old))).added, 0);
    expect(
      await AccountHistoryChoice.startOf(
        bankId: listedBankId,
        accountNumber: '1000****5678',
      ),
      isNull,
    );
  });

  test("an account that wants its old payments doesn't bring in another's",
      () async {
    InboxSms of(String account, int day) => sms(
          _sender,
          _debit(day).body.replaceFirst('1000****5678', account),
          _day(day),
        );
    final type = [
      of('1000****9911', 4),
      of('1000****5678', 3),
      of('1000****9911', 2),
      of('1000****5678', 1),
    ];
    await freshPhone(type);
    await _teachRight([type[1], type[3], type[0], type[2]]);
    await registerWithoutOldPayments(listedBankId, '1000777779911');
    await _register();
    expect([for (final p in await payments()) p.amount], [101.5, 103.5]);
  });

  test('a lot of messages are read the same way', () async {
    // Enough to go to the background: one a day for three years.
    final type = [
      for (var i = 0; i < 1100; i++)
        _debit(
          1 + i % 28,
          amount: '${10 + i}.25',
          hour: i,
          at: _day(28).subtract(Duration(days: i)),
        ),
    ];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final result = await _bringIn(await _teachRight(type));
    expect(result.added, 1100);
    final all = await payments();
    expect(all.last.amount, 10.25);
    expect(all.first.amount, 1109.25);
    expect(all.first.ownerAccountNumber, '1000123455678');
  });

  test('saves that come while one is still at work are picked up after',
      () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    final inbox = await freshPhone([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');
    final open = Completer<void>();
    inbox.gate = open.future;

    final first = _bringIn(await _teachRight(out));
    final second = _bringIn(await _teachRight(into, isCredit: true));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await payments(), isEmpty);
    expect(PaymentsImportTracker.instance.isRunning(listedBankId), isTrue);
    open.complete();

    final results = [await first, await second];
    expect(results.fold<int>(0, (sum, result) => sum + result.added), 9);
    expect(await payments(), hasLength(9));
    expect(PaymentsImportTracker.instance.takeResult(listedBankId)?.added, 9);
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('two at the very same moment take turns', () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    final inbox = await freshPhone([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');
    final saves = [
      await _teachRight(out),
      await _teachRight(into, isCredit: true),
    ];
    final results = await Future.wait(saves.map(_bringIn));
    expect(results.fold<int>(0, (sum, result) => sum + result.added), 9);
    expect(await payments(), hasLength(9));
    expect(inbox.reads, 1, reason: 'the first one did the work of both');
  });

  test('waits for the first import of the account, and nothing doubles',
      () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    final inbox = await freshPhone([...into, ...out]);
    await _teachRight(out);
    final open = Completer<void>();
    inbox.gate = open.future;

    final registering = _register();
    while (inbox.reads == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // The import has read what was taught by now; this comes on top.
    final coming = _bringIn(await _teachRight(into, isCredit: true));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await payments(), isEmpty);
    expect(inbox.reads, 1, reason: 'it has not started yet');
    open.complete();
    await registering;
    expect((await coming).added, 4);
    expect(await payments(), hasLength(9));
  });

  test('waits while the accounts are being reparsed', () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    final inbox = await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final status = AccountSyncStatusService.instance
      ..setSyncStatus('1000123455678', listedBankId, 'Reparsing');
    final coming = _bringIn(await _teachRight(type));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(inbox.reads, 0);
    status.clearSyncStatus('1000123455678', listedBankId);
    expect((await coming).added, 5);
  });

  test('the app is closed before anything came in: the next save does both',
      () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    final inbox = await freshPhone([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');

    SmsInbox.instance = _ClosedInbox();
    final result = await _bringIn(await _teachRight(out));
    expect(result.isEmpty, isTrue);
    expect(PaymentsImportTracker.instance.isRunning(listedBankId), isFalse);
    expect(await payments(), isEmpty);
    expect(await UnfinishedImports.left(bankId: listedBankId), hasLength(1));

    SmsInbox.instance = inbox;
    final next = await _bringIn(await _teachRight(into, isCredit: true));
    expect(next.added, 9);
    expect(await payments(), hasLength(9));
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('the app is closed right after Save: the next save does both', () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    await freshPhone([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');
    await _teachRight(out);
    expect(await UnfinishedImports.left(bankId: listedBankId), hasLength(1));

    final next = await _bringIn(await _teachRight(into, isCredit: true));
    expect(next.added, 9);
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('what a save has to do is written down before the save itself',
      () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final db = await DatabaseHelper.instance.database;
    await db.execute('''
      CREATE TRIGGER closed BEFORE INSERT ON custom_sms_patterns
      BEGIN SELECT RAISE(ABORT, 'closed'); END
    ''');
    await expectLater(_teachRight(type), throwsA(anything));
    expect(await UnfinishedImports.left(), hasLength(1));

    // Saving once more works, and there is still one thing to do.
    await db.execute('DROP TRIGGER closed');
    final saved = await _teachRight(type);
    expect(await UnfinishedImports.left(), hasLength(1));
    expect((await _bringIn(saved)).added, 5);
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('taught again before its payments came in: they still do', () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    final inbox = await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final open = Completer<void>();
    inbox.gate = open.future;
    final wrong = {..._right(type.first)};
    final amount = wrong[SmsTemplateField.amount]!;
    wrong[SmsTemplateField.amount] = wrong[SmsTemplateField.balance]!;
    wrong[SmsTemplateField.balance] = amount;

    // A busy phone: neither save has got its turn when the second comes.
    SmsInbox.instance = _ClosedInbox();
    final coop = await _coop();
    final first = await teach(
      coop,
      type.first,
      wrong,
      isCredit: false,
      type: type,
    );
    await _bringIn(first);
    SmsInbox.instance = inbox;
    final second = await _teachRight(type);
    expect(second.replaced, hasLength(1));
    final coming = _bringIn(second);
    open.complete();
    expect((await coming).added, 5, reason: "nobody deleted these");
    expect([for (final p in await payments()) p.amount],
        [101.5, 102.5, 103.5, 104.5, 105.5]);
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('done once more, nothing comes in twice', () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final saved = await _teachRight(type);
    expect((await _bringIn(saved)).added, 5);

    // Closed right before the work was taken off the list.
    await UnfinishedImports.addTaught(listedBankId, saved: [saved.pattern]);
    await TaughtHistoryService.instance.finishUnfinished();
    expect(await payments(), hasLength(5));
    expect(await UnfinishedImports.left(), isEmpty);
  });

  test('what was left unfinished in another profile waits for that profile',
      () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    final inbox = await freshPhone(type);
    final profiles = ProfileRepository();
    Future<int> profile(String name) => profiles
        .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
    final home = await profile('Home');
    final shop = await profile('Shop');
    await profiles.setActiveProfile(home);
    await addAccount(listedBankId, '1000123455678');
    await _teachRight(type);

    await profiles.setActiveProfile(shop);
    await TaughtHistoryService.instance.finishUnfinished();
    expect(inbox.reads, 0);
    await profiles.setActiveProfile(home);
    await TaughtHistoryService.instance.finishUnfinished();
    expect(await payments(), hasLength(5));
  });

  test("a payment another profile has already doesn't count as added",
      () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    final profiles = ProfileRepository();
    Future<int> profile(String name) => profiles
        .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
    await profiles.setActiveProfile(await profile('Home'));
    await addAccount(listedBankId, '1000123455678');
    await TransactionRepository().saveTransaction(
      Transaction(
        amount: 102.5,
        reference: 'FT26302X9',
        time: _day(2).toIso8601String(),
        bankId: listedBankId,
        type: 'DEBIT',
        profileId: await profile('Shop'),
      ),
      skipAutoCategorization: true,
    );
    expect((await _bringIn(await _teachRight(type))).added, 4);
    expect(await payments(), hasLength(4));
    expect(
      await TransactionSourceSmsRepository().getForTransaction('FT26302X9'),
      isNull,
      reason: "the other profile's payment isn't touched",
    );
  });

  test(
      'work for something that was deleted since is dropped; for a save that '
      "isn't there it waits a day", () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final saved = await _teachRight(type);
    await CustomPatternService.instance.deletePattern(saved.pattern);
    final service = TaughtHistoryService.instance;
    await service.finishUnfinished();
    expect(await UnfinishedImports.left(), isEmpty);

    // Written down, but the app was closed before the save itself.
    final never = CustomSmsPattern.fromRow({
      ...saved.pattern.toRow(),
      'regex': r'ETB (?<amount>\d+) for nothing',
    });
    await UnfinishedImports.addTaught(listedBankId, saved: [never]);
    await service.finishUnfinished();
    expect(
      await UnfinishedImports.left(),
      hasLength(1),
      reason: 'it can be about to happen',
    );

    final prefs = await SharedPreferences.getInstance();
    const key = 'unfinished_payment_imports_v1';
    final entry =
        jsonDecode(prefs.getStringList(key)!.single) as Map<String, dynamic>;
    final at = DateTime.now().subtract(const Duration(hours: 25));
    entry['id'] = '${at.microsecondsSinceEpoch}-0';
    await prefs.setStringList(key, [jsonEncode(entry)]);
    await service.finishUnfinished();
    expect(await UnfinishedImports.left(), isEmpty);
    expect(await payments(), isEmpty);
  });

  test('clearing what was taught drops the work of its saves', () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    await _teachRight(type);
    await UnfinishedImports.addFirstImport(listedBankId);
    await UnfinishedImports.forgetTaught();
    expect((await UnfinishedImports.left()).single.isFirstImport, isTrue);
  });

  test('a first import that was cut short is finished by the next save',
      () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    final inbox = await freshPhone([...into, ...out]);
    await _teachRight(out);
    SmsInbox.instance = _ClosedInbox();
    await _register();
    expect(await payments(), isEmpty);
    expect(notifications.where((text) => text.contains('added')), isEmpty);

    SmsInbox.instance = inbox;
    final saved = await _teachRight(into, isCredit: true);
    expect((await _bringIn(saved)).added, 9);
    expect(await payments(), hasLength(9));
  });

  test('a message that waited in Failed Parsings leaves the list', () async {
    // It lost a space on arrival, like a long SMS can.
    final arrived = _debit(5).body.replaceFirst('to SELAM', 'toSELAM');
    const other = 'Dear Customer, ETB 5.00 was paid for your card.';
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final failed = FailedParseRepository();
    for (final (body, reason) in [
      (arrived, FailedParse.noMatchingPatternReason),
      (other, FailedParse.noMatchingPatternReason),
      (type.last.body, 'Duplicate transaction FT1'),
    ]) {
      await failed.add(
        FailedParse(
          address: _sender,
          body: body,
          reason: reason,
          timestamp: _day(5).toIso8601String(),
        ),
      );
    }

    expect((await _bringIn(await _teachRight(type))).added, 5);
    expect(
      {for (final item in await failed.getAll()) item.body},
      {other, type.last.body},
    );

    // The first import of a new account does the same.
    await AccountRepository().deleteAccount('1000123455678', listedBankId);
    await failed.add(
      FailedParse(
        address: _sender,
        body: arrived,
        reason: FailedParse.noMatchingPatternReason,
        timestamp: _day(5).toIso8601String(),
      ),
    );
    await _register();
    expect(await failed.getAll(), hasLength(2));
  });

  test('payments that were deleted stay deleted', () async {
    final out = [for (var day = 5; day >= 1; day--) _debit(day)];
    final into = [for (var day = 14; day >= 11; day--) _credit(day)];
    await freshPhone([...into, ...out]);
    await addAccount(listedBankId, '1000123455678');
    expect((await _bringIn(await _teachRight(out))).added, 5);
    await deleteLikeTheUser([(await payments()).first]);

    // Another type of the bank, and then the same one once more.
    expect(
      (await _bringIn(await _teachRight(into, isCredit: true))).added,
      4,
    );
    expect(await payments(), hasLength(8));
    final again = await _teachRight(out);
    expect(again.replaced, hasLength(1));
    expect((await _bringIn(again)).added, 0);
    expect(await payments(), hasLength(8));
  });

  test(
      'payments held back because the wrong word was taken for the '
      'transaction number come in with the right one', () async {
    InboxSms branch(int day) => sms(
          _sender,
          'Branch TT2026: ETB ${100 + day}.50 debited. Balance ETB '
          '${9000 - day}.15. Ref FT26${300 + day}X9',
          _day(day),
        );
    final type = [for (var day = 4; day >= 1; day--) branch(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    Future<SavedPattern> save(String regex) async =>
        CustomPatternService.instance.savePattern(
          source: sourceOf(type, bank: await _coop()),
          bank: await _coop(),
          result: SmsTemplateBuildResult(
            regex: regex,
            skeleton: '',
            values: const {},
          ),
          isCredit: false,
          exampleBody: type.first.body,
          typeMessages: type,
        );
    const amount = r'ETB (?<amount>[\d.]+) debited\. Balance ETB '
        r'(?<balance>[\d.]*\d)\.';
    final wrong = await save('Branch (?<reference>\\w+): $amount');
    expect((await _bringIn(wrong)).added, 1, reason: 'all have one number');

    final right = await save('$amount Ref (?<reference>\\w+)');
    expect(right.replaced, hasLength(1));
    expect((await _bringIn(right)).added, 3);
    expect(await payments(), hasLength(4));
  });

  group("Dashen's second message about a payment", () {
    InboxSms superApp(int day, String amount, String balance) => sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB $amount from '
              'your account 5107******011 to ${_names[day % 4]} on $day/11/2026 '
              'with transaction reference 107LTWS26${4800 + day}WQ. Your current '
              'balance is ETB $balance.',
          _day(day),
        );
    final type = [
      superApp(3, '700.00', '2,300.40'),
      superApp(2, '1,400.00', '3,000.40'),
      superApp(1, '55.00', '4,400.40'),
    ];
    const right = {
      SmsTemplateField.amount: '700.00',
      SmsTemplateField.account: '5107******011',
      SmsTemplateField.counterparty: 'DAWIT ALEMU',
      SmsTemplateField.reference: '107LTWS264803WQ',
      SmsTemplateField.balance: '2,300.40',
    };

    Future<PaymentsImportResult> teachSuperApp(
      Map<SmsTemplateField, String> taps,
    ) async =>
        _bringIn(
          await teach(
            (await BankConfigService().getBanks(allowRemoteFetch: false))
                .singleWhere((bank) => bank.id == 4),
            type.first,
            taps,
            isCredit: false,
            type: type,
            source: sourceOf(type),
          ),
        );

    /// Dashen's own message about the second one came in long ago.
    Future<void> begin() async {
      await freshPhone(type);
      await addAccount(4, '5107123456011');
      await TransactionRepository().saveTransaction(
        Transaction(
          amount: 1400,
          reference: 'DASHEN-1',
          note: 'For the roof',
          time: _day(2).toIso8601String(),
          bankId: 4,
          type: 'DEBIT',
          currentBalance: '3000.40',
          accountNumber: '011',
        ),
        skipAutoCategorization: true,
      );
    }

    test("doesn't add it again, not even once it is deleted", () async {
      await begin();
      expect((await teachSuperApp(right)).added, 2);
      expect([for (final p in await payments()) p.amount], [55, 1400, 700]);

      await deleteLikeTheUser([(await payments())[1]]);
      expect((await teachSuperApp(right)).added, 0);
      expect([for (final p in await payments()) p.amount], [55, 700]);
    });

    test('nor when both were sent at night, to a phone that was off', () async {
      final morning = _day(3, 8);
      // It has a number of its own, so only the money tells they are one.
      final own = sms(
        'DashenBank',
        'Dear Abebe, ETB 1,400.00 has been debited from your account '
            '5107******011 on 2026-11-02 at 21:15:05. Your current balance is '
            'ETB 3,000.40 https://receipt.dashensuperapp.com/receipt/'
            '387TBTM26306000X',
        morning,
      );
      await freshPhone([
        own,
        for (final message in type)
          message == type[1]
              ? sms(message.address, message.body, morning)
              : message,
      ]);
      await addAccount(4, '5107123456011');
      // It came in live, with the time it was sent.
      await SmsService.processMessage(
        own.body,
        own.address,
        messageDate: _day(2, 21),
        allowRemoteBankFetch: false,
      );
      expect(await payments(), hasLength(1));
      await teachSuperApp(right);
      expect([for (final p in await payments()) p.amount], [55, 1400, 700]);
    });

    test('is joined to it when the answers were wrong at first', () async {
      await begin();
      final swapped = {
        ...right,
        SmsTemplateField.amount: '2,300.40',
        SmsTemplateField.balance: '700.00',
      };
      expect((await teachSuperApp(swapped)).added, 3);
      final result = await teachSuperApp(right);
      expect(result.fixed, 3);
      expect(result.added, 0);
      final all = await payments();
      expect([for (final p in all) p.amount], [55, 1400, 700]);
      // The one that was there first, with the name only the other one tells.
      expect(all[1].reference, 'DASHEN-1');
      expect(all[1].note, 'For the roof');
      expect(all[1].receiver, 'HANA GIRMA');
      expect((await teachSuperApp(right)).isEmpty, isTrue);
    });
  });

  test('without an account there is nothing to bring in', () async {
    final type = [for (var day = 3; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    final result = await _bringIn(await _teachRight(type));
    expect(result.isEmpty, isTrue);
    expect(await payments(), isEmpty);
    expect(await UnfinishedImports.left(), isEmpty);
    // Adding the account does it.
    await _register();
    expect(await payments(), hasLength(3));
    final db = await DatabaseHelper.instance.database;
    expect(await db.query('transaction_source_sms'), hasLength(3));
  });
}

/// A phone that doesn't answer: stands for the app being closed halfway.
class _ClosedInbox extends SmsInbox {
  @override
  Future<Set<String>> senders() async => throw StateError('closed');
}
