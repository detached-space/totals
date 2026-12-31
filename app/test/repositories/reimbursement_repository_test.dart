import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/_redesign/widgets/reimbursement_link_sheet.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/l10n/app_localizations.dart';
import 'package:totals/models/budget.dart';
import 'package:totals/models/reimbursement_allocation.dart';
import 'package:totals/models/transaction.dart' as models;
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/providers/theme_provider.dart';
import 'package:totals/repositories/category_repository.dart';
import 'package:totals/repositories/budget_repository.dart';
import 'package:totals/repositories/reimbursement_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/screens/stats_recap_page.dart';
import 'package:totals/services/budget_service.dart';
import 'package:totals/services/data_sync/data_sync_settings_service.dart';
import 'package:totals/services/financial_insights.dart';
import 'package:totals/services/widget_data_provider.dart';
import 'package:totals/theme/app_language_option.dart';
import 'package:totals/utils/map_keys.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late String databasePath;
  late ReimbursementRepository reimbursementRepository;
  late TransactionRepository transactionRepository;
  late int lunchCategoryId;
  late int reimbursementCategoryId;

  setUpAll(() {
    dotenv.loadFromString(
      envString: 'SHARED_EXPENSES_URL=https://example.invalid',
    );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DataSyncSettingsService.cachedEnabled = false;
    await DatabaseHelper.instance.close();
    databasePath = '${await databaseFactoryFfi.getDatabasesPath()}/totals.db';
    await databaseFactoryFfi.deleteDatabase(databasePath);
    db = await DatabaseHelper.instance.database;

    final lunch = await CategoryRepository().createCategory(
      name: 'Lunch test',
      essential: false,
      flow: 'expense',
    );
    lunchCategoryId = lunch.id!;
    final reimbursementRows = await db.query(
      'categories',
      columns: const ['id'],
      where: 'builtInKey = ?',
      whereArgs: const ['income_reimbursement'],
      limit: 1,
    );
    reimbursementCategoryId = reimbursementRows.single['id']! as int;

    reimbursementRepository = ReimbursementRepository();
    transactionRepository = TransactionRepository();
    for (final transaction in <models.Transaction>[
      _transaction(
        reference: 'lunch-one',
        amount: 1000,
        type: 'DEBIT',
        time: '2026-07-22T12:00:00.000',
        categoryId: lunchCategoryId,
      ),
      _transaction(
        reference: 'lunch-two',
        amount: 300,
        type: 'DEBIT',
        time: '2026-07-23T12:00:00.000',
        categoryId: lunchCategoryId,
      ),
      _transaction(
        reference: 'friend-one',
        amount: 700,
        type: 'CREDIT',
        time: '2026-08-02T12:00:00.000',
        categoryId: reimbursementCategoryId,
      ),
      _transaction(
        reference: 'friend-two',
        amount: 200,
        type: 'CREDIT',
        time: '2026-08-03T12:00:00.000',
        categoryId: reimbursementCategoryId,
      ),
    ]) {
      await transactionRepository.saveTransaction(
        transaction,
        skipAutoCategorization: true,
      );
    }
  });

  tearDown(() async {
    if (db.isOpen) await DatabaseHelper.instance.close();
    await databaseFactoryFfi.deleteDatabase(databasePath);
  });

  test(
      'many-to-many allocations reduce the original expense period and not income',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 400,
        ),
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 300,
        ),
      ],
    );
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-two',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 200,
        ),
      ],
    );

    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await provider.loadData();
    final byReference = <String, models.Transaction>{
      for (final transaction in provider.allTransactions)
        transaction.reference: transaction,
    };

    expect(
      provider.incomeAmountForTransaction(byReference['friend-one']!),
      0,
    );
    expect(
      provider.incomeAmountForTransaction(byReference['friend-two']!),
      0,
    );
    expect(provider.isReimbursedExpense(byReference['lunch-one']!), isTrue);
    expect(provider.isReimbursedExpense(byReference['lunch-two']!), isTrue);
    expect(provider.isReimbursedExpense(byReference['friend-one']!), isFalse);
    final insights = InsightsService(
      () => provider.allTransactions,
      getCategoryById: provider.getCategoryById,
      isExcludedFromIncome: provider.isReimbursementTransaction,
      expenseAmountForTransaction: provider.netExpenseAmountForTransaction,
    ).summarize();
    expect(insights[MapKeys.totalIncome], 0);
    expect(insights[MapKeys.totalExpense], 400);
    final recap = StatsRecapData.from(
      transactions: provider.allTransactions,
      banks: const [],
      year: 2026,
      expenseAmountForTransaction: provider.netExpenseAmountForTransaction,
      incomeAmountForTransaction: provider.incomeAmountForTransaction,
    );
    expect(recap.topSentTo.single.amount, 400);
    expect(recap.topReceivedFrom, isEmpty);
    expect(
      provider.budgetExpenseAmountForTransaction(byReference['lunch-one']!),
      400,
    );
    expect(
      provider.budgetExpenseAmountForTransaction(byReference['lunch-two']!),
      0,
    );

    // Although the money arrived in August, it reduces July's Lunch spend.
    expect(
      await BudgetService().calculateSpending(
        startDate: DateTime(2026, 7, 1),
        endDate: DateTime(2026, 7, 31, 23, 59, 59, 999),
        categoryId: lunchCategoryId,
      ),
      400,
    );
    expect(
      await WidgetDataProvider().getSpendingForRange(
        DateTime(2026, 7, 1),
        DateTime(2026, 7, 31, 23, 59, 59, 999),
      ),
      400,
    );
  });

  test('home cash flow keeps reimbursement inflow and gross expense', () async {
    final now = DateTime.now().toIso8601String();
    await transactionRepository.saveTransaction(
      _transaction(
        reference: 'today-expense',
        amount: 300,
        type: 'DEBIT',
        time: now,
        categoryId: lunchCategoryId,
      ),
      skipAutoCategorization: true,
    );
    await transactionRepository.saveTransaction(
      _transaction(
        reference: 'today-reimbursement',
        amount: 150,
        type: 'CREDIT',
        time: now,
        categoryId: reimbursementCategoryId,
      ),
      skipAutoCategorization: true,
    );
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'today-reimbursement',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'today-expense',
          appliedAmount: 150,
        ),
      ],
    );

    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await provider.loadData();

    expect(provider.todayCashFlowTotals.income, 150);
    expect(provider.todayCashFlowTotals.expense, 300);
    expect(provider.weekCashFlowTotals.income, 150);
    expect(provider.weekCashFlowTotals.expense, 300);

    // Spending surfaces still use net expense and exclude reimbursements from
    // earned income.
    expect(provider.todayTotals.income, 0);
    expect(provider.todayTotals.expense, 150);
  });

  testWidgets('custom amount remains editable while temporarily empty',
      (tester) async {
    final provider = _ReimbursementPickerTestProvider(
      <models.Transaction>[
        _transaction(
          reference: 'lunch-two',
          amount: 300,
          type: 'DEBIT',
          time: '2026-07-23T12:00:00.000',
          categoryId: lunchCategoryId,
          includeCounterparty: false,
        ),
      ],
    );
    addTearDown(provider.dispose);
    final reimbursement = _transaction(
      reference: 'friend-one',
      amount: 700,
      type: 'CREDIT',
      time: '2026-08-02T12:00:00.000',
      categoryId: reimbursementCategoryId,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showReimbursementLinkSheet(
                  context: context,
                  transaction: reimbursement,
                  provider: provider,
                ),
                child: const Text('Open reimbursement'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open reimbursement'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.byKey(const ValueKey('apply-reimbursement-lunch-two')),
    );
    await tester.pump();

    final amountField =
        find.byKey(const ValueKey('reimbursement-amount-lunch-two'));
    expect(amountField, findsOneWidget);

    await tester.enterText(amountField, '');
    await tester.pump();
    expect(amountField, findsOneWidget);

    await tester.enterText(amountField, '125.50');
    await tester.pump();
    expect(find.text('125.50'), findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final saveButton = find.byKey(const ValueKey('save-reimbursement-links'));
    final saveButtonContext = tester.element(saveButton);
    final mediaQuery = MediaQuery.of(saveButtonContext);
    final viewportBottom =
        tester.getBottomRight(find.byType(Scaffold).first).dy;
    final keyboardTop = viewportBottom - mediaQuery.viewInsets.bottom;
    final sheetInset = find.ancestor(
      of: saveButton,
      matching: find.byType(AnimatedPadding),
    );
    expect(sheetInset, findsOneWidget);
    final appliedInset = tester
        .widget<AnimatedPadding>(sheetInset)
        .padding
        .resolve(TextDirection.ltr)
        .bottom;
    expect(appliedInset, greaterThan(mediaQuery.viewInsets.bottom));
    expect(
      tester.getBottomRight(saveButton).dy,
      lessThanOrEqualTo(keyboardTop - 24),
    );

    expect(
      find.byKey(const ValueKey('leave-reimbursement-unlinked')),
      findsNothing,
    );
  });

  test('invalid replacement is atomic and unlinking reverses budget spend',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );

    await expectLater(
      reimbursementRepository.replaceForReimbursement(
        reimbursementTransactionReference: 'friend-one',
        allocations: const [
          ReimbursementAllocationDraft(
            expenseTransactionReference: 'lunch-one',
            appliedAmount: 800,
          ),
        ],
      ),
      throwsStateError,
    );
    expect(
      (await reimbursementRepository.getForReimbursement('friend-one'))
          .single
          .appliedAmount,
      500,
    );

    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await provider.loadData();
    final reimbursement = provider.allTransactions.singleWhere(
      (transaction) => transaction.reference == 'friend-one',
    );
    await provider.updateCategoriesForTransaction(
      reimbursement,
      categoryIds: const [],
    );

    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      isEmpty,
    );
    expect(
      await BudgetService().calculateSpending(
        startDate: DateTime(2026, 7, 1),
        endDate: DateTime(2026, 7, 31, 23, 59, 59, 999),
        categoryId: lunchCategoryId,
      ),
      1300,
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  test('unlinking the final expense removes the reimbursement category',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 400,
        ),
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 200,
        ),
      ],
    );
    final allocations =
        await reimbursementRepository.getForReimbursement('friend-one');

    final firstUpdate = await transactionRepository
        .unlinkReimbursementAllocation(allocations.first.id!);
    expect(firstUpdate, isNull);
    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      hasLength(1),
    );

    final finalAllocation =
        (await reimbursementRepository.getForReimbursement('friend-one'))
            .single;
    final finalUpdate = await transactionRepository
        .unlinkReimbursementAllocation(finalAllocation.id!);
    expect(finalUpdate, isNotNull);
    expect(
      finalUpdate!.selectedCategoryIds,
      isNot(contains(reimbursementCategoryId)),
    );
    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      isEmpty,
    );
  });

  test('undoing an unlink puts the link back in its place', () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 400,
        ),
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 200,
        ),
      ],
    );
    final before =
        await reimbursementRepository.getForReimbursement('friend-one');
    final removed = before.first;
    final creditBefore =
        await transactionRepository.getTransactionByReference('friend-one');

    await transactionRepository.unlinkReimbursementAllocation(removed.id!);
    final restored = await transactionRepository.restoreReimbursementAllocation(
      removed,
      creditBeforeUnlink: creditBefore,
    );

    // Another link was left, so the category never changed.
    expect(restored, isNull);
    final after =
        await reimbursementRepository.getForReimbursement('friend-one');
    expect(after.map((link) => link.id), before.map((link) => link.id));
    expect(after.first.expenseTransactionReference, 'lunch-one');
    expect(after.first.appliedAmount, 400);
    expect(after.first.createdAt, removed.createdAt);
  });

  test('undoing the final unlink brings the reimbursement category back',
      () async {
    final otherIncome = await CategoryRepository().createCategory(
      name: 'Other income test',
      essential: false,
      flow: 'income',
    );
    await db.update(
      'transactions',
      {
        'categoryId': reimbursementCategoryId,
        'categoryIds': jsonEncode([reimbursementCategoryId, otherIncome.id!]),
      },
      where: 'reference = ?',
      whereArgs: const ['friend-one'],
    );
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );
    final link =
        (await reimbursementRepository.getForReimbursement('friend-one'))
            .single;
    final creditBefore =
        await transactionRepository.getTransactionByReference('friend-one');

    final unlinked =
        await transactionRepository.unlinkReimbursementAllocation(link.id!);
    expect(unlinked!.selectedCategoryIds, [otherIncome.id]);

    // A category picked before Undo stays.
    final gift = await CategoryRepository().createCategory(
      name: 'Gift test',
      essential: false,
      flow: 'income',
    );
    await db.update(
      'transactions',
      {
        'categoryId': otherIncome.id,
        'categoryIds': jsonEncode([otherIncome.id!, gift.id!]),
      },
      where: 'reference = ?',
      whereArgs: const ['friend-one'],
    );

    final restored = await transactionRepository.restoreReimbursementAllocation(
      link,
      creditBeforeUnlink: creditBefore,
    );

    expect(restored, isNotNull);
    expect(restored!.categoryId, reimbursementCategoryId);
    expect(
      restored.selectedCategoryIds,
      [reimbursementCategoryId, otherIncome.id, gift.id],
    );
    final stored =
        await transactionRepository.getTransactionByReference('friend-one');
    expect(stored!.categoryId, reimbursementCategoryId);
    expect(stored.selectedCategoryIds, restored.selectedCategoryIds);
    expect(
      (await reimbursementRepository.getForReimbursement('friend-one'))
          .single
          .id,
      link.id,
    );
  });

  test('undo refuses a link that no longer fits or whose expense is gone',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 200,
        ),
      ],
    );
    final link =
        (await reimbursementRepository.getForReimbursement('friend-one'))
            .single;
    final creditBefore =
        await transactionRepository.getTransactionByReference('friend-one');
    await transactionRepository.unlinkReimbursementAllocation(link.id!);

    // The reason goes on the screen, so it has to be there in Amharic too.
    final refusal = throwsA(
      isA<StateError>().having(
        (error) => AppLocalizations.translateText(
          AppLanguageOption.amharic,
          error.message,
        ),
        'in Amharic',
        matches(RegExp(r'[\u1200-\u137F]')),
      ),
    );

    // Lunch two cost 300, and another reimbursement now covers 200 of it.
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-two',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 200,
        ),
      ],
    );
    await expectLater(
      transactionRepository.restoreReimbursementAllocation(
        link,
        creditBeforeUnlink: creditBefore,
      ),
      refusal,
    );
    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      isEmpty,
    );
    expect(
      (await transactionRepository.getTransactionByReference('friend-one'))!
          .selectedCategoryIds,
      isNot(contains(reimbursementCategoryId)),
    );

    for (final gone in const ['lunch-two', 'friend-one']) {
      await transactionRepository.deleteTransactionsByReferences([gone]);
      await expectLater(
        transactionRepository.restoreReimbursementAllocation(
          link,
          creditBeforeUnlink: creditBefore,
        ),
        refusal,
      );
    }
  });

  test('provider undo restores the link and what it counts as', () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );
    final provider = TransactionProvider();
    addTearDown(provider.dispose);
    await provider.loadData();
    final link = provider.reimbursementsForCredit('friend-one').single;
    final creditBefore = provider.transactionByReference('friend-one');

    await provider.unlinkReimbursementAllocation(link.id!);
    expect(provider.reimbursementsForCredit('friend-one'), isEmpty);
    expect(
      provider.isReimbursementTransaction(
        provider.transactionByReference('friend-one')!,
      ),
      isFalse,
    );

    final restored = await provider.restoreReimbursementAllocation(
      link,
      creditBeforeUnlink: creditBefore,
    );
    expect(restored?.categoryId, reimbursementCategoryId);
    expect(provider.reimbursementsForCredit('friend-one').single.id, link.id);
    final credit = provider.transactionByReference('friend-one')!;
    expect(credit.categoryId, reimbursementCategoryId);
    expect(provider.isReimbursementTransaction(credit), isTrue);
    expect(provider.incomeAmountForTransaction(credit), 0);
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });

  testWidgets('unlink asks for a second tap, and Undo brings the link back',
      (tester) async {
    final credit = _transaction(
      reference: 'friend-one',
      amount: 700,
      type: 'CREDIT',
      time: '2026-08-02T12:00:00.000',
      categoryId: reimbursementCategoryId,
    );
    final provider = _UnlinkTestProvider(
      credit: credit,
      expenses: [
        _transaction(
          reference: 'lunch-one',
          amount: 1000,
          type: 'DEBIT',
          time: '2026-07-22T12:00:00.000',
          categoryId: lunchCategoryId,
        ),
        _transaction(
          reference: 'lunch-two',
          amount: 300,
          type: 'DEBIT',
          time: '2026-07-23T12:00:00.000',
          categoryId: lunchCategoryId,
        ),
      ],
      links: [
        _allocation(id: 1, expense: 'lunch-one', amount: 500),
        _allocation(id: 2, expense: 'lunch-two', amount: 200),
      ],
    );
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReimbursementRelationshipsSection(
                transaction: credit,
                provider: provider,
              ),
            ),
          ),
        ),
      ),
    );

    final firstRow = find.byKey(const ValueKey<String>('friend-one|lunch-one'));
    final firstUnlinkIcon = find.descendant(
      of: firstRow,
      matching: find.byTooltip('Unlink'),
    );
    final confirmButton = find.text('Unlink');

    // The first tap only asks, and the question goes away on its own.
    await tester.tap(firstUnlinkIcon);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: firstRow, matching: confirmButton),
      findsOneWidget,
    );
    expect(provider.links, hasLength(2));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(confirmButton, findsNothing);

    // A tap anywhere else takes it back too.
    await tester.tap(firstUnlinkIcon);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Applied to expenses'));
    await tester.pumpAndSettle();
    expect(confirmButton, findsNothing);
    expect(provider.links, hasLength(2));

    // The second tap unlinks.
    await tester.tap(firstUnlinkIcon);
    await tester.pumpAndSettle();
    await tester.tap(confirmButton);
    await tester.pumpAndSettle();
    expect(provider.links.map((link) => link.id), [2]);
    expect(firstRow, findsNothing);
    expect(find.text('Link removed'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(provider.links.map((link) => link.id), [1, 2]);
    expect(firstRow, findsOneWidget);
    expect(find.text('Link removed'), findsNothing);
  });

  testWidgets("in Amharic too, also when Undo can't bring a link back",
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_language': AppLanguageOption.amharic.storageValue,
    });
    final credit = _transaction(
      reference: 'friend-one',
      amount: 700,
      type: 'CREDIT',
      time: '2026-08-02T12:00:00.000',
      categoryId: reimbursementCategoryId,
    );
    final provider = _UnlinkTestProvider(
      credit: credit,
      expenses: [
        _transaction(
          reference: 'lunch-one',
          amount: 1000,
          type: 'DEBIT',
          time: '2026-07-22T12:00:00.000',
          categoryId: lunchCategoryId,
        ),
      ],
      links: [_allocation(id: 1, expense: 'lunch-one', amount: 500)],
    )..undoRefusal = 'The expense no longer exists.';
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: ReimbursementRelationshipsSection(
              transaction: credit,
              provider: provider,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('አላቅቅ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('አላቅቅ'));
    await tester.pumpAndSettle();
    expect(find.text('ግንኙነቱ ተወግዷል'), findsOneWidget);
    await tester.tap(find.text('መልስ'));
    await tester.pumpAndSettle();
    expect(find.text('ወጪው ከእንግዲህ የለም።'), findsOneWidget);
    expect(provider.links, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test('batched budget statuses preserve reimbursement-adjusted spending',
      () async {
    final budgetRepository = BudgetRepository();
    final periodStart = DateTime(2026, 7, 1);
    final periodEnd = DateTime(2026, 7, 31, 23, 59, 59);
    for (final budget in <Budget>[
      Budget(
        name: 'All expenses',
        type: 'category',
        amount: 2000,
        startDate: periodStart,
        endDate: periodEnd,
        timeFrame: 'never',
        createdAt: DateTime(2026, 7, 1),
      ),
      Budget(
        name: 'Lunch only',
        type: 'category',
        amount: 1500,
        categoryId: lunchCategoryId,
        startDate: periodStart,
        endDate: periodEnd,
        timeFrame: 'never',
        createdAt: DateTime(2026, 7, 2),
      ),
    ]) {
      await budgetRepository.insertBudget(budget);
    }
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );

    final statuses = await BudgetService().getAllBudgetStatuses();
    expect(statuses, hasLength(2));
    expect(
      <String, double>{
        for (final status in statuses) status.budget.name: status.spent,
      },
      <String, double>{
        'All expenses': 800,
        'Lunch only': 800,
      },
    );
  });

  test(
      'deleting expenses removes orphaned reimbursement categories only after the final link',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-two',
          appliedAmount: 200,
        ),
      ],
    );

    await transactionRepository.deleteTransactionsByReferences(
      const ['lunch-two'],
    );

    final remaining =
        await reimbursementRepository.getForReimbursement('friend-one');
    expect(remaining, hasLength(1));
    expect(remaining.single.expenseTransactionReference, 'lunch-one');
    expect(
      (await transactionRepository.getTransactionByReference('friend-one'))!
          .selectedCategoryIds,
      contains(reimbursementCategoryId),
    );

    await transactionRepository.deleteTransactionsByReferences(
      const ['lunch-one'],
    );
    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      isEmpty,
    );
    final orphanedReimbursement =
        await transactionRepository.getTransactionByReference('friend-one');
    expect(orphanedReimbursement, isNotNull);
    expect(orphanedReimbursement!.categoryId, isNull);
    expect(orphanedReimbursement.selectedCategoryIds, isEmpty);

    // An intentionally unlinked reimbursement is not changed by deleting
    // another reimbursement's expense.
    expect(
      (await transactionRepository.getTransactionByReference('friend-two'))!
          .selectedCategoryIds,
      contains(reimbursementCategoryId),
    );

    await transactionRepository.deleteTransactionsByReferences(
      const ['friend-one'],
    );
    expect(await reimbursementRepository.getAllocations(), isEmpty);
  });

  test('orphan cleanup preserves any other income category', () async {
    final otherIncomeCategory = await CategoryRepository().createCategory(
      name: 'Other income test',
      essential: false,
      flow: 'income',
    );
    await db.update(
      'transactions',
      {
        'categoryId': reimbursementCategoryId,
        'categoryIds': jsonEncode(
          [reimbursementCategoryId, otherIncomeCategory.id!],
        ),
      },
      where: 'reference = ?',
      whereArgs: const ['friend-one'],
    );
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );

    await transactionRepository.deleteTransactionsByReferences(
      const ['lunch-one'],
    );

    final reimbursement =
        await transactionRepository.getTransactionByReference('friend-one');
    expect(reimbursement, isNotNull);
    expect(reimbursement!.categoryId, otherIncomeCategory.id);
    expect(reimbursement.selectedCategoryIds, [otherIncomeCategory.id]);
  });

  test('clearing an expense bank also repairs surviving reimbursements',
      () async {
    await reimbursementRepository.replaceForReimbursement(
      reimbursementTransactionReference: 'friend-one',
      allocations: const [
        ReimbursementAllocationDraft(
          expenseTransactionReference: 'lunch-one',
          appliedAmount: 500,
        ),
      ],
    );

    await transactionRepository.clearBanks({1});

    expect(
      await reimbursementRepository.getForReimbursement('friend-one'),
      isEmpty,
    );
    final reimbursement =
        await transactionRepository.getTransactionByReference('friend-one');
    expect(reimbursement, isNotNull);
    expect(reimbursement!.selectedCategoryIds, isEmpty);
  });

  test('renaming is preserved and deletion is safely reseeded around a custom',
      () async {
    await db.update(
      'categories',
      {'name': 'Paid back by friends'},
      where: 'builtInKey = ?',
      whereArgs: const ['income_reimbursement'],
    );
    final categories = CategoryRepository();
    await categories.ensureSeeded();
    var stableRows = await db.query(
      'categories',
      where: 'builtInKey = ?',
      whereArgs: const ['income_reimbursement'],
    );
    expect(stableRows.single['name'], 'Paid back by friends');

    await db.delete(
      'categories',
      where: 'builtInKey = ?',
      whereArgs: const ['income_reimbursement'],
    );
    await db.insert('categories', {
      'name': 'Reimbursement',
      'essential': 0,
      'uncategorized': 0,
      'iconKey': 'wallet',
      'description': 'Custom category',
      'flow': 'income',
      'recurring': 0,
      'builtIn': 0,
      'builtInKey': null,
    });

    await categories.ensureSeeded();
    stableRows = await db.query(
      'categories',
      where: 'builtInKey = ?',
      whereArgs: const ['income_reimbursement'],
    );
    expect(stableRows, hasLength(1));
    expect(stableRows.single['name'], 'Reimbursement (Totals)');

    final customRows = await db.query(
      'categories',
      where: 'name = ? AND flow = ?',
      whereArgs: const ['Reimbursement', 'income'],
    );
    expect(customRows, hasLength(1));
    expect(customRows.single['builtIn'], 0);
    expect(customRows.single['builtInKey'], isNull);
  });
}

