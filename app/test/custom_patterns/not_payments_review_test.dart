import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

import 'listed_bank.dart';

const _reminder = 'Dear Customer, your loan payment of ETB 1,250.40 is due '
    'TODAY. Your available balance is ETB 20.00. Please deposit on time.';

/// Lets a page's database work finish. It runs outside the test's fake
/// clock, so real time has to pass: waits until [shown] is on screen and
/// [gone] isn't, for a while at most.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_not_payments_review_test',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    await seedListedBank();
  });

  testWidgets(
      'Failed Parsings says when messages are hidden as not payments, and '
      'leads to where "Ask me again" brings them back', (tester) async {
    // "No" on a notification, as far as the app's memory goes.
    await tester.runAsync(
      () => CustomPatternService.instance.ignoreMessage(
        bankId: listedBankId,
        address: 'COOPayEBIRR',
        body: _reminder,
      ),
    );

    final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
    addTearDown(theme.dispose);
    tester.view.physicalSize = const Size(1080, 3600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: const MaterialApp(home: FailedParsesPage()),
      ),
    );

    // Nothing failed, but the page doesn't pretend nothing is kept from it.
    final hidden = find.text('1 type of message is hidden as not a payment');
    await _settle(tester, shown: hidden);
    expect(hidden, findsOneWidget, reason: 'On screen: ${_onScreen(tester)}');
    expect(find.text('No payments are waiting here.'), findsOneWidget);

    // Review opens what the user taught, where it's listed under its bank.
    await tester.tap(find.text('Review'));
    final section = find.text('NOT PAYMENTS');
    await _settle(tester, shown: section);
    expect(section, findsOneWidget, reason: 'On screen: ${_onScreen(tester)}');
    expect(find.text('Cooperative Bank of Oromia'), findsOneWidget);
    expect(
      // Its words, without the numbers.
      find.textContaining('your loan payment of ETB … is due'),
      findsOneWidget,
    );
    expect(find.textContaining('1,250.40'), findsNothing);

    // Ask me again takes it off the list, and out of Totals' memory.
    await tester.tap(find.text('Ask me again'));
    await _settle(tester, gone: section);
    expect(section, findsNothing, reason: 'On screen: ${_onScreen(tester)}');
    final left = await tester.runAsync(
      () => CustomPatternService.instance.ignoredKinds(),
    );
    expect(left!.isEmpty, isTrue);

    // Back on Failed Parsings, there's nothing hidden to mention.
    await tester.pageBack();
    await _settle(tester, gone: hidden);
    expect(hidden, findsNothing, reason: 'On screen: ${_onScreen(tester)}');
    expect(find.text('No payments are waiting here.'), findsOneWidget);
  });
}
