import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/_redesign/widgets/account_sheet_parts.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/utils/sms_template_builder.dart';
import 'package:totals/widgets/inline_bank_selector.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';
import 'wait_until.dart';

const _shown = '1000****5678';
const _whole = '1000123455678';
const _fromSms = 'From your SMS. You can also type the full number.';
const _noNumber = "Your messages don't show the number. The last 4 digits are "
    'enough.';
const _exists = 'This account already exists';
const _completed = 'This account was already here. Now it has its full number.';
const _adding = 'Adding your payments…';
const _switch = 'Bring in old payments';

InboxSms _debit(
  int day, {
  String account = _shown,
  String greeting = 'Dear Abebe',
}) =>
    sms(
      'COOPayEBIRR',
      '$greeting, your account $account has been debited with ETB '
      '${100 + day}.50 on $day/11/2026. Balance: ETB ${9000 - day * 10}.15. '
      'Ref: FT26${300 + day}X9',
      DateTime(2026, 11, day, 9),
    );

/// A phone with the app's own patterns loaded. A screen that is the first to
/// read them would keep the next test waiting.
Future<void> _phone([List<InboxSms> messages = const []]) async {
  await freshPhone(messages);
  await SmsConfigService().getPatterns(allowRemoteFetch: false);
}

Future<Bank> _bank(int id) async =>
    (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == id);

/// Teaches a bank from the newest of [type].
Future<void> _teach(
  List<InboxSms> type, {
  int bankId = listedBankId,
  bool withNumber = true,
}) async {
  final day = type.first.date!.day;
  await teach(
    await _bank(bankId),
    type.first,
    {
      if (withNumber)
        SmsTemplateField.account:
            type.first.body.split('account ').last.split(' ').first,
      SmsTemplateField.amount: '${100 + day}.50',
      SmsTemplateField.balance: '${9000 - day * 10}.15',
      SmsTemplateField.reference: 'FT26${300 + day}X9',
    },
    isCredit: false,
    type: type,
  );
}

final Finder _form = find.byType(AccountField);
final Finder _number = find.descendant(
  of: _form.at(0),
  matching: find.byType(TextField),
);
final Finder _name = find.descendant(
  of: _form.at(1),
  matching: find.byType(TextField),
);
final Finder _button = find.byType(AccountSheetButton);

String _textIn(WidgetTester tester, Finder box) =>
    tester.widget<TextField>(box).controller!.text;

int? _bankOf(WidgetTester tester) => tester
    .widget<InlineBankSelector>(find.byType(InlineBankSelector))
    .selectedBankId;

class _Opened {
  bool? result;
}