models.Transaction _transaction({
  required String reference,
  required double amount,
  required String type,
  required String time,
  required int categoryId,
  bool includeCounterparty = true,
}) {
  return models.Transaction(
    amount: amount,
    reference: reference,
    creditor: includeCounterparty && type == 'CREDIT' ? 'Friend' : null,
    receiver: includeCounterparty && type == 'DEBIT' ? 'Cafe' : null,
    time: time,
    bankId: type == 'CREDIT' ? 100 : 1,
    type: type,
    categoryId: categoryId,
    categoryIds: [categoryId],
  );
}

ReimbursementAllocation _allocation({
  required int id,
  required String expense,
  required double amount,
}) {
  final createdAt = DateTime(2026, 8, 2, 12);
  return ReimbursementAllocation(
    id: id,
    reimbursementTransactionReference: 'friend-one',
    expenseTransactionReference: expense,
    appliedAmount: amount,
    createdAt: createdAt,
    updatedAt: createdAt,
  );
}

/// Keeps one credit's links in memory, so the section can be driven without
/// a database.
class _UnlinkTestProvider extends TransactionProvider {
  final models.Transaction credit;
  final Map<String, models.Transaction> _byReference;
  List<ReimbursementAllocation> links;

  /// Why Undo can't bring a link back, when it can't.
  String? undoRefusal;

