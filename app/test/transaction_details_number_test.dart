import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/saved_location.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_location.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/saved_location_repository.dart';
import 'package:totals/repositories/transaction_location_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
    sqfliteFfiInit();
    // On this isolate, so that a widget test can wait for it.
    databaseFactory = databaseFactoryFfiNoIsolate;
    // A folder of its own: other test files open totals.db at the same time.
    await databaseFactory.setDatabasesPath(
      '${Directory.systemTemp.path}/totals_details_number_test',
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('the number that only the second SMS showed', (tester) async {
    // The alert came first and has no number, so Totals made one up.
    final payment = Transaction(
      amount: 400,
      reference: '98_2026-08-12T11:47:49.000',
      bankId: 98,
      type: 'DEBIT',
      receiver: 'HANA GIRMA',
      time: DateTime(2026, 8, 12, 11, 47, 49).toIso8601String(),
      sourceType: 'sms',
      sourceFingerprint: 'alert',
    );
    await tester.runAsync(() async {
      await DatabaseHelper.instance.close();
      final path = '${await databaseFactory.getDatabasesPath()}/totals.db';
      await databaseFactory.deleteDatabase(path);
      await JoinedSmsRepository().join(
        payment,
        JoinedSms(
          bankId: 98,
          fingerprint: 'notice',
          textKey: 'notice',
          transactionReference: payment.reference,
          paymentFingerprint: 'alert',
          number: 'EC100028708889',
        ),
        skipAutoCategorization: true,
      );
    });
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );

    final provider = _NoCategories();
    addTearDown(provider.dispose);
    final themeProvider = ThemeProvider(initialThemeMode: ThemeMode.light);
    addTearDown(themeProvider.dispose);
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: themeProvider,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showTransactionDetailsSheet(
                  context: context,
                  transaction: payment,
                  provider: provider,
                  transactionLocationRepository: _NoLocations(),
                  savedLocationRepository: _NoSavedLocations(),
                ),
                child: const Text('Open details'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open details'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // The row scrolls when the text is long, and draws it twice then.
    expect(find.text('EC100028708889'), findsWidgets);
    expect(find.textContaining('98_2026'), findsNothing);
    await tester.tap(find.text('EC100028708889').first);
    await tester.pump();
    expect(copied, ['EC100028708889']);
  });
}

class _NoCategories extends TransactionProvider {
  @override
  List<Category> get categories => const <Category>[];

  @override
  Category? getCategoryById(int? id) => null;
}

class _NoLocations extends TransactionLocationRepository {
  @override
  Future<List<TransactionLocation>> getForTransactionReferences(
    Set<String> transactionReferences,
  ) async =>
      const <TransactionLocation>[];

  @override
  Future<List<TransactionLocation>> getTransactionLocations() async =>
      const <TransactionLocation>[];
}

class _NoSavedLocations extends SavedLocationRepository {
  @override
  Future<List<SavedLocation>> getSavedLocations() async =>
      const <SavedLocation>[];
}
