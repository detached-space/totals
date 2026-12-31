import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/_redesign/screens/money/money_page.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

import 'listed_bank.dart';

const _teachLink = 'Bank not supported? Teach Totals to read its SMS';

/// Opens Add Account, for [bankId] or for no bank in particular, and says
/// whether it offers to teach Totals a bank.
Future<bool> _offersTeaching(WidgetTester tester, {int? bankId}) async {
  final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
  addTearDown(theme.dispose);
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      // A new app each time, so the sheet before this one is gone.
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
        ChangeNotifierProvider(create: (_) => TransactionProvider()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showRedesignAddAccountSheet(
                context,
                initialBankId: bankId,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));

  // The sheet reads the banks and patterns from the database. That runs
  // outside the test's fake clock, so real time has to pass: wait until its
  // form is on screen, for a while at most.
  final form = find.text('Account Number');
  final watch = Stopwatch()..start();
  while (form.evaluate().isEmpty &&
      watch.elapsed < const Duration(seconds: 15)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  expect(form, findsOneWidget, reason: 'Add Account did not open');
  return find.text(_teachLink).evaluate().isNotEmpty;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_add_account_teach_link_test',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    // The sheet reads its provider, which won't start without this.
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    await seedListedBank();
  });

  testWidgets(
      'Add Account offers to teach a bank, but not on the sheet of a bank '
      'Totals already reads', (tester) async {
    // No bank in particular: the user's bank may not be in the list.
    expect(await _offersTeaching(tester), isTrue);
    // CBE has built-in patterns.
    expect(await _offersTeaching(tester, bankId: 1), isFalse);

    // A bank Totals lists but can't read yet.
    expect(await _offersTeaching(tester, bankId: listedBankId), isTrue);
    // Once it's taught, there's nothing left to offer.
    await tester.runAsync(
      () => CustomSmsPatternRepository().insertPattern(
        CustomSmsPattern(
          bankId: listedBankId,
          senderId: 'COOPayEBIRR',
          regex: r'debited\s+ETB\s*(?<amount>\d[\d,]*(?:\.\d+)?)',
          type: 'DEBIT',
          skeleton: 'debited ETB {amount}',
          hasAccount: false,
          exampleBody: 'Your account was debited ETB 10.00',
          createdAt: DateTime(2026, 12, 15),
        ),
      ),
    );
    expect(await _offersTeaching(tester, bankId: listedBankId), isFalse);
  });
}