  _UnlinkTestProvider({
    required this.credit,
    required List<models.Transaction> expenses,
    required this.links,
  }) : _byReference = {
          credit.reference: credit,
          for (final expense in expenses) expense.reference: expense,
        };

  @override
  models.Transaction? transactionByReference(String? reference) =>
      _byReference[reference];

  @override
  List<ReimbursementAllocation> reimbursementsForCredit(String reference) =>
      reference == credit.reference
          ? List<ReimbursementAllocation>.unmodifiable(links)
          : const <ReimbursementAllocation>[];

  @override
  bool isReimbursementTransaction(models.Transaction transaction) =>
      transaction.reference == credit.reference;

  @override
  String categoryLabelForTransaction(
    models.Transaction transaction, {
    String uncategorizedLabel = 'Uncategorized',
  }) {
    return 'Lunch test';
  }

  @override
  Future<models.Transaction?> unlinkReimbursementAllocation(
    int allocationId,
  ) async {
    links = links.where((link) => link.id != allocationId).toList();
    notifyListeners();
    return null;
  }

  @override
  Future<models.Transaction?> restoreReimbursementAllocation(
    ReimbursementAllocation allocation, {
    models.Transaction? creditBeforeUnlink,
  }) async {
    if (undoRefusal case final reason?) throw StateError(reason);
    links = [...links, allocation]..sort((a, b) => a.id!.compareTo(b.id!));
    notifyListeners();
    return null;
  }
}

class _ReimbursementPickerTestProvider extends TransactionProvider {
  final List<models.Transaction> _testTransactions;

  _ReimbursementPickerTestProvider(this._testTransactions);

  @override
  List<models.Transaction> get allTransactions => _testTransactions;

  @override
  bool isSelfTransfer(models.Transaction transaction) => false;

  @override
  String categoryLabelForTransaction(
    models.Transaction transaction, {
    String uncategorizedLabel = 'Uncategorized',
  }) {
    return 'Lunch test';
  }

  @override
  String getBankShortName(int? bankId) => 'Cash';

  @override
  String getBankImage(int? bankId) => '';
}
