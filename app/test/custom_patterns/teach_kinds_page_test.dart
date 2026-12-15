import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/_redesign/screens/custom_patterns/teach_kinds_page.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

import 'listed_bank.dart';

String _payment(String amount, String balance) =>
    'Dear Customer your Account ****5157 has been Credited with ETB $amount. '
    'Your Current Balance is ETB $balance.';

String _reminder(String amount, String balance) =>
    'Dear Customer, your loan payment of ETB $amount is due TODAY. Your '
    'available balance is ETB $balance. Please deposit on time.';

/// The same reminder, worded differently enough to need its own answer
/// (about 70% like [_reminder]), yet sorted into the same type.
String _earlyReminder(String amount, String balance) =>
    'Dear Customer, your loan payment of ETB $amount is due in 3 days. Your '
    'available balance is ETB $balance. Please deposit on time to avoid the '
    'daily penalty fee of 0.5% on what you owe.';

final _bodies = [
  _payment('10.00', '60.00'),
  _reminder('1,250.40', '20.00'),
  _payment('50.00', '50.00'),
  _reminder('310.00', '5.50'),
  _payment('7.25', '0.00'),
];

TeachSource _source([List<String>? bodies]) {
  final messages = [
    for (final body in bodies ?? _bodies)
      InboxSms(address: 'COOPayEBIRR', body: body),
  ];
  return TeachSource(
    key: 'bank:14',
    bank: null,
    address: 'COOPayEBIRR',
    messages: messages,
    transactionLikeCount: messages.length,
    patternCount: 0,
  );
}

/// Lets the page's database work finish. It runs outside the test's fake
/// clock, so real time has to pass, and how much depends on the machine:
/// waits until [shown] is on screen and [gone] isn't, for a while at most.
Future<void> _settle(WidgetTester tester, {Finder? shown, Finder? gone}) async {
  final watch = Stopwatch()..start();
  for (var round = 0;; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    final ready = (shown == null || shown.evaluate().isNotEmpty) &&
        (gone == null || gone.evaluate().isEmpty);
    if (round >= 5 && ready) break;
    if (watch.elapsed > const Duration(seconds: 15)) break;
  }
  await tester.pumpAndSettle();
}

/// What's on screen, for a failure to say.
String _onScreen(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        text.data,
    ].join(' | ');

Future<void> _open(
  WidgetTester tester,
  Bank bank, {
  Key? key,
  List<String>? bodies,
}) async {
  final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
  addTearDown(theme.dispose);
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeProvider>.value(
      value: theme,
      child: MaterialApp(
        key: key,
        home: TeachKindsPage(source: _source(bodies), bank: bank),
      ),
    ),
  );
  final types = find.textContaining('OF MESSAGE');
  await _settle(tester, shown: types);
  expect(types, findsOneWidget, reason: 'On screen: ${_onScreen(tester)}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Bank coop;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_teach_kinds_page_test',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    coop = await seedListedBank();
  });

  testWidgets(
      '"not a payment" moves a type to Not payments, for good, until '
      '"ask me again"', (tester) async {
    await _open(tester, coop);
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);

    // The reminders: "It's not a payment or transfer".
    await tester.tap(find.textContaining('loan payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("It's not a payment or transfer"));
    await _settle(tester, shown: find.textContaining('Not payments'));

    expect(
      find.text("Got it. Totals won't ask about messages like this again."),
      findsOneWidget,
    );
    expect(find.text('1 TYPE OF MESSAGE'), findsOneWidget);
    expect(find.text('Not payments · 1 type'), findsOneWidget);
    expect(find.textContaining('loan payment'), findsNothing,
        reason: 'folded away until opened');

    // Still there after leaving and coming back.
    await _open(tester, coop, key: const ValueKey('again'));
    expect(find.text('1 TYPE OF MESSAGE'), findsOneWidget);
    expect(find.text('Not payments · 1 type'), findsOneWidget);

    // Changed my mind.
    await tester.tap(find.text('Not payments · 1 type'));
    await tester.pumpAndSettle();
    expect(find.textContaining('loan payment'), findsOneWidget);
    await tester.tap(find.text('Ask me again'));
    await _settle(tester, gone: find.textContaining('Not payments'));
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);
    expect(find.textContaining('Not payments'), findsNothing);
    expect(
      (await tester.runAsync(() => CustomPatternService.instance.ignoredKinds()))!
          .isEmpty,
      isTrue,
    );
  });

  testWidgets(
      'a type with two wordings: answering for one still asks about the '
      'other', (tester) async {
    final bodies = [
      _payment('10.00', '60.00'),
      _reminder('1,250.40', '20.00'),
      _payment('50.00', '50.00'),
      _earlyReminder('310.00', '5.50'),
      _payment('7.25', '0.00'),
      _earlyReminder('99.00', '1.00'),
    ];
    await _open(tester, coop, bodies: bodies);
    // Both wordings were sorted into one type.
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);
    expect(find.text('3 messages'), findsNWidgets(2));

    await tester.tap(find.textContaining('is due TODAY'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("It's not a payment or transfer"));
    await _settle(tester, shown: find.text('Not payments · 1 type'));

    // Only the wording the user saw is taken out; the other is still asked.
    expect(find.text('Not payments · 1 type'), findsOneWidget);
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);
    expect(find.textContaining('is due TODAY'), findsNothing);
    expect(find.textContaining('is due in'), findsOneWidget);
    expect(find.text('2 messages'), findsOneWidget);

    await tester.tap(find.textContaining('is due in'));
    await tester.pumpAndSettle();
    // The teach page opened on that other wording.
    expect(find.text('days'), findsOneWidget);
    await tester.tap(find.text("It's not a payment or transfer"));
    await _settle(tester, shown: find.text('Not payments · 2 types'));
    expect(find.text('1 TYPE OF MESSAGE'), findsOneWidget);
    expect(find.text('Not payments · 2 types'), findsOneWidget);

    // Each answer is taken back on its own.
    await tester.tap(find.text('Not payments · 2 types'));
    await tester.pumpAndSettle();
    expect(find.text('Ask me again'), findsNWidgets(2));
    await tester.tap(find.text('Ask me again').first);
    await _settle(tester, shown: find.text('Not payments · 1 type'));
    expect(find.text('Not payments · 1 type'), findsOneWidget);
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);
    await tester.tap(find.text('Ask me again'));
    await _settle(tester, gone: find.textContaining('Not payments'));
    expect(find.textContaining('Not payments'), findsNothing);
  });

  testWidgets('"Undo" on the note takes it back right away', (tester) async {
    await _open(tester, coop);
    await tester.tap(find.textContaining('loan payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("It's not a payment or transfer"));
    await _settle(tester, shown: find.textContaining('Not payments'));
    expect(find.text('Not payments · 1 type'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await _settle(tester, gone: find.textContaining('Not payments'));
    expect(find.text('2 TYPES OF MESSAGES'), findsOneWidget);
    expect(find.textContaining('Not payments'), findsNothing);
  });
}
