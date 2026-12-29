import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:totals/_redesign/widgets/transaction_category_sheet.dart';
import 'package:totals/_redesign/widgets/transaction_details_sheet.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/auto_categorization.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/utils/auto_categorization_rules_share_payload.dart';

const _box = 'Auto-categorize past and future transactions';

late TransactionProvider _provider;

Transaction _payment(
  String reference,
  String name, {
  String type = 'DEBIT',
  int? category,
}) =>
    Transaction(
      amount: 120,
      reference: reference,
      receiver: type == 'DEBIT' ? name : null,
      creditor: type == 'CREDIT' ? name : null,
      time: '2026-07-14T10:30:00.000',
      bankId: 1,
      type: type,
      categoryId: category,
      categoryIds: category == null ? null : <int>[category],
    );

Category _category(String name) =>
    _provider.categories.firstWhere((category) => category.name == name);
int _id(String name) => _category(name).id!;

Transaction _at(String reference) => _provider.allTransactions
    .singleWhere((transaction) => transaction.reference == reference);
List<int> _shown(String reference) => _at(reference).selectedCategoryIds;

/// What is on the phone, not just on the screen.
Future<List<int>> _saved(String reference) async =>
    (await TransactionRepository().getTransactionByReference(reference))!
        .selectedCategoryIds;

Future<void> _setRule(Transaction transaction, List<String> categories) =>
    _provider.syncAutoCategorizationRulesForSelection(
      transaction: transaction,
      categoryIds: [for (final name in categories) _id(name)],
      primaryCategoryId: _id(categories.first),
      shouldAutoCategorize: true,
    );

