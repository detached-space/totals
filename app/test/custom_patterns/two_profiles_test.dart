import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_sender_picker_page.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/widgets/account_sheet_parts.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/profile.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// Two profiles on one phone. What was taught is shared by both; an account
/// is only in one of them.

InboxSms _paid(int day) => sms(
      'COOPayEBIRR',
      'Dear Abebe, your account 1000****5678 has been debited with ETB '
          '${100 + day}.50. Balance: ETB ${900 - day}.50. Ref: FT26${300 + day}X9',
      DateTime(2026, 12, day, 10),
    );

InboxSms _received(int day) => sms(
      'COOPayEBIRR',
      'Dear Abebe, ETB ${500 + day}.00 came into your account 1000****5678 '
          'from HANA GIRMA. You now have ETB ${1500 + day}.50.',
      DateTime(2026, 12, day, 12),
    );

final _type = [for (var day = 6; day >= 3; day--) _paid(day)];
final _otherType = [for (var day = 9; day >= 8; day--) _received(day)];

const _account = '1000****5678';

late int _home;
late int _shop;

Future<void> _teachPaid(Bank bank) async {
  final saved = await teach(
    bank,
    _type.first,
    {
      SmsTemplateField.account: _account,
      SmsTemplateField.amount: '106.50',
      SmsTemplateField.balance: '894.50',
      SmsTemplateField.reference: 'FT26306X9',
    },
    isCredit: false,
    type: _type,
  );
  await TaughtHistoryService.instance.bringIn(
    bankId: bank.id,
    saved: [saved.pattern],
    replaced: saved.replaced,
  );
}

/// Taught, with its account and its payments, in the profile "Home". Then
/// "Shop" is the one in use.
Future<Bank> _setUp() async {
  await freshPhone([..._otherType, ..._type]);
  final profiles = ProfileRepository();
  Future<int> add(String name) =>
      profiles.saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
  _home = await add('Home');
  _shop = await add('Shop');
  await profiles.setActiveProfile(_home);
  final bank = await seedListedBank();
  await addAccount(bank.id, _account, holder: 'Abebe');
  await _teachPaid(bank);
  expect(await payments(), hasLength(4));
  await profiles.setActiveProfile(_shop);
  return bank;
}

