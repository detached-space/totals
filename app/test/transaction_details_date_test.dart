import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/saved_location.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_location.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/saved_location_repository.dart';
import 'package:totals/repositories/transaction_location_repository.dart';

const _dateRowKey = ValueKey<String>('transaction-details-date-row');

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
  });

  testWidgets('a transaction you added moves to the date you pick',
      (tester) async {
    final provider = _DateTestProvider();
    addTearDown(provider.dispose);
    await _openDetails(
      tester,
      provider,
      Transaction(
        amount: 500,
        reference: CashConstants.buildManualReference(1765782000000000),
        bankId: CashConstants.bankId,
        type: 'DEBIT',
        time: DateTime(2026, 12, 15, 9, 30).toIso8601String(),
      ),
    );

    final dateRow = find.byKey(_dateRowKey);
    await tester.tap(dateRow);
    await _settle(tester);
    expect(find.byType(DatePickerDialog), findsOneWidget);

    await tester.tap(find.text('14'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await _settle(tester);

    // Keeping the time it already had.
    await tester.tap(find.text('OK'));
    await _settle(tester);

    expect(provider.movedReference, 'cash_manual_1765782000000000');
    expect(provider.movedTo, DateTime(2026, 12, 14, 9, 30));
    // The test font is wide enough that the row scrolls, drawing it twice.
    expect(
      find.descendant(of: dateRow, matching: find.textContaining('Dec 14')),
      findsWidgets,
    );
  });

  testWidgets('a bank SMS transaction keeps the date the bank sent',
      (tester) async {
    final provider = _DateTestProvider();
    addTearDown(provider.dispose);
    await _openDetails(
      tester,
      provider,
      Transaction(
        amount: 500,
        reference: 'FT25349ABCDE',
        bankId: 1,
        type: 'DEBIT',
        time: DateTime(2026, 12, 15, 9, 30).toIso8601String(),
      ),
    );

    await tester.tap(find.byKey(_dateRowKey));
    await _settle(tester);

    expect(find.byType(DatePickerDialog), findsNothing);
    expect(provider.movedTo, isNull);
  });
}

Future<void> _openDetails(
  WidgetTester tester,
  TransactionProvider provider,
  Transaction transaction,
) async {
  await tester.binding.setSurfaceSize(const Size(900, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final themeProvider = ThemeProvider(initialThemeMode: ThemeMode.light);
  addTearDown(themeProvider.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<ThemeProvider>.value(
      value: themeProvider,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTransactionDetailsSheet(
                context: context,
                transaction: transaction,
                provider: provider,
                transactionLocationRepository: _NoLocationRepository(),
                savedLocationRepository: _NoSavedLocationRepository(),
              ),
              child: const Text('Open details'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Open details'));
  await _settle(tester);
  await tester.ensureVisible(find.byKey(_dateRowKey));
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

class _DateTestProvider extends TransactionProvider {
  String? movedReference;
  DateTime? movedTo;

  @override
  List<Category> get categories => const <Category>[];

  @override
  Category? getCategoryById(int? id) => null;

  @override
  Future<Transaction> updateTimeForTransaction(
    Transaction transaction,
    DateTime time,
  ) async {
    movedReference = transaction.reference;
    movedTo = time;
    return transaction.copyWith(time: time.toIso8601String());
  }
}

class _NoLocationRepository extends TransactionLocationRepository {
  @override
  Future<List<TransactionLocation>> getForTransactionReferences(
    Set<String> transactionReferences,
  ) async =>
      const <TransactionLocation>[];

  @override
  Future<List<TransactionLocation>> getTransactionLocations() async =>
      const <TransactionLocation>[];
}

class _NoSavedLocationRepository extends SavedLocationRepository {
  @override
  Future<List<SavedLocation>> getSavedLocations() async =>
      const <SavedLocation>[];
}
