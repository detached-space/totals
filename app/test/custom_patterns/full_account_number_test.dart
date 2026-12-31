import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:totals/_redesign/screens/redesign_shell.dart';
import 'package:totals/_redesign/screens/shared_expenses_page.dart';
import 'package:totals/_redesign/widgets/account_sheet_parts.dart';
import 'package:totals/_redesign/widgets/full_account_number_sheet.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/shared_expense_group.dart';
import 'package:totals/models/summary_models.dart';
import 'package:totals/models/user_account.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/user_account_repository.dart';
import 'package:totals/screens/account_share_qr_page.dart';
import 'package:totals/screens/accounts_page.dart';
import 'package:totals/utils/account_share_payload.dart';
import 'package:totals/utils/payment_address.dart';
import 'package:totals/widgets/account_share_qr_code.dart';

import 'made_up_inbox.dart';
import 'wait_until.dart';

const _shown = '5107******011';
const _whole = '5107123456011';
const _question = 'Type your full account number to share it.';

final Finder _sheet = find.text(_question);
final Finder _box = find.descendant(
  of: find.byType(AccountField),
  matching: find.byType(TextField),
);

Future<void> _show(WidgetTester tester, Widget page) async {
  // Wide, since the letters of tests are.
  tester.view.physicalSize = const Size(1800, 3400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider(
          create: (_) => ThemeProvider(initialThemeMode: ThemeMode.light),
        ),
        ChangeNotifierProvider(create: (_) => TransactionProvider()),
      ],
      child: MaterialApp(home: Scaffold(body: page)),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

/// Taps [what], and waits for the sheet that slides in.
Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// Types [number] in the sheet and taps Save.
Future<void> _type(WidgetTester tester, String number) async {
  await tester.enterText(_box, number);
  await tester.pump();
  await tester.tap(find.byType(AccountSheetButton));
  await tester.pump();
}

/// The numbers in the QR code on screen.
List<String>? _inQrCode(WidgetTester tester) {
  final code = find.byType(AccountShareQrCode);
  if (code.evaluate().isEmpty) return null;
  final data = tester.widget<AccountShareQrCode>(code).data;
  expect(data, isNot(contains('*')));
  return [
    for (final entry in AccountSharePayload.decode(data)!.accounts)
      entry.accountNumber,
  ];
}

Future<List<String>> _accountNumbers(WidgetTester tester) async => [
      for (final account in (await tester
          .runAsync(() => AccountRepository().getAccounts()))!)
        if (account.bank != CashConstants.bankId) account.accountNumber,
    ];

AccountSummary _summary(int bankId, String number) => AccountSummary(
      bankId: bankId,
      accountNumber: number,
      accountHolderName: 'Abebe Kebede',
      totalTransactions: 0,
      totalCredit: 0,
      totalDebit: 0,
      settledBalance: 0,
      balance: 0,
      pendingCredit: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_full_account_number_test'));

  late List<String> copied;
  setUp(() {
    copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  });

  testWidgets('one box and Save: the account gets its number, and a slip is '
      'caught', (tester) async {
    await tester.runAsync(() async {
      await freshPhone();
      await addAccount(4, _shown);
    });
    String? answer = 'nothing yet';
    Future<void> ask({bool canDoWithout = false}) async {
      await _show(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await fullAccountNumber(
              context,
              bankId: 4,
              accountNumber: _shown,
              canDoWithout: canDoWithout,
            ),
            child: const Text('Share'),
          ),
        ),
      );
      answer = 'nothing yet';
      await _tap(tester, find.text('Share'));
      expect(_sheet, findsOneWidget);
    }

    await ask();
    expect(find.text('Dashen Bank'), findsOneWidget);
    expect(find.text(_shown), findsOneWidget);
    expect(find.text('Go on without it'), findsNothing);
    const another = "This number doesn't fit $_shown. Please check it.";
    const notWhole = 'Type all the digits, also the hidden ones.';
    for (final (typed, error) in const [
      ('5107123456012', another),
      ('1000123456011', another),
      ('5107011', notWhole),
      (_shown, notWhole),
    ]) {
      await _type(tester, typed);
      await waitUntil(tester, () => find.text(error).evaluate().isNotEmpty,
          reason: typed);
      expect(_sheet, findsOneWidget);
    }
    // Typing on takes the message away.
    await tester.enterText(_box, '5107');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(notWhole), findsNothing);
    expect(await _accountNumbers(tester), [_shown]);

    // Closed: nothing is shared.
    await tester.tapAt(const Offset(200, 40));
    await waitUntil(tester, () => answer == null);
    await letGo(tester);

    await ask(canDoWithout: true);
    await tester.tap(find.text('Go on without it'));
    await waitUntil(tester, () => answer == _shown);
    await letGo(tester);

    await ask();
    await _type(tester, _whole);
    await waitUntil(tester, () => answer == _whole);
    expect(await _accountNumbers(tester), [_whole]);
    await letGo(tester);
  });

  testWidgets('an account number of four digits is whole when the user says so',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone();
      await addAccount(4, '6011');
    });
    String? answer;
    await _show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answer = await fullAccountNumber(
            context,
            bankId: 4,
            accountNumber: '6011',
          ),
          child: const Text('Share'),
        ),
      ),
    );
    await _tap(tester, find.text('Share'));
    await _type(tester, '5107123456012');
    await waitUntil(
      tester,
      () => find
          .text("This number doesn't end in 6011. Please check it.")
          .evaluate()
          .isNotEmpty,
    );
    await _type(tester, '6011');
    await waitUntil(tester, () => answer == '6011');
    await letGo(tester);
  });

  testWidgets('the QR page leaves an account with stars out, until its number '
      'is typed', (tester) async {
    await tester.runAsync(() async {
      await freshPhone();
      await addAccount(1, '1000123455678');
      await addAccount(4, _shown);
    });
    await _show(tester, const AccountShareQrPage());
    await waitUntil(tester, () => _inQrCode(tester) != null);
    expect(_inQrCode(tester), ['1000123455678']);

    final starred = find.textContaining(_shown);
    expect(starred, findsOneWidget);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(_inQrCode(tester), ['1000123455678']);

    await _tap(tester, starred);
    expect(_sheet, findsOneWidget);
    await _type(tester, _whole);
    await waitUntil(tester, () => _inQrCode(tester)!.length == 2);
    expect(_inQrCode(tester), containsAll(['1000123455678', _whole]));
    expect(find.textContaining(_shown), findsNothing);
    await letGo(tester);
  });

  testWidgets('the Account Hub does the same', (tester) async {
    late List<Account> accounts;
    await tester.runAsync(() async {
      await freshPhone();
      await addAccount(4, _shown);
      accounts = [
        for (final account in await AccountRepository().getAccounts())
          if (account.bank != CashConstants.bankId) account,
      ];
    });
    final asked = <String>[];
    await _show(
      tester,
      accountHubSheet(
        quickAccessAccounts: const [],
        userAccounts: accounts,
        banksById: {
          for (final bank in AllBanksFromAssets.getAllBanks()) bank.id: bank,
        },
        onCopyUserAccount: (account) => asked.add(account.accountNumber),
      ),
    );
    await tester.tap(find.text('Mine'));
    await tester.pumpAndSettle();
    expect(_inQrCode(tester), isNull);
    expect(
      find.text('Your QR code needs your full account number.'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Type the full number of $_shown to add it.'));
    await _type(tester, _whole);
    await waitUntil(tester, () => _inQrCode(tester) != null);
    expect(_inQrCode(tester), [_whole]);
    expect(find.textContaining('to add it.'), findsNothing);
    // What is copied is the account as it is now.
    await tester.tap(find.byIcon(Icons.content_copy_rounded).last);
    expect(asked, [_whole]);
    await letGo(tester);
  });

  testWidgets('a pay-to account in Shared is asked for before it is chosen',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone();
      await addAccount(4, _shown);
    });
    final accounts = [_summary(1, '1000123455678'), _summary(4, _shown)];
    var selected = paymentAddressOf(accounts.first);
    await _show(
      tester,
      StatefulBuilder(
        builder: (context, setState) => paymentAddressSelector(
          accounts: accounts,
          selected: selected,
          onChanged: (address) => setState(() => selected = address),
        ),
      ),
    );
    await _tap(tester, find.text('Dashen'));
    expect(_sheet, findsOneWidget);
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(selected.accountNumber, '1000123455678');

    await _tap(tester, find.text('Dashen'));
    await _type(tester, _whole);
    await waitUntil(tester, () => selected.bankId == 4);
    expect(selected.accountNumber, _whole);
    expect(selected.accountHolderName, 'Abebe Kebede');

    // From now on it is an account like the others.
    await _tap(tester, find.text('CBE'));
    expect(selected.bankId, 1);
    await _tap(tester, find.text('Dashen'));
    expect(_sheet, findsNothing);
    expect(selected.accountNumber, _whole);
    await letGo(tester);
  });

  test('friends never get a number with hidden digits', () async {
    await freshPhone();
    final cash = _summary(CashConstants.bankId, 'CASH');
    final cbe = _summary(1, '1000123455678');
    final starred = _summary(4, _shown);
    final short = _summary(4, '6011');
    int chosen(List<AccountSummary> accounts, {SharedPaymentAddress? last}) =>
        defaultPaymentAddress(accounts, last: last).bankId;

    expect(chosen([starred, cbe, cash]), 1);
    expect(chosen([starred, short, cash]), CashConstants.bankId);
    expect(chosen([starred]), CashConstants.bankId);
    // The one chosen last, also when it got its whole number since. Cash only
    // while there's nothing better.
    final dashen = _summary(4, _whole);
    expect(chosen([cbe, dashen], last: paymentAddressOf(short)), 4);
    expect(chosen([cbe, dashen], last: paymentAddressOf(cash)), 1);
    expect(paymentAddressOf(starred).isValid, isFalse);
    expect(paymentAddressOf(dashen).isValid, isTrue);
    expect(paymentAddressOf(cash).isValid, isTrue);

    const payload = AccountSharePayload(
      name: 'Abebe Kebede',
      accounts: [
        AccountShareEntry(bankId: 4, accountNumber: _shown),
        AccountShareEntry(bankId: 1, accountNumber: '1000123455678'),
      ],
    );
    final code = AccountSharePayload.encode(payload);
    expect(code, isNot(contains('*')));
    expect(AccountSharePayload.decode(code)!.accounts, hasLength(1));
  });

  testWidgets('an account kept for a friend is not copied with stars in it',
      (tester) async {
    await tester.runAsync(() async {
      await freshPhone();
      for (final number in ['1000****5678', '1000987654321']) {
        await UserAccountRepository().saveUserAccount(
          UserAccount(
            accountNumber: number,
            bankId: 1,
            accountHolderName: 'Hana',
            createdAt: '2026-11-0${number.length % 9 + 1}',
          ),
        );
      }
    });
    await _show(tester, const AccountsPage());
    await waitUntil(
      tester,
      () => find.text('1000****5678').evaluate().isNotEmpty,
    );
    final copy = find.byIcon(Icons.copy_outlined);
    expect(copy, findsNWidgets(2));
    for (final button in [copy.at(0), copy.at(1)]) {
      await tester.tap(button);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(copied, ['1000987654321']);
    await letGo(tester);
  });
}
