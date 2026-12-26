import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/screens/custom_patterns/which_bank_sheet.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/sms_inbox.dart';

import 'made_up_inbox.dart';
import 'teach_screens.dart';

/// Opens the sheet for a message from [address], and answers with what it
/// pops with once it's closed.
Future<ValueNotifier<Object?>> _open(
  WidgetTester tester,
  String address, {
  List<InboxSms> messages = const [],
  String? language,
}) async {
  await tester.runAsync(freshPhone);
  final answer = ValueNotifier<Object?>('still open');
  await openPage(
    tester,
    Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => answer.value = await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) =>
                  WhichBankSheet(address: address, messages: messages),
            ),
            child: const Text('Which?'),
          ),
        ),
      ),
    ),
    size: const Size(1080, 6000),
    language: language,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Which?'));
  return answer;
}

final Finder _box = find.byType(TextField);

/// The names in the list, from top to bottom.
List<String> _banks(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_which_bank_sheet_test'));

  screenTest('one tap on a bank is the answer', (tester) async {
    final answer = await _open(tester, 'DB SuperApp');
    await settle(tester, shown: find.text('Abay Bank'));
    expect(find.text('Which bank is “DB SuperApp”?'), findsOneWidget);
    expect(
      find.text('Its payments will be saved under the bank you pick.'),
      findsOneWidget,
    );
    // Full names, in order: "Aba" would be Amhara Bank.
    final names = _banks(tester);
    expect(names.take(5), [
      'Abay Bank',
      'Addis International Bank',
      'Ahadu Bank',
      'Amhara Bank',
      'Apollo',
    ]);
    expect(names, [...names]..sort((a, b) => a.compareTo(b)));
    // The same bank isn't there twice.
    expect(names.where((name) => name.startsWith('M')), ['M Pesa']);
    expect(find.text('Continue'), findsNothing);

    await tester.tap(find.text('Dashen Bank'));
    await tester.tap(find.text('Berhan Bank'), warnIfMissed: false);
    await settle(tester, gone: find.byType(WhichBankSheet));
    expect((answer.value! as Bank).id, 4);
  });

  screenTest('the tap that opened it counts for nothing here', (tester) async {
    await _open(tester, 'DB SuperApp');
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final bank = find.text('Dashen Bank');
      if (bank.evaluate().isNotEmpty) {
        await tester.tap(bank, warnIfMissed: false);
      }
    }
    await settle(tester, shown: find.text('Dashen Bank'));
    expect(find.byType(WhichBankSheet), findsOneWidget);
  });

  screenTest("a bank comes first only when its name is in the sender's",
      (tester) async {
    await _open(tester, 'Zemen Gebeya');
    await settle(tester, shown: find.text('Abay Bank'));
    expect(_banks(tester).take(2), ['Zemen Bank', 'Abay Bank']);
    expect(find.textContaining('Best match'), findsNothing);
  });

  screenTest('or in its messages', (tester) async {
    await _open(
      tester,
      'DB SuperApp',
      messages: [
        sms(
          'DB SuperApp',
          'Dear Abebe, you have transferred ETB 120.00 from your account '
              '5107******011 to Commercial Bank of Ethiopia customer Hana '
              'Girma. Thank you for using Dashen Super app',
          DateTime(2026, 11, 4),
        ),
      ],
    );
    await settle(tester, shown: find.text('Abay Bank'));
    expect(_banks(tester).take(2), ['Dashen Bank', 'Abay Bank']);
  });

  screenTest('naming it fits over the keyboard with the largest text',
      (tester) async {
    await _open(tester, 'DB SuperApp');
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.tap(find.text("My bank isn't in the list"));
    await settle(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 620);
    await tester.enterText(find.byType(TextField), 'dashen');
    await settle(tester);
    final other = find.text("No, it's another bank");
    await tester.drag(
      find.descendant(
        of: find.byType(WhichBankSheet),
        matching: find.byType(CustomScrollView),
      ),
      const Offset(0, -900),
    );
    await settle(tester);
    expect(tester.getRect(other).bottom, lessThanOrEqualTo(800 - 310));
  });

  screenTest('the search knows English and Amharic names', (tester) async {
    final answer = await _open(tester, 'DB SuperApp');
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.enterText(_box, 'ዳሽን');
    await settle(tester);
    expect(_banks(tester), ['Dashen Bank']);
    await tester.enterText(_box, 'አባይ');
    await settle(tester);
    expect(_banks(tester), ['Abay Bank']);
    await tester.enterText(_box, 'no such bank');
    await settle(tester);
    expect(find.text('No banks match your search.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear'));
    await settle(tester);
    expect(_banks(tester).first, 'Abay Bank');
    await tester.enterText(_box, 'dash');
    await settle(tester);
    await tester.tap(find.text('Dashen Bank'));
    await settle(tester, gone: find.byType(WhichBankSheet));
    expect((answer.value! as Bank).id, 4);
  });

  screenTest('in Amharic the list has and finds the Amharic names',
      (tester) async {
    await _open(tester, 'DB SuperApp', language: 'am');
    await settle(tester, shown: find.text('ዓባይ ባንክ'));
    await tester.enterText(_box, 'ጸሀይ');
    await settle(tester);
    expect(_banks(tester), ['ፀሐይ ባንክ']);
    await tester.enterText(_box, 'dash');
    await settle(tester);
    expect(_banks(tester), ['ዳሽን ባንክ']);
  });

  screenTest("a bank that isn't listed gets a name", (tester) async {
    final answer = await _open(tester, 'DB SuperApp');
    await settle(tester, shown: find.text('Abay Bank'));
    final notListed = find.text("My bank isn't in the list");
    await tester.tap(notListed);
    // The second of two taps lands on "Continue", which is there now.
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(tester.getCenter(bigButton('Continue')));
    await settle(tester);
    expect(find.byType(WhichBankSheet), findsOneWidget);
    expect(find.text('Search banks'), findsNothing);
    expect(tester.widget<TextField>(_box).controller!.text, 'DB SuperApp');

    // Back to the list, and not out of the sheet.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Abay Bank'), findsOneWidget);
    await tester.tap(notListed);
    await settle(tester);

    await tester.enterText(_box, 'ኦሞ ባንክ');
    await settle(tester);
    await tester.tap(bigButton('Continue'));
    await settle(tester, gone: find.byType(WhichBankSheet));
    final bank = answer.value! as Bank;
    expect(bank.name, 'ኦሞ ባንክ');
    expect(CustomPatternConstants.isCustomBankId(bank.id), isTrue);
  });

  screenTest('a number is no name for a bank', (tester) async {
    await _open(tester, '8397');
    await settle(tester, shown: find.text('Which bank is “8397”?'));
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.tap(find.text("My bank isn't in the list"));
    await settle(tester);
    expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
    expect(
      tester.widget<ElevatedButton>(bigButton('Continue')).onPressed,
      isNull,
    );
  });

  screenTest('what was looked for in vain is the name', (tester) async {
    await _open(tester, '8397');
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.enterText(_box, 'Omo Microfinance');
    await settle(tester);
    await tester.tap(find.text("My bank isn't in the list"));
    await settle(tester);
    expect(
      tester.widget<TextField>(_box).controller!.text,
      'Omo Microfinance',
    );
  });

  screenTest('a name that is already in the list', (tester) async {
    final answer = await _open(tester, 'DB SuperApp');
    await settle(tester, shown: find.text('Abay Bank'));
    await tester.tap(find.text("My bank isn't in the list"));
    await settle(tester);
    await tester.enterText(_box, 'dashen');
    await settle(tester);
    expect(find.text('Dashen Bank is in the list. Use it?'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);

    // Another bank with that name is possible all the same.
    await tester.tap(find.text("No, it's another bank"));
    await settle(tester);
    expect(find.textContaining('is in the list'), findsNothing);
    expect(bigButton('Continue'), findsOneWidget);

    await tester.enterText(_box, 'ዳሽን ባንክ');
    await settle(tester);
    await tester.tap(bigButton('Use Dashen Bank'));
    await settle(tester, gone: find.byType(WhichBankSheet));
    expect((answer.value! as Bank).id, 4);
  });
}
