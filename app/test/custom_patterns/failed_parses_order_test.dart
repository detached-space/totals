import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/screens/failed_parses_page.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/sms_service.dart';

import 'paired_sms_samples.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final noon = DateTime(2026, 8, 12, 12);

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_failed_parses_order_test',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    final path = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(path);
    await DatabaseHelper.instance.database;
    final banks = BankConfigService();
    await banks.saveBanks([
      ...await banks.getBanks(allowRemoteFetch: false),
      lakeside,
    ]);
    SmsService.invalidateBankCache();
    for (final pattern in taughtLakesidePatterns()) {
      await CustomSmsPatternRepository().insertPattern(pattern);
    }
    await AccountRepository().saveAccount(lakesideAccount);

    // 5000 to Sara and, 100 seconds later, 5000 to Dawit. The notices came in
    // and the alerts couldn't be read back then.
    for (final (name, number, second) in [
      ('SARA ALI', 'EC1', 0),
      ('DAWIT ALEMU', 'EC2', 100),
    ]) {
      await SmsService.processMessage(
        noticeOut('5000', name, number),
        'LAKESIDE',
        messageDate: noon.add(Duration(seconds: second)),
        allowRemoteBankFetch: false,
        skipAutoCategorization: true,
      );
    }
    for (final (balance, second) in [('20000.00', 10), ('15000.00', 110)]) {
      await FailedParseRepository().add(FailedParse(
        address: 'LAKESIDE',
        body: alertOut('5000', balance),
        reason: FailedParse.noMatchingPatternReason,
        timestamp: noon.add(Duration(seconds: second)).toIso8601String(),
      ));
    }
  });

  testWidgets('Failed Parsings are tried again oldest first', (tester) async {
    final theme = ThemeProvider(initialThemeMode: ThemeMode.light);
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: const MaterialApp(home: FailedParsesPage()),
      ),
    );
    // The database works outside the test's fake clock.
    Future<void> until(Future<bool> Function() isDone) async {
      for (var round = 0; round < 300; round++) {
        final done = await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          return isDone();
        });
        await tester.pump(const Duration(milliseconds: 50));
        if (done == true) return;
      }
      fail('Nothing happened on the page');
    }

    final retry = find.byTooltip('Retry all banks');
    await until(() async =>
        tester
            .widget<IconButton>(
              find.ancestor(of: retry, matching: find.byType(IconButton)),
            )
            .onPressed !=
        null);
    await tester.tap(retry);
    // The note at the bottom comes last.
    await until(() async => find.byType(SnackBar).evaluate().isNotEmpty);
    await tester.runAsync(() async {
      expect(await FailedParseRepository().getAll(), isEmpty);
    });

    final payments = await tester.runAsync<List<Transaction>>(
      () => TransactionRepository().getTransactions(),
    );
    expect(
      [
        for (final payment in payments!)
          if (payment.bankId == lakeside.id)
            '${payment.receiver} ${payment.currentBalance}',
      ],
      ['DAWIT ALEMU 15000.00', 'SARA ALI 20000.00'],
    );
    // Until the note is gone.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
