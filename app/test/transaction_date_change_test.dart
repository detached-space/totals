import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/transaction_location_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory testDirectory;
  late String previousDatabasePath;
  late TransactionRepository repository;

  setUpAll(() async {
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    previousDatabasePath = await databaseFactoryFfi.getDatabasesPath();
    testDirectory =
        await Directory.systemTemp.createTemp('totals-date-change-test-');
    await databaseFactoryFfi.setDatabasesPath(testDirectory.path);
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    await databaseFactoryFfi.setDatabasesPath(previousDatabasePath);
    await testDirectory.delete(recursive: true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    await databaseFactoryFfi.deleteDatabase('${testDirectory.path}/totals.db');
    final db = await DatabaseHelper.instance.database;
    // Keep bank configuration on its local path.
    await db.insert('banks', <String, Object?>{
      'id': 1,
      'name': 'Test bank',
      'shortName': 'Test',
      'codes': '[]',
      'image': '',
      'colors': '[]',
    });
    repository = TransactionRepository();
  });

  test('a transaction you added moves to the new date and keeps the rest',
      () async {
    final today = DateTime.now();
    final added = Transaction(
      amount: 500,
      reference: CashConstants.buildManualReference(1765782000000000),
      receiver: 'Market',
      note: 'Vegetables',
      type: 'DEBIT',
      time: DateTime(today.year, today.month, today.day, 9, 30)
          .toIso8601String(),
      bankId: CashConstants.bankId,
      accountNumber: CashConstants.defaultAccountNumber,
    );
    await repository.saveTransaction(added, skipAutoCategorization: true);
    final locations = TransactionLocationRepository();
    await locations.saveLocation(
      transaction: added,
      latitude: 8.98,
      longitude: 38.76,
      capturedAt: today,
    );
    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await provider.loadData();
    expect(provider.todayTotals.expense, 500);

    final lastMonth = DateTime(today.year, today.month - 1, 14, 18, 5);
    await provider.updateTimeForTransaction(added, lastMonth);

    final saved = await repository.getTransactionByReference(added.reference);
    expect(DateTime.parse(saved!.time!), lastMonth);
    expect(saved.amount, 500);
    expect(saved.receiver, 'Market');
    expect(saved.note, 'Vegetables');
    expect(
      await locations.getForTransactionReferences({added.reference}),
      hasLength(1),
    );
    expect(
      provider.transactionByReference(added.reference)?.time,
      lastMonth.toIso8601String(),
    );
    expect(provider.todayTotals.expense, 0);
  });

  test('a bank SMS transaction keeps the date the bank sent', () async {
    final fromBank = Transaction(
      amount: 500,
      reference: 'FT25349ABCDE',
      type: 'DEBIT',
      time: DateTime(2026, 12, 15, 9, 30).toIso8601String(),
      bankId: 1,
    );
    await repository.saveTransaction(fromBank, skipAutoCategorization: true);
    final provider = TransactionProvider();
    addTearDown(provider.dispose);

    await expectLater(
      provider.updateTimeForTransaction(fromBank, DateTime(2026, 12, 14)),
      throwsStateError,
    );
    final saved =
        await repository.getTransactionByReference(fromBank.reference);
    expect(saved!.time, fromBank.time);
  });
}
