import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

const _names = ['ABEBE KEBEDE', 'SELAM CAFE PLC', 'HANA GIRMA'];

InboxSms _debit(int day, {String sender = 'COOPayEBIRR', String? account}) =>
    sms(
      sender,
      'Dear Customer, your account ${account ?? '1000****5678'} has been '
      'debited with ETB ${100 + day}.50 to ${_names[day % 3]} on $day/11/2026. '
      'Balance: ETB ${9000 - day * 10}.15. Ref: FT26${300 + day}X9',
      DateTime(2026, 11, day, 9),
    );

Map<SmsTemplateField, String> _right(int day) => {
      SmsTemplateField.account: '1000****5678',
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.counterparty: _names[day % 3],
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    };

Future<Bank> _coop() async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);

/// Add Account, until its payments are in. Returns what it said meanwhile.
Future<List<String>> _register(int bankId, {String? number}) async {
  final said = <String>[];
  final done = Completer<void>();
  await AccountRegistrationService().registerAccount(
    accountNumber: number ?? '1000123455678',
    accountHolderName: 'Abebe Kebede',
    bankId: bankId,
    onProgress: (stage, progress) =>
        said.add('$stage ${(progress * 100).round()}%'),
    onSyncComplete: done.complete,
  );
  await done.future;
  return said;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_first_import_test'));

  test('says in plain words what it does and what came in', () async {
    final type = [for (var day = 19; day >= 1; day--) _debit(day)];
    await freshPhone(type);
    await teach(
      await _coop(),
      type.first,
      _right(19),
      isCredit: false,
      type: type,
    );
    final status = AccountSyncStatusService.instance;
    final shown = <String?>{};
    void look() => shown.add(status.getSyncStatus('1000123455678', 14));
    status.addListener(look);
    addTearDown(() => status.removeListener(look));

    final said = await _register(listedBankId);
    expect(await payments(), hasLength(19));
    expect(said.first, 'Adding your payments… 0%');
    expect(said, contains('Adding your payments… 53%'));
    expect(said.last, '19 payments added. 100%');
    expect(shown, {'Adding your payments…', null});
    expect(PaymentsImportTracker.instance.takeResult(14)?.added, 19);

    expect(
      notifications.first,
      'CBO: Adding your payments… (0%) - ****5678',
    );
    expect(notifications.last, 'CBO: 19 payments added.');
    for (final text in [...said, ...notifications]) {
      expect(text.toLowerCase(), isNot(matches('sync|pars|import')));
    }
  });

  test('one payment, and none', () async {
    final type = [_debit(4)];
    await freshPhone(type);
    await teach(
      await _coop(),
      type.first,
      _right(4),
      isCredit: false,
      type: type,
    );
    await _register(listedBankId);
    expect(notifications.last, 'CBO: 1 payment added.');

    notifications.clear();
    PaymentsImportTracker.instance.reset();
    await freshInbox(const []);
    await _register(listedBankId, number: '1000999999911');
    expect(notifications.last, 'CBO: No payments found.');
    expect(PaymentsImportTracker.instance.takeResult(14)?.isEmpty, isTrue);
  });

  test('says so when the phone gives no messages, and they come in later',
      () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    final inbox = await freshPhone(type);
    await teach(
      await _coop(),
      type.first,
      _right(5),
      isCredit: false,
      type: type,
    );
    SmsInbox.instance = _NoInbox();
    final said = await _register(listedBankId);
    const sorry =
        "Totals couldn't add your old payments yet, but will try again.";
    expect(said.last, '$sorry 100%');
    expect(notifications.last, 'CBO: $sorry');

    // The next time the app opens.
    SmsInbox.instance = inbox;
    await TaughtHistoryService.instance.finishUnfinished();
    expect(await payments(), hasLength(5));
  });

  for (final (moment, isWaiting) in [
    ('it is at work', false),
    ('it waits for its turn', true),
  ]) {
    test('goes on for its own profile when the user switches while $moment',
        () async {
      final type = [for (var day = 5; day >= 1; day--) _debit(day)];
      final inbox = await freshPhone(type);
      await teach(
        await _coop(),
        type.first,
        _right(5),
        isCredit: false,
        type: type,
      );
      final profiles = ProfileRepository();
      Future<int> profile(String name) => profiles
          .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
      final home = await profile('Home');
      final shop = await profile('Shop');
      await profiles.setActiveProfile(home);
      final open = Completer<void>();
      if (isWaiting) {
        unawaited(BankImportQueue.run(listedBankId, () => open.future));
      } else {
        inbox.gate = open.future;
      }
      final registering = _register(listedBankId);
      while (isWaiting
          ? !(await UnfinishedImports.left()).any((job) => job.isFirstImport)
          : inbox.reads == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await profiles.setActiveProfile(shop);
      open.complete();

      expect((await registering).last, '5 payments added. 100%');
      expect(await payments(), isEmpty, reason: 'nothing for this one');
      await profiles.setActiveProfile(home);
      expect(await payments(), hasLength(5));
    });
  }

  test("a message something is wrong with doesn't hold the others back",
      () async {
    final type = [for (var day = 5; day >= 1; day--) _debit(day)];
    await freshPhone([_BrokenSms(), ...type]);
    await teach(
      await _coop(),
      type.first,
      _right(5),
      isCredit: false,
      type: type,
    );
    await _register(listedBankId);
    expect(await payments(), hasLength(5));
    expect(notifications.last, 'CBO: 5 payments added.');
  });

  for (final (usual, rare, named) in const [
    ('Siinqee Bank', 'SiinqeeBank', false),
    ('Tsehay Bank', 'TsehayBank', false),
    ('LAKESIDE BANK', 'LakesideBank', true),
  ]) {
    test('$usual also writes $rare: 19 of 19 payments come in', () async {
      final type = [
        for (var day = 19; day >= 1; day--)
          _debit(day, sender: day <= 12 ? usual : rare),
      ];
      await freshPhone(type);
      final service = CustomPatternService.instance;
      final source = (await service.loadSources()).single;
      expect(source.messages, hasLength(19), reason: 'one sender to Totals');
      final bank = named
          ? await service.newCustomBank(
              name: 'Lakeside Bank',
              address: source.address,
            )
          : CustomPatternService.namedBank(
              source.address,
              await service.catalogBanks(),
            )!;
      await teach(
        bank,
        type.first,
        _right(19),
        isCredit: false,
        type: type,
        source: source,
      );
      await _register(bank.id);
      expect(await payments(), hasLength(19));
    });
  }

  test("a second account at the bank doesn't bring the payments in again",
      () async {
    final type = [
      for (var day = 6; day >= 1; day--)
        _debit(day, account: day.isEven ? '1000****5678' : '1000****9911'),
    ];
    await freshPhone(type);
    await teach(
      await _coop(),
      type.first,
      _right(6),
      isCredit: false,
      type: type,
    );
    await _register(listedBankId);
    expect(await payments(), hasLength(6));
    PaymentsImportTracker.instance.reset();
    await _register(listedBankId, number: '1000777779911');
    final all = await payments();
    expect(all, hasLength(6));
    expect(PaymentsImportTracker.instance.takeResult(14)?.added, 0);
    expect({for (final p in all) p.ownerAccountNumber},
        {'1000123455678', '1000777779911'});
    // Three of them are the new account's, and that's what was asked for.
    expect(notifications.last, 'CBO: 3 payments added.');
  });

  test('two messages about a payment are one, and stay away once it is deleted',
      () async {
    InboxSms alert(int day) => sms(
          'Dashen',
          "Dear Customer, your account '5107******011' is debited with ETB "
              '${100 + day}.00 on 0$day/11/2026. Your current balance is ETB '
              '${9000 - day}.40.',
          DateTime(2026, 11, day, 9),
        );
    InboxSms superApp(int day) => sms(
          'DB SuperApp',
          'Dear Abebe, you have successfully transferred ETB ${100 + day}.00 '
              'from your account 5107******011 to ${_names[day % 3]} on '
              '$day/11/2026. Your current balance is ETB ${9000 - day}.40.',
          DateTime(2026, 11, day, 9, 1),
        );
    final type = [for (var day = 3; day >= 1; day--) superApp(day)];
    await freshPhone([
      for (var day = 3; day >= 1; day--) ...[superApp(day), alert(day)],
    ]);
    final dashen = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == 4);
    Future<SavedPattern> save({TeachSource? source}) => teach(
          dashen,
          type.first,
          const {
            SmsTemplateField.amount: '103.00',
            SmsTemplateField.account: '5107******011',
            SmsTemplateField.counterparty: 'ABEBE KEBEDE',
            SmsTemplateField.balance: '8997.40',
          },
          isCredit: false,
          type: type,
          source: source,
        );
    await save(source: sourceOf(type));
    await _register(4, number: '5107123456011');
    expect(notifications.last, 'Dashen: 3 payments added.');
    expect(await payments(), hasLength(3));

    await deleteLikeTheUser([(await payments()).first]);
    final saved = await save();
    final result = await TaughtHistoryService.instance.bringIn(
      bankId: 4,
      saved: [saved.pattern],
      replaced: saved.replaced,
    );
    expect(result.added, 0);
    expect([for (final p in await payments()) p.amount], [102, 103]);

    // Nor with another account at the bank, which has every message looked at.
    await _register(4, number: '5107123456022');
    expect([for (final p in await payments()) p.amount], [102, 103]);
  });

  final twoAccounts = [
    for (var day = 6; day >= 1; day--)
      _debit(day, account: day.isEven ? '1000****5678' : '1000****9911'),
  ];
  final fees = [
    for (var day = 2; day >= 1; day--)
      sms(
        'COOPayEBIRR',
        'Yearly card fee ETB ${10 + day}.00 taken. Left ETB 900.00.',
        DateTime(2026, 11, day, 20),
      ),
  ];

  test('a save that has its turn before the first import leaves it its work',
      () async {
    await freshPhone([...fees, ...twoAccounts]);
    Future<SavedPattern> save(
      List<InboxSms> type,
      Map<SmsTemplateField, String> taps,
    ) async =>
        teach(await _coop(), type.first, taps, isCredit: false, type: type);
    await save(twoAccounts, _right(6));
    await registerWithoutOldPayments(listedBankId, '1000123455678');

    // Both have to wait, the save first.
    final open = Completer<void>();
    unawaited(BankImportQueue.run(listedBankId, () => open.future));
    final saved = await save(fees, const {SmsTemplateField.amount: '12.00'});
    final saving = TaughtHistoryService.instance
        .bringIn(bankId: listedBankId, saved: [saved.pattern]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final registering = _register(listedBankId, number: '1000777779911');
    while (!(await UnfinishedImports.left()).any((job) => job.isFirstImport)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    open.complete();

    expect((await saving).added, 0);
    expect((await registering).last, '3 payments added. 100%');
    expect(await payments(), hasLength(3));
  });

  test('counts what a save brought in before its turn', () async {
    final inbox = await freshPhone([...fees, ...twoAccounts]);
    await registerWithoutOldPayments(listedBankId, '1000123455678');
    final open = Completer<void>();
    inbox.gate = open.future;
    Future<PaymentsImportResult> save(
      List<InboxSms> type,
      Map<SmsTemplateField, String> taps,
    ) async {
      final saved = await teach(
        await _coop(),
        type.first,
        taps,
        isCredit: false,
        type: type,
      );
      return TaughtHistoryService.instance.bringIn(
        bankId: listedBankId,
        saved: [saved.pattern],
        replaced: saved.replaced,
      );
    }

    final saves = [
      save(twoAccounts, _right(6)),
      save(fees, const {SmsTemplateField.amount: '12.00'}),
    ];
    final registering = _register(listedBankId, number: '1000777779911');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    open.complete();
    await Future.wait(saves);
    final said = await registering;
    expect(said.last, '3 payments added. 100%');
    expect(notifications.last, 'CBO: 3 payments added.');
    expect(await payments(), hasLength(3));
  });
}

class _NoInbox extends SmsInbox {
  @override
  Future<Set<String>> senders() async => throw StateError('no permission');
}

class _BrokenSms extends InboxSms {
  _BrokenSms()
      : super(
          address: 'COOPayEBIRR',
          body: '',
          date: DateTime(2026, 11, 6, 9),
          id: 1,
        );

  @override
  String get body => throw StateError('broken');
}