/// Opens the form over a page, and waits until it can be used.
Future<_Opened> _open(
  WidgetTester tester, {
  Bank? bank,
  bool afterTeaching = false,
  String? suggestion,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  final opened = _Opened();
  await tester.pumpWidget(
    MultiProvider(
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider(
          create: (_) => ThemeProvider(initialThemeMode: ThemeMode.light),
        ),
        ChangeNotifierProvider(create: (_) => TransactionProvider()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  opened.result = await showRedesignAddAccountSheet(
                context,
                initialBankId: bank?.id,
                initialBank: bank,
                accountHolderNameSuggestion: suggestion,
                afterTeaching: afterTeaching,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await waitUntil(tester, () => _form.evaluate().isNotEmpty);
  return opened;
}

Future<void> _tapAdd(WidgetTester tester) async {
  await tester.ensureVisible(_button);
  await tester.pump();
  await tester.tap(_button);
}

/// Taps "Add Account" and waits until the account is there and its payments
/// are in.
Future<void> _add(
  WidgetTester tester,
  _Opened opened, {
  int bankId = listedBankId,
}) async {
  await _tapAdd(tester);
  await waitUntil(tester, () => opened.result != null, reason: 'Not added');
  expect(opened.result, isTrue);
  await waitUntil(
    tester,
    () => !PaymentsImportTracker.instance.isRunning(bankId),
    reason: 'The payments never came in',
  );
}

Future<List<Account>> _accounts(WidgetTester tester) async => [
      for (final account in (await tester
          .runAsync(() => AccountRepository().getAccounts()))!)
        if (account.bank == listedBankId) account,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_add_account_form_test'));

  testWidgets('after teaching it is filled in, and one tap adds the account '
      'with its payments', (tester) async {
    final type = [for (var day = 6; day >= 1; day--) _debit(day)];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type);
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop, afterTeaching: true);
    expect(_bankOf(tester), listedBankId);
    expect(find.text('Tap to change'), findsOneWidget);
    expect(_textIn(tester, _number), _shown);
    expect(find.text(_fromSms), findsOneWidget);
    expect(_textIn(tester, _name), 'Abebe');
    // The page under it has promised the payments: nothing to choose.
    expect(find.text(_switch), findsNothing);
    expect(find.byType(Switch), findsNothing);

    // Twice, as people do.
    await _tapAdd(tester);
    await tester.tap(_button, warnIfMissed: false);
    await _add(tester, opened);
    final account = (await _accounts(tester)).single;
    expect(account.accountNumber, _shown);
    expect(account.accountHolderName, 'Abebe');
    expect(await tester.runAsync(payments), hasLength(6));
    // The page under the form is still there. It says what comes in itself.
    expect(find.text('Open'), findsOneWidget);
    expect(find.text(_adding), findsNothing);
    await letGo(tester);
  });

  testWidgets('from Money, days later, it is filled in too, and a note says '
      'what happens', (tester) async {
    final type = [_debit(2), _debit(1)];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type);
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop, suggestion: 'Abebe / Hana');
    expect(_textIn(tester, _number), _shown);
    expect(_textIn(tester, _name), 'Abebe');
    expect(find.text(_switch), findsNothing);
    await _tapAdd(tester);
    await waitUntil(tester, () => find.text(_adding).evaluate().isNotEmpty);
    await waitUntil(tester, () => opened.result != null);
    expect(await _accounts(tester), hasLength(1));
    await waitUntil(
      tester,
      () => !PaymentsImportTracker.instance.isRunning(listedBankId),
    );
    await letGo(tester);
  });

  testWidgets('messages without a number: the last 4 digits are enough',
      (tester) async {
    final type = [
      for (var day = 3; day >= 1; day--)
        _debit(day, account: 'ending', greeting: 'Dear Customer'),
    ];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type, withNumber: false);
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop, afterTeaching: true);
    expect(_textIn(tester, _number), '');
    expect(find.text(_noNumber), findsOneWidget);
    expect(_textIn(tester, _name), '');
    expect(tester.widget<AccountSheetButton>(_button).onPressed, isNull);
    await tester.enterText(_number, '5678');
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump();
    await _add(tester, opened);
    final saved = (await tester.runAsync(payments))!;
    expect(saved, hasLength(3));
    expect({for (final payment in saved) payment.ownerAccountNumber}, {'5678'});
    await letGo(tester);
  });

  testWidgets('the full number of an account with stars completes it',
      (tester) async {
    final type = [_debit(2), _debit(1)];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type);
      await addAccount(listedBankId, _shown, holder: 'Abebe');
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop);
    // There is nothing new in the messages: a form as for any other bank.
    expect(_textIn(tester, _number), '');
    expect(find.text(_noNumber), findsNothing);
    expect(find.text(_switch), findsOneWidget);
    await tester.enterText(_number, _whole);
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump();
    await _add(tester, opened);
    expect(find.text(_completed), findsOneWidget);
    final account = (await _accounts(tester)).single;
    expect(account.accountNumber, _whole);
    expect(account.accountHolderName, 'Abebe Kebede');
    await letGo(tester);
  });

  testWidgets('an account that is there already: nothing typed is lost',
      (tester) async {
    final coop = await tester.runAsync(() async {
      await _phone();
      await _teach([_debit(1)]);
      await addAccount(listedBankId, _whole);
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop);
    await tester.enterText(_number, _whole);
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump();
    await _tapAdd(tester);
    await waitUntil(tester, () => find.text(_exists).evaluate().isNotEmpty);
    expect(_textIn(tester, _number), _whole);
    expect(_textIn(tester, _name), 'Abebe Kebede');
    expect(opened.result, isNull);

    // Going on typing takes the message away.
    await tester.enterText(_number, '1000987659911');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_exists), findsNothing);
    await _add(tester, opened);
    expect(await _accounts(tester), hasLength(2));
    await letGo(tester);
  });

  testWidgets('two accounts at one bank: the second one is filled in as well',
      (tester) async {
    final type = [
      for (var day = 6; day >= 1; day--)
        _debit(
          day,
          account: day.isEven ? _shown : '1000****9911',
          greeting: 'Dear Customer',
        ),
    ];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type);
      return _bank(listedBankId);
    });
    var opened = await _open(tester, bank: coop, afterTeaching: true);
    expect(_textIn(tester, _number), _shown);
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump();
    await _add(tester, opened);
    await letGo(tester);

    opened = await _open(tester, bank: coop);
    expect(_textIn(tester, _number), '1000****9911');
    expect(find.text(_fromSms), findsOneWidget);
    expect(_textIn(tester, _name), 'Abebe Kebede');
    await _add(tester, opened);
    final owners = [
      for (final payment in (await tester.runAsync(payments))!)
        payment.ownerAccountNumber,
    ]..sort();
    expect(owners, [
      for (var i = 0; i < 3; i++) _shown,
      for (var i = 0; i < 3; i++) '1000****9911',
    ]);
    await letGo(tester);
  });

  testWidgets('what is typed is compared with the SMS, without getting in the '
      'way', (tester) async {
    final type = [_debit(1)];
    final coop = await tester.runAsync(() async {
      await _phone(type);
      await _teach(type);
      return _bank(listedBankId);
    });
    final opened = await _open(tester, bank: coop, afterTeaching: true);
    const shows = 'Your SMS shows $_shown.';
    const different = '$shows This number is different.';
    const calls = 'Your bank calls you Abebe.';

    // Nobody is told off in the middle of a number.
    await tester.enterText(_number, '10001234');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(shows), findsOneWidget);
    await tester.enterText(_number, _whole);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(shows), findsOneWidget);
    await tester.enterText(_number, '1000123455679');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(shows), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(different), findsOneWidget);
    // It can be a second account.
    expect(tester.widget<AccountSheetButton>(_button).onPressed, isNotNull);

    for (final (name, isKnown) in const [
      ('Abebe Kebede', true),
      ('አበበ ከበደ', false),
      ('Ato Abebe Kebede', false),
      ('abebe', true),
    ]) {
      await tester.enterText(_name, name);
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text(calls),
        isKnown ? findsNothing : findsOneWidget,
        reason: name,
      );
    }

    // The digits that the SMS shows, typed without the stars, are that number.
    await tester.enterText(_number, '10005678');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(shows), findsOneWidget);
    await _add(tester, opened);
    expect((await _accounts(tester)).single.accountNumber, _shown);
    await letGo(tester);
  });

  testWidgets('a wallet by phone number: 09… is the number in the SMS',
      (tester) async {
    late Bank wallet;
    await tester.runAsync(() async {
      final type = [
        for (var day = 3; day >= 1; day--)
          sms(
            'LAKEPAY',
            'Dear Customer, your account 251911223344 has been debited with '
            'ETB ${300 + day}.00. Balance: ETB ${5000 - day}.00.',
            DateTime(2026, 11, day, 9),
          ),
      ];
      await _phone(type);
      wallet = await CustomPatternService.instance
          .newCustomBank(name: 'Lake Pay', address: 'LAKEPAY');
      await teach(
        wallet,
        type.first,
        {
          SmsTemplateField.account: '251911223344',
          SmsTemplateField.amount: '303.00',
          SmsTemplateField.balance: '4997.00',
        },
        isCredit: false,
        type: type,
        source: sourceOf(type),
      );
    });
    final opened = await _open(tester, bank: wallet, afterTeaching: true);
    expect(_textIn(tester, _number), '251911223344');
    // It is the full number already.
    expect(find.text('From your SMS.'), findsOneWidget);
    await tester.enterText(_number, '0911223344');
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your SMS shows 251911223344.'), findsOneWidget);
    await _add(tester, opened, bankId: wallet.id);
    final saved = (await tester.runAsync(payments))!;
    expect(saved, hasLength(3));
    expect(
      {for (final payment in saved) payment.ownerAccountNumber},
      {'0911223344'},
    );
    await letGo(tester);
  });

  testWidgets('without teaching it is as it was: two empty boxes and the '
      'switch, in plain words', (tester) async {
    await tester.runAsync(() => _phone([_debit(1)]));
    final opened = await _open(tester);
    expect(_textIn(tester, _number), '');
    expect(_textIn(tester, _name), '');
    expect(find.text(_switch), findsOneWidget);
    expect(find.text('From the SMS already on this phone'), findsOneWidget);
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      expect(
        text.data?.toLowerCase() ?? '',
        isNot(matches('sync|pars|import|pattern')),
      );
    }
    final bankId = _bankOf(tester)!;
    await tester.enterText(_number, '01320456789100');
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await _tapAdd(tester);
    await waitUntil(tester, () => opened.result != null);
    expect(find.text('Account added successfully'), findsOneWidget);
    expect(
      await tester.runAsync(
        () => AccountHistoryChoice.startOf(
          bankId: bankId,
          accountNumber: '01320456789100',
        ),
      ),
      isNotNull,
    );
    await letGo(tester);
  });

  testWidgets('teaching a bank from the form fills it in, and what was typed '
      'before stays', (tester) async {
    final type = [_debit(2), _debit(1)];
    await tester.runAsync(() => _phone(type));
    await _open(tester);
    await tester.enterText(_name, 'Abebe Kebede');
    await tester.pump(const Duration(seconds: 1));

    Future<void> teachAndComeBack(int? bankId) async {
      final link =
          find.text('Bank not supported? Teach Totals to read its SMS');
      await tester.ensureVisible(link);
      await tester.pump();
      await tester.tap(link);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() => _teach(type));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(bankId);
      await tester.pump(const Duration(milliseconds: 400));
    }

    await teachAndComeBack(listedBankId);
    await waitUntil(tester, () => _textIn(tester, _number) == _shown);
    expect(_bankOf(tester), listedBankId);
    expect(_textIn(tester, _name), 'Abebe Kebede');
    expect(find.text(_switch), findsNothing);

    // Another bank: its form is not about these messages.
    tester
        .widget<InlineBankSelector>(find.byType(InlineBankSelector))
        .onChanged(1);
    await waitUntil(tester, () => find.text(_switch).evaluate().isNotEmpty);
    expect(_textIn(tester, _number), '');
    expect(_textIn(tester, _name), 'Abebe Kebede');
    tester
        .widget<InlineBankSelector>(find.byType(InlineBankSelector))
        .onChanged(listedBankId);
    await waitUntil(tester, () => _textIn(tester, _number) == _shown);
    await tester.enterText(_number, _whole);
    await tester.pump(const Duration(seconds: 1));
    tester
        .widget<InlineBankSelector>(find.byType(InlineBankSelector))
        .onChanged(1);
    await waitUntil(tester, () => find.text(_switch).evaluate().isNotEmpty);
    expect(_textIn(tester, _number), _whole);
    await letGo(tester);
  });

  testWidgets('a bank the user named is always in the list, also the second '
      'one with a name in Amharic', (tester) async {
    late Bank second;
    await tester.runAsync(() async {
      await _phone();
      final service = CustomPatternService.instance;
      for (final (name, address) in const [
        ('አባይ ባንክ', 'ABAYBK'),
        ('ኦሞ ባንክ', 'OMOBANK'),
        ('Dashen', 'DB SuperApp'),
      ]) {
        final type = [
          sms(
            address,
            'Dear Customer, your account 1000****5678 has been debited with '
            'ETB 150.50 today.',
            DateTime(2026, 11, 2),
          ),
        ];
        final bank = await service.newCustomBank(name: name, address: address);
        if (address == 'OMOBANK') second = bank;
        await teach(
          bank,
          type.first,
          {
            SmsTemplateField.account: '1000****5678',
            SmsTemplateField.amount: '150.50',
          },
          isCredit: false,
          type: type,
          source: sourceOf(type),
        );
      }
    });
    await _open(tester, bank: second, afterTeaching: true);
    expect(_bankOf(tester), second.id);
    expect(find.text('ኦሞ ባንክ'), findsOneWidget);
    expect(_textIn(tester, _number), '1000****5678');
    final names = [
      for (final option in tester
          .widget<InlineBankSelector>(find.byType(InlineBankSelector))
          .options)
        if (option.isSupported) option.bank.name,
    ];
    expect(
      names,
      containsAll(['አባይ ባንክ', 'ኦሞ ባንክ', 'Dashen', 'Dashen Bank']),
    );
    await letGo(tester);
  });
}