/// The totals are worked out after a change is on the screen already.
Future<void> _settled() =>
    Future<void>.delayed(const Duration(milliseconds: 250));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // Other test files open totals.db at the same time.
    await databaseFactoryFfi.setDatabasesPath(
      '${await databaseFactoryFfi.getDatabasesPath()}/rule_fill_in',
    );
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=http://localhost.invalid',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async => call.method == 'initialize' ? true : null,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    await databaseFactoryFfi.deleteDatabase(
      '${await databaseFactoryFfi.getDatabasesPath()}/totals.db',
    );
    db = await DatabaseHelper.instance.database;
    _provider = TransactionProvider();
    await _provider.loadData();
    final transactions = TransactionRepository();
    for (final transaction in [
      _payment('now', 'Girum Tadesse', category: _id('Groceries')),
      _payment('old', 'Girum Tadesse'),
      _payment('spaced', '  GIRUM   tadesse '),
      _payment('chosen', 'Girum Tadesse', category: _id('Transport')),
      _payment('income', 'Girum Tadesse', type: 'CREDIT'),
      _payment('other', 'Girum Tadesse Bekele'),
      _payment('nameless', ''),
    ]) {
      await transactions.saveTransaction(
        transaction,
        skipAutoCategorization: true,
      );
    }
    await _provider.loadData();
  });

  tearDown(() async {
    await _settled();
    _provider.dispose();
    if (db.isOpen) await DatabaseHelper.instance.close();
  });

  test('a rule reaches the earlier ones with that name and no category',
      () async {
    await _setRule(_at('now'), ['Groceries']);
    final filledIn = await _provider.fillInEarlierTransactions(_at('now'));

    expect(filledIn.given, {
      'old': [_id('Groceries')],
      'spaced': [_id('Groceries')],
    });
    for (final reference in ['old', 'spaced']) {
      expect(_shown(reference), [_id('Groceries')]);
      expect(await _saved(reference), [_id('Groceries')]);
    }
    // Somebody chose this one.
    expect(await _saved('chosen'), [_id('Transport')]);
    for (final reference in ['income', 'other', 'nameless']) {
      expect(await _saved(reference), isEmpty, reason: reference);
    }
  });

  test('taking it back leaves what was changed since', () async {
    await _setRule(_at('now'), ['Groceries']);
    final filledIn = await _provider.fillInEarlierTransactions(_at('now'));
    await _provider.updateCategoriesForTransaction(
      _at('spaced'),
      categoryIds: [_id('Transport')],
    );
    await _provider.takeBackFilledIn(filledIn);

    expect(_shown('old'), isEmpty);
    expect(await _saved('old'), isEmpty);
    expect(await _saved('spaced'), [_id('Transport')]);
    expect(await _saved('now'), [_id('Groceries')]);
  });

  test('a rule that is still being put together takes them along', () async {
    await _setRule(_at('now'), ['Groceries']);
    final first = await _provider.fillInEarlierTransactions(_at('now'));
    await _setRule(_at('now'), ['Groceries', 'Transport']);
    final second = await _provider.fillInEarlierTransactions(
      _at('now'),
      earlier: first,
    );

    final both = [_id('Groceries'), _id('Transport')];
    expect(second.given, {'old': both, 'spaced': both});
    expect(await _saved('old'), both);
    expect(_at('old').categoryId, _id('Groceries'));
    expect(await _saved('chosen'), [_id('Transport')]);
  });

  test('nothing is filled in while auto-categorization is off', () async {
    await _setRule(_at('now'), ['Groceries']);
    await _provider.setAutoCategorizationEnabled(false);
    final filledIn = await _provider.fillInEarlierTransactions(_at('now'));
    expect(filledIn.isEmpty, isTrue);
    expect(await _saved('old'), isEmpty);
  });

  test('when it cannot be saved, the screen shows what is saved', () async {
    await _setRule(_at('now'), ['Groceries']);
    await db.execute('CREATE TRIGGER broken BEFORE UPDATE OF categoryId '
        "ON transactions BEGIN SELECT RAISE(ABORT, 'full'); END");
    await expectLater(
      _provider.fillInEarlierTransactions(_at('now')),
      throwsA(anything),
    );
    expect(_shown('old'), isEmpty);
    expect(_shown('chosen'), [_id('Transport')]);
    await db.execute('DROP TRIGGER broken');
  });

  test('rules somebody shared reach the earlier ones too', () async {
    final payload = AutoCategorizationRulesSharePayload.fromRules(
      rules: [
        for (final (name, category) in [
          ('Girum Tadesse', 'Groceries'),
          ('Girum Tadesse Bekele', 'Transport'),
        ])
          AutoCategorizationRule(
            counterparty: name,
            normalizedCounterparty: name.toLowerCase(),
            flow: 'expense',
            categoryId: _id(category),
            isPrimary: true,
            createdAt: '2026-07-14T10:30:00.000',
          ),
      ],
      resolveCategory: _provider.getCategoryById,
      flow: 'expense',
    );
    final result = await _provider.importAutoCategorizationRulesPayload(
      payload,
    );

    expect(result.filledIn.given.keys, {'old', 'spaced', 'other'});
    expect(await _saved('other'), [_id('Transport')]);
    expect(await _saved('chosen'), [_id('Transport')]);
    await _provider.takeBackFilledIn(result.filledIn);
    expect(await _saved('old'), isEmpty);
    expect(await _saved('other'), isEmpty);
  });

  for (final (page, open) in [
    ('category sheet', _openCategorySheet),
    ('payment page', _openDetails),
  ]) {
    testWidgets('ticking the box on the $page, with Undo', (tester) async {
      await _show(tester, open);
      final box = find.text(_box);
      await tester.ensureVisible(box);
      await tester.tap(box);
      await _until(tester, () => _toast.evaluate().isNotEmpty);
      expect(await tester.runAsync(() => _saved('old')), [_id('Groceries')]);

      await tester.tap(find.text('Undo'));
      await _until(tester, () async => (await _saved('old')).isEmpty);
      expect(_shown('old'), isEmpty);
      expect(await tester.runAsync(() => _saved('now')), [_id('Groceries')]);
      // The rule itself stays.
      expect(_provider.autoCategorizationRules, hasLength(1));
      await _close(tester);
    });

    testWidgets('unticking the box on the $page takes them back',
        (tester) async {
      await _show(tester, open);
      final box = find.text(_box);
      await tester.ensureVisible(box);
      await tester.tap(box);
      await _until(tester, () => _toast.evaluate().isNotEmpty);
      await _rest(tester);
      await tester.ensureVisible(box);
      await tester.tap(box);
      await _until(tester, () async => (await _saved('old')).isEmpty);
      expect(_shown('old'), isEmpty);
      expect(_provider.autoCategorizationRules, isEmpty);
      expect(await tester.runAsync(() => _saved('now')), [_id('Groceries')]);
      await _close(tester);
    });
  }
}

void _openCategorySheet(BuildContext context) => showTransactionCategorySheet(
      context: context,
      transaction: _at('now'),
      provider: _provider,
    );

void _openDetails(BuildContext context) => showTransactionDetailsSheet(
      context: context,
      transaction: _at('now'),
      provider: _provider,
      initiallyExpandCategory: true,
    );

final _toast = find.text('Groceries added to 2 earlier transactions');

Future<void> _show(
  WidgetTester tester,
  void Function(BuildContext context) open,
) async {
  await tester.binding.setSurfaceSize(const Size(412, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ChangeNotifierProvider<TransactionProvider>.value(value: _provider),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => open(context),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await _until(tester, () => find.text(_box).evaluate().isNotEmpty);
  await _rest(tester);
}

/// The database answers outside of the test's own clock.
Future<void> _until(
  WidgetTester tester,
  FutureOr<bool> Function() done,
) async {
  bool? isDone;
  for (var i = 0; i < 200 && isDone != true; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    isDone = await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return done();
    });
  }
  expect(isDone, isTrue);
  await tester.pump(const Duration(milliseconds: 300));
}

/// The page comes to rest, the toast goes, and the totals are worked out.
Future<void> _rest(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }
}

Future<void> _close(WidgetTester tester) async {
  await _rest(tester);
  await tester.pumpWidget(const SizedBox());
  await _rest(tester);
}