Future<List<String>> _accountsOf(int profile) async => [
      for (final account
          in await AccountRepository().getAccounts(profileId: profile))
        if (account.bank == listedBankId) account.accountNumber,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_two_profiles_test'));

  test("the form doesn't offer the other profile's account", () async {
    await _setUp();
    final prefill =
        await CustomPatternService.instance.accountPrefill(listedBankId);
    expect(prefill.accountNumber, isEmpty);
    expect(prefill.hasAccount, isFalse);
    // The messages do show a number, so nothing is said about digits.
    expect(prefill.showsNumber, isTrue);
  });

  test("the other profile's account can't be taken away from it", () async {
    await _setUp();
    final service = AccountRegistrationService();
    for (final number in [_account, '1000123455678']) {
      expect(
        await service.useOf(number, listedBankId),
        AccountNumberUse.isInAnotherProfile,
        reason: number,
      );
      expect(
        await service.registerAccount(
          accountNumber: number,
          accountHolderName: 'Abebe',
          bankId: listedBankId,
        ),
        isNull,
      );
    }
    expect(await _accountsOf(_home), [_account]);
    expect(await _accountsOf(_shop), isEmpty);

    // Another account at the same bank is a new one.
    expect(
      await service.useOf('1000987654321', listedBankId),
      AccountNumberUse.isNew,
    );
  });

  test('what is taught in one profile brings the old payments in to the other',
      () async {
    final bank = await _setUp();
    final saved = await teach(
      bank,
      _otherType.first,
      {
        SmsTemplateField.account: _account,
        SmsTemplateField.amount: '509.00',
        SmsTemplateField.counterparty: 'HANA GIRMA',
        SmsTemplateField.balance: '1509.50',
      },
      isCredit: true,
      type: _otherType,
    );
    await TaughtHistoryService.instance.bringIn(
      bankId: bank.id,
      saved: [saved.pattern],
      replaced: saved.replaced,
    );
    expect(await payments(), isEmpty, reason: 'Shop has no account there');

    // The next start of the app with that profile.
    await ProfileRepository().setActiveProfile(_home);
    await TaughtHistoryService.instance.finishUnfinished();
    expect(await payments(), hasLength(6));
  });

  test('deleting what was taught leaves the bank of the other profile alone',
      () async {
    await freshPhone();
    final profiles = ProfileRepository();
    Future<int> add(String name) => profiles
        .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
    _home = await add('Home');
    _shop = await add('Shop');
    await profiles.setActiveProfile(_home);
    final service = CustomPatternService.instance;
    final bank =
        await service.newCustomBank(name: 'Lake Bank', address: 'LAKE');
    final type = [
      for (var day = 3; day >= 1; day--)
        sms(
          'LAKE',
          'Your account $_account was debited with ETB ${100 + day}.50.',
          DateTime(2026, 12, day),
        ),
    ];
    await teach(
      bank,
      type.first,
      {
        SmsTemplateField.account: _account,
        SmsTemplateField.amount: '103.50',
      },
      isCredit: false,
      type: type,
      source: sourceOf(type),
    );
    await addAccount(bank.id, _account);
    await profiles.setActiveProfile(_shop);

    await service.deletePattern((await service.customPatterns()).single);
    // Its account needs the name and the logo.
    expect(
      [for (final left in await service.customBanks()) left.name],
      ['Lake Bank'],
    );
  });

  screenTest('nothing is left to do in the other profile', (tester) async {
    await tester.runAsync(_setUp);
    await openPage(
      tester,
      const TeachSenderPickerPage(),
      size: const Size(1080, 2340),
    );
    await settle(tester, shown: find.text('TAUGHT BY YOU'));
    expect(find.text('ONE STEP LEFT'), findsNothing);
    // New ones don't come in here, so nothing promises that.
    expect(find.text('Its account is in another profile'), findsOneWidget);

    await tester.tap(find.text('Cooperative Bank of Oromia'));
    await settle(
      tester,
      shown: find.text('Totals can read 4 of 6 payment messages.'),
    );
    expect(
      find.text(
        'Its account is in another profile. New payments are added while that one is in use.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('You can stop here'), findsNothing);
    // The payments are in the other profile: there's nothing to see here.
    expect(find.text('See your payments'), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
  });

  group('the other profile is deleted', () {
    // It takes its row with it, and nothing else.
    Future<Bank> setUpDeleted() async {
      final bank = await _setUp();
      await ProfileRepository().deleteProfile(_home);
      expect(await payments(), isEmpty);
      return bank;
    }

    test('its account can be added again, with its payments', () async {
      await setUpDeleted();
      final service = AccountRegistrationService();
      expect(
        await service.useOf('1000123455678', listedBankId),
        AccountNumberUse.isNew,
      );
      await registerWithOldPayments(listedBankId, '1000123455678');
      expect(await _accountsOf(_shop), ['1000123455678']);
      expect(await _accountsOf(_home), isEmpty);
      final all = await payments();
      expect(all, hasLength(4));
      expect(
        {for (final payment in all) payment.ownerAccountNumber},
        {'1000123455678'},
      );
      expect(notifications.last, endsWith('4 payments added.'));
    });

    test('with a name of its own, and not wanted at first', () async {
      InboxSms debit(int day) => sms(
            'CBE',
            'Dear Abebe your Account 1*****4321 has been debited with ETB '
                '${100 + day}.00 . Your Current Balance is ETB '
                '${9000 - day}.00. Thank you for Banking with CBE! '
                'https://apps.cbe.com.et:100/?id=FT26${1000 + day}4321Q',
            DateTime(2026, 12, day, 9),
          );
      final messages = [for (var day = 4; day >= 1; day--) debit(day)];
      await freshPhone(messages);
      final profiles = ProfileRepository();
      Future<int> add(String name) => profiles
          .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
      final gone = await add('Gone');
      final left = await add('Left');
      await profiles.setActiveProfile(gone);
      // The bank greets Abebe, so Totals puts its payments on no account.
      const number = '1000123454321';
      await registerWithOldPayments(1, number, holder: 'My salary');
      expect(
        [for (final payment in await payments()) payment.ownerAccountNumber],
        [null, null, null, null],
      );
      await profiles.deleteProfile(gone);
      await profiles.setActiveProfile(left);
      await registerWithoutOldPayments(1, number);
      expect(await payments(), isEmpty);
      await AccountRepository().deleteAccount(number, 1);
      await registerWithOldPayments(1, number, holder: 'My salary');
      expect(await payments(), hasLength(4));
      expect(notifications.last, endsWith('4 payments added.'));
    });

    test('two accounts at one bank, and nothing comes twice', () async {
      // Without a transaction number, nothing but the SMS tells that a payment
      // is there already.
      InboxSms debit(int day, String end) => sms(
            'CBE',
            'Dear Abebe your Account 1*****$end has been debited with ETB '
                '${100 + day}.00 . Your Current Balance is ETB '
                '${9000 - day}.00. Thank you for Banking with CBE!',
            DateTime(2026, 12, day, 9),
          );
      await freshPhone([
        for (var day = 8; day >= 5; day--) debit(day, '8765'),
        for (var day = 4; day >= 1; day--) debit(day, '4321'),
      ]);
      final profiles = ProfileRepository();
      for (final name in ['Gone', 'Gone too', 'Left']) {
        final before = await profiles.getActiveProfileId();
        await profiles.setActiveProfile(
          await profiles.saveProfile(
            Profile(name: name, createdAt: DateTime(2026, 11)),
          ),
        );
        if (name != 'Gone') await profiles.deleteProfile(before!);
        // While only the first one is there, the SMS about the other one come
        // in too: the bank greets the same person.
        await registerWithOldPayments(1, '1000123454321');
        await registerWithOldPayments(1, '1000987658765');
        expect(await payments(), hasLength(8), reason: name);
      }
    });

    test('all its payments come, whatever another profile has', () async {
      final profiles = ProfileRepository();
      Future<int> add(String name) => profiles
          .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
      // No number and no balance, so the same words can be another payment.
      InboxSms bus(int day) => sms(
            'COOPayEBIRR',
            'Dear Abebe, ETB 10.00 went to ANBESSA BUS from your account '
                '1000****8765.',
            DateTime(2026, 12, day, 8, day),
          );
      InboxSms debit(int day) => sms(
            'COOPayEBIRR',
            'Dear Abebe, your account 1000****8765 has been debited with ETB '
                '${100 + day}.50. Balance: ETB ${900 - day}.50.',
            DateTime(2026, 12, day, 9),
          );
      final buses = [
        for (final day in [13, 11, 9, 7]) bus(day)
      ];
      final debits = [for (var day = 6; day >= 3; day--) debit(day)];
      final inbox = await freshPhone();
      final bank = await seedListedBank();
      final home = await add('Home');
      final shop = await add('Shop');
      final left = await add('Left');
      await profiles.setActiveProfile(home);
      await addAccount(bank.id, '1000123454321', holder: 'Abebe');
      for (final (type, taps) in [
        (buses, {SmsTemplateField.amount: '10.00'}),
        (
          debits,
          {
            SmsTemplateField.account: '1000****8765',
            SmsTemplateField.amount: '106.50',
            SmsTemplateField.balance: '894.50',
          },
        ),
      ]) {
        await teach(bank, type.first, taps, isCredit: false, type: type);
      }
      // They come in at home: the bank greets the same person there.
      for (final message in [...buses, ...debits].reversed) {
        await SmsService.processMessage(
          message.body,
          message.address,
          messageDate: message.date!.subtract(const Duration(seconds: 2)),
          allowRemoteBankFetch: false,
        );
      }
      final atHome = (await payments()).length;
      inbox.messages = [...buses, ...debits];
      await profiles.setActiveProfile(shop);
      await registerWithOldPayments(bank.id, '1000987658765');
      expect(await payments(), hasLength(8));

      await profiles.deleteProfile(shop);
      await profiles.setActiveProfile(left);
      await registerWithOldPayments(bank.id, '1000987658765');
      expect(await payments(), hasLength(8));
      expect(notifications.last, endsWith('8 payments added.'));
      await profiles.setActiveProfile(home);
      expect(await payments(), hasLength(atHome));
    });

    test('its number is free for the account that is left', () async {
      await freshPhone();
      final profiles = ProfileRepository();
      Future<int> add(String name) => profiles
          .saveProfile(Profile(name: name, createdAt: DateTime(2026, 11)));
      final gone = await add('Gone');
      final left = await add('Left');
      await profiles.setActiveProfile(gone);
      await addAccount(1, '1000123454321');
      await profiles.deleteProfile(gone);
      await profiles.setActiveProfile(left);
      final account = await addAccount(1, '4321');
      final whole = await AccountRegistrationService().completeAccount(
        account,
        wholeNumber: '1000123454321',
      );
      expect(whole?.accountNumber, '1000123454321');
    });

    screenTest('a bank taught there has one step left', (tester) async {
      await tester.runAsync(setUpDeleted);
      await openPage(
        tester,
        const TeachSenderPickerPage(),
        size: const Size(1080, 2340),
      );
      await settle(tester, shown: find.text('ONE STEP LEFT'));
      expect(find.text('TAUGHT BY YOU'), findsNothing);
    });
  });

  screenTest("the form says where an account is that can't be added",
      (tester) async {
    final bank = (await tester.runAsync(_setUp))!;
    await openPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRedesignAddAccountSheet(
              context,
              initialBankId: bank.id,
              initialBank: bank,
            ),
            child: const Text('New account'),
          ),
        ),
      ),
      size: const Size(1080, 2340),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New account'));
    await settle(tester, shown: find.byType(AccountField));
    final boxes = find.descendant(
      of: find.byType(AccountField),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(boxes.first).controller!.text, isEmpty);
    await tester.enterText(boxes.first, '1000123455678');
    await tester.enterText(boxes.last, 'Abebe Kebede');
    await settle(tester);
    await tester.tap(find.byType(AccountSheetButton));
    await settle(
      tester,
      shown: find.text('This account is in another profile on this phone.'),
    );
    expect(find.byType(AccountField), findsNWidgets(2));
    expect(await tester.runAsync(() => _accountsOf(_home)), [_account]);
  });
}
