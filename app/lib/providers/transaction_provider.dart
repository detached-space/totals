import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' hide Category;
import 'package:totals/_redesign/wrapped/data/wrapped_home.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/auto_categorization.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/reimbursement_allocation.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/models/summary_models.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/category_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/reimbursement_repository.dart';
import 'package:totals/repositories/shared_expense_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/budget_alert_service.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/owned_account_transfer_service.dart';
import 'package:totals/services/widget_service.dart';
import 'package:totals/utils/account_balance_resolver.dart';
import 'package:totals/utils/account_reconciliation.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/account_sort.dart';
import 'package:totals/utils/auto_categorization_rules_share_payload.dart';
import 'package:totals/utils/category_filter_utils.dart';
import 'package:totals/utils/loan_debt_utils.dart';
import 'package:totals/utils/manual_transaction_selection.dart';
import 'package:totals/utils/reimbursement_utils.dart';
import 'package:totals/utils/sms_transaction_source.dart';
import 'package:totals/utils/text_utils.dart';
import 'package:totals/utils/transaction_amounts.dart';
import 'package:totals/utils/transaction_summary_filter.dart';

class TransactionTotals {
  final double income;
  final double expense;

  const TransactionTotals({
    required this.income,
    required this.expense,
  });

  const TransactionTotals.zero()
      : income = 0.0,
        expense = 0.0;
}

class TransactionTrendSeries {
  final List<double> incomePoints;
  final List<double> expensePoints;
  final double maxValue;
  final double totalIncome;
  final double totalExpense;
  final int days;

  const TransactionTrendSeries({
    required this.incomePoints,
    required this.expensePoints,
    required this.maxValue,
    required this.totalIncome,
    required this.totalExpense,
    required this.days,
  });

  factory TransactionTrendSeries.empty(int days) {
    return TransactionTrendSeries(
      incomePoints: List<double>.filled(days, 0),
      expensePoints: List<double>.filled(days, 0),
      maxValue: 0,
      totalIncome: 0,
      totalExpense: 0,
      days: days,
    );
  }
}

class FinancialHealthSnapshot {
  final int score;
  final int cashFlowScore;
  final int runwayScore;
  final int stabilityScore;
  final int fixedCostScore;
  final double trailingIncome;
  final double trailingExpense;
  final double savingsRate;
  final double totalBalance;
  final double averageMonthlyExpense;
  final double runwayMonths;
  final double stabilityAverageDeviation;
  final int stabilitySampleCount;
  final double categorizedCoverage;
  final double essentialBurden;

  const FinancialHealthSnapshot({
    required this.score,
    required this.cashFlowScore,
    required this.runwayScore,
    required this.stabilityScore,
    required this.fixedCostScore,
    required this.trailingIncome,
    required this.trailingExpense,
    required this.savingsRate,
    required this.totalBalance,
    required this.averageMonthlyExpense,
    required this.runwayMonths,
    required this.stabilityAverageDeviation,
    required this.stabilitySampleCount,
    required this.categorizedCoverage,
    required this.essentialBurden,
  });

  const FinancialHealthSnapshot.neutral()
      : score = 50,
        cashFlowScore = 50,
        runwayScore = 50,
        stabilityScore = 50,
        fixedCostScore = 50,
        trailingIncome = 0.0,
        trailingExpense = 0.0,
        savingsRate = 0.0,
        totalBalance = 0.0,
        averageMonthlyExpense = 0.0,
        runwayMonths = 0.0,
        stabilityAverageDeviation = 0.0,
        stabilitySampleCount = 0,
        categorizedCoverage = 0.0,
        essentialBurden = 0.0;

  double get trailingNet => trailingIncome - trailingExpense;
  bool get hasStabilityHistory => stabilitySampleCount >= 2;
  bool get usesCategoryData => categorizedCoverage >= 0.4;
}

class _StabilityHealthMetrics {
  final double score;
  final double averageDeviation;
  final int sampleCount;

  const _StabilityHealthMetrics({
    required this.score,
    required this.averageDeviation,
    required this.sampleCount,
  });
}

class _AutoCategorizationRuleImportGroup {
  final String counterparty;
  final String flow;
  final List<int> categoryIds = [];
  int? primaryCategoryId;

  _AutoCategorizationRuleImportGroup({
    required this.counterparty,
    required this.flow,
  });

  void addCategory(int categoryId, {required bool isPrimary}) {
    if (!categoryIds.contains(categoryId)) {
      categoryIds.add(categoryId);
    }
    if (isPrimary || primaryCategoryId == null) {
      primaryCategoryId = categoryId;
    }
  }
}

class TransactionProvider with ChangeNotifier {
  final TransactionRepository _transactionRepo = TransactionRepository();
  final AccountRepository _accountRepo = AccountRepository();
  final CategoryRepository _categoryRepo = CategoryRepository();
  final BankConfigService _bankConfigService = BankConfigService();
  final SharedExpenseRepository _sharedExpenseRepo = SharedExpenseRepository();
  final LoanDebtRepository _loanDebtRepo = LoanDebtRepository();
  final ReimbursementRepository _reimbursementRepo = ReimbursementRepository();
  final BudgetAlertService _budgetAlertService = BudgetAlertService();
  final AutoCategorizationService _autoCategorizationService =
      AutoCategorizationService.instance;
  final OwnedAccountTransferService _ownedAccountTransferService =
      OwnedAccountTransferService();

  List<Transaction> _transactions = [];
  List<Account> _accounts = [];
  List<Category> _categories = [];
  Map<int, Category> _categoryById = {};
  List<AutoCategorizationRule> _autoCategorizationRules = [];
  List<AutoCategoryPromptDismissal> _autoCategoryPromptDismissals = [];
  bool _autoCategorizationEnabled = true;
  Map<String, String> _selfTransferLabelByReference = {};
  Map<int, String> _bankNamesById = {
    CashConstants.bankId: CashConstants.bankName,
  };
  Map<int, String> _bankShortNamesById = {
    CashConstants.bankId: CashConstants.bankShortName,
  };
  Map<int, String> _bankImagesById = {
    CashConstants.bankId: CashConstants.bankImage,
  };

  // Summaries
  AllSummary? _summary;
  List<BankSummary> _bankSummaries = [];
  List<AccountSummary> _accountSummaries = [];
  Map<int, List<Transaction>> _unmatchedTransactionsByBank = const {};
  Map<String, List<Transaction>> _transactionsByAccount = const {};
  Map<String, AccountSummary> _accountSummaryByTransactionReference = const {};

  bool _isLoading = false;
  String _searchKey = "";
  DateTime _selectedDate = DateTime.now();

  List<Transaction> _allTransactions = [];
  Set<String> _sharedExpenseLinkedRefs = {};
  final Set<String> _sharedExpenseSharingRefs = {};
  Map<String, String> _loanDebtPersonByReference = {};
  List<ReimbursementAllocation> _reimbursementAllocations = const [];
  Map<String, List<ReimbursementAllocation>> _reimbursementsByCreditReference =
      const {};
  Map<String, List<ReimbursementAllocation>> _reimbursementsByExpenseReference =
      const {};

  // Redesign home cached metrics
  List<Transaction> _todayTransactions = [];
  List<Transaction> _monthTransactions = [];
  TransactionTotals _todayCashFlowTotals = const TransactionTotals.zero();
  TransactionTotals _weekCashFlowTotals = const TransactionTotals.zero();
  TransactionTotals _todayTotals = const TransactionTotals.zero();
  TransactionTotals _weekTotals = const TransactionTotals.zero();
  TransactionTotals _monthTotals = const TransactionTotals.zero();
  TransactionTotals _thirtyDayTotals = const TransactionTotals.zero();
  int _selfTransferCount = 0;
  String _monthlyInsight =
      'No monthly activity yet. Keep using Totals to unlock insights.';
  TransactionTrendSeries _weekTrendSeries = TransactionTrendSeries.empty(7);
  TransactionTrendSeries _monthTrendSeries = TransactionTrendSeries.empty(30);
  FinancialHealthSnapshot _financialHealth =
      const FinancialHealthSnapshot.neutral();
  int _dataVersion = 0;
  WrappedHome? _wrappedHome;
  int _wrappedHomeVersion = -1;
  bool _loadFailed = false;
  bool _reimbursementsFailed = false;
  Future<void>? _activeLoadDataFuture;
  bool _reloadQueuedWhileLoading = false;

  // Getters
  List<Transaction> get transactions => _transactions;
  List<Transaction> get allTransactions => _allTransactions;
  List<Transaction> get summaryTransactions => allTransactions
      .where((transaction) => !isExcludedFromTotals(transaction))
      .toList(growable: false);
  Set<String> get sharedExpenseLinkedRefs => _sharedExpenseLinkedRefs;
  Set<String> get sharedExpenseSharingRefs =>
      Set.unmodifiable(_sharedExpenseSharingRefs);
  List<Category> get categories => _categories;
  List<ReimbursementAllocation> get reimbursementAllocations =>
      _reimbursementAllocations;
  List<AutoCategorizationRule> get autoCategorizationRules =>
      _autoCategorizationRules;
  List<AutoCategoryPromptDismissal> get autoCategoryPromptDismissals =>
      _autoCategoryPromptDismissals;
  bool get isAutoCategorizationEnabled => _autoCategorizationEnabled;
  bool get isLoading => _isLoading;
  AllSummary? get summary => _summary;
  List<BankSummary> get bankSummaries => _bankSummaries;
  List<AccountSummary> get accountSummaries => _accountSummaries;
  List<Account> get accounts => List<Account>.unmodifiable(_accounts);
  List<Transaction> unmatchedTransactionsForBank(int bankId) =>
      List<Transaction>.unmodifiable(
        _unmatchedTransactionsByBank[bankId] ?? const <Transaction>[],
      );
  List<Transaction> transactionsForAccount(
    int bankId,
    String accountNumber,
  ) =>
      List<Transaction>.unmodifiable(
        _transactionsByAccount[_accountPartitionKey(bankId, accountNumber)] ??
            const <Transaction>[],
      );

  /// Returns the registered account that owns [transaction] using the same
  /// durable partition used by account summaries and account detail pages.
  AccountSummary? accountSummaryForTransaction(Transaction transaction) {
    return _accountSummaryByTransactionReference[transaction.reference];
  }

  DateTime get selectedDate => _selectedDate;

  bool isSharedExpenseTransaction(Transaction transaction) {
    return _sharedExpenseLinkedRefs.contains(transaction.reference.trim());
  }

  bool isSharingSharedExpenseTransaction(Transaction transaction) {
    return _sharedExpenseSharingRefs.contains(transaction.reference.trim());
  }

  void markSharedExpenseSharing(String? reference) {
    final normalized = reference?.trim();
    if (normalized == null || normalized.isEmpty) return;
    if (_sharedExpenseSharingRefs.add(normalized)) {
      notifyListeners();
    }
  }

  void unmarkSharedExpenseSharing(String? reference) {
    final normalized = reference?.trim();
    if (normalized == null || normalized.isEmpty) return;
    if (_sharedExpenseSharingRefs.remove(normalized)) {
      notifyListeners();
    }
  }

  Future<void> refreshSharedExpenseLinks() async {
    try {
      _sharedExpenseLinkedRefs = await _sharedExpenseRepo.getAllLinkedTxRefs();
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'debug: Could not refresh shared expense links: ${error.runtimeType}',
        );
      }
    } finally {
      notifyListeners();
    }
  }

  Transaction? transactionByReference(String? reference) {
    final normalized = reference?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    for (final transaction in _allTransactions) {
      if (transaction.reference == normalized) return transaction;
    }
    return null;
  }

  List<Transaction> get todayTransactions => _todayTransactions;
  List<Transaction> get monthTransactions => _monthTransactions;
  TransactionTotals get todayCashFlowTotals => _todayCashFlowTotals;
  TransactionTotals get weekCashFlowTotals => _weekCashFlowTotals;
  TransactionTotals get todayTotals => _todayTotals;
  TransactionTotals get weekTotals => _weekTotals;
  TransactionTotals get monthTotals => _monthTotals;
  TransactionTotals get thirtyDayTotals => _thirtyDayTotals;
  int get selfTransferCount => _selfTransferCount;
  String get monthlyInsight => _monthlyInsight;
  TransactionTrendSeries get weekTrendSeries => _weekTrendSeries;
  TransactionTrendSeries get monthTrendSeries => _monthTrendSeries;
  FinancialHealthSnapshot get financialHealth => _financialHealth;
  int get dataVersion => _dataVersion;
  bool get hasCompleteTotals =>
      dataVersion > 0 && !isLoading && !_loadFailed && !_reimbursementsFailed;
  WrappedHome? get wrappedHome =>
      hasCompleteTotals && _wrappedHomeVersion == dataVersion ? _wrappedHome : null;
  Map<int, String> get bankNamesById => _bankNamesById;
  Map<int, String> get bankShortNamesById => _bankShortNamesById;

  String getBankImage(int? bankId) {
    if (bankId == null) return '';
    if (bankId == CashConstants.bankId) return CashConstants.bankImage;
    return _bankImagesById[bankId] ?? '';
  }

  String getBankName(int? bankId) {
    if (bankId == null) return 'Bank';
    if (bankId == CashConstants.bankId) return CashConstants.bankName;
    return _bankNamesById[bankId] ?? 'Bank $bankId';
  }

  String getBankShortName(int? bankId) {
    if (bankId == null) return 'Bank';
    if (bankId == CashConstants.bankId) return CashConstants.bankShortName;
    return _bankShortNamesById[bankId] ?? 'Bank $bankId';
  }

  String _normalizedSortText(String value) => value.trim().toLowerCase();

  int _compareCashFirst(int aBankId, int bBankId) {
    final aIsCash = aBankId == CashConstants.bankId;
    final bIsCash = bBankId == CashConstants.bankId;
    if (aIsCash == bIsCash) return 0;
    return aIsCash ? -1 : 1;
  }

  int _compareBankSummaries(BankSummary a, BankSummary b) {
    final cashComparison = _compareCashFirst(a.bankId, b.bankId);
    if (cashComparison != 0) return cashComparison;

    final nameComparison = _normalizedSortText(
      getBankName(a.bankId),
    ).compareTo(_normalizedSortText(getBankName(b.bankId)));
    if (nameComparison != 0) return nameComparison;

    return a.bankId.compareTo(b.bankId);
  }

  int _compareAccountSummaries(AccountSummary a, AccountSummary b) {
    return compareAccountDisplayFields(
      leftBankId: a.bankId,
      rightBankId: b.bankId,
      leftHolderName: a.accountHolderName,
      rightHolderName: b.accountHolderName,
      leftAccountNumber: a.accountNumber,
      rightAccountNumber: b.accountNumber,
      bankNameForId: getBankShortName,
    );
  }

  Category? getCategoryById(int? id) {
    if (id == null) return null;
    return _categoryById[id];
  }

  List<Category> categoriesForTransaction(Transaction transaction) {
    final categories = <Category>[];
    for (final categoryId in transaction.selectedCategoryIds) {
      final category = getCategoryById(categoryId);
      if (category != null) {
        categories.add(category);
      }
    }
    return categories;
  }

  String categoryLabelForTransaction(
    Transaction transaction, {
    String uncategorizedLabel = 'Uncategorized',
  }) {
    final categories = categoriesForTransaction(transaction);
    if (categories.isEmpty) return uncategorizedLabel;
    final primaryLabel = categories.first.name.trim();
    if (primaryLabel.isEmpty) return uncategorizedLabel;
    final extraCount = categories.length - 1;
    if (extraCount <= 0) return primaryLabel;
    return '$primaryLabel +$extraCount';
  }

  String? loanDebtPersonNameForTransaction(Transaction transaction) {
    final normalizedReference = transaction.reference.trim();
    if (normalizedReference.isEmpty) return null;

    final appliesToLoanDebt = categoriesForTransaction(transaction).any(
      (category) =>
          isLoanDebtCategory(category) || isRepaymentCategory(category),
    );
    if (!appliesToLoanDebt) return null;

    final personName = _loanDebtPersonByReference[normalizedReference]?.trim();
    return personName == null || personName.isEmpty ? null : personName;
  }

  List<AutoCategorizationRule> autoCategorizationRulesForFlow(String flow) {
    final normalizedFlow = _autoCategorizationService.normalizeFlow(flow);
    final rules = _autoCategorizationRules
        .where((rule) => rule.flow == normalizedFlow)
        .where((rule) => _categoryById.containsKey(rule.categoryId))
        .toList(growable: false);
    rules.sort(
      (a, b) => a.counterparty.toLowerCase().compareTo(
            b.counterparty.toLowerCase(),
          ),
    );
    rules.sort((a, b) {
      if (a.counterparty.toLowerCase() != b.counterparty.toLowerCase()) {
        return a.counterparty.toLowerCase().compareTo(
              b.counterparty.toLowerCase(),
            );
      }
      if (a.isPrimary != b.isPrimary) {
        return a.isPrimary ? -1 : 1;
      }
      return a.categoryId.compareTo(b.categoryId);
    });
    return rules;
  }

  List<AutoCategoryPromptDismissal> autoCategoryPromptDismissalsForFlow(
    String flow,
  ) {
    final normalizedFlow = _autoCategorizationService.normalizeFlow(flow);
    final dismissals = _autoCategoryPromptDismissals
        .where((dismissal) => dismissal.flow == normalizedFlow)
        .toList(growable: false);
    dismissals.sort(
      (a, b) => a.counterparty.toLowerCase().compareTo(
            b.counterparty.toLowerCase(),
          ),
    );
    return dismissals;
  }

  String autoCategorizationFlowForTransaction(Transaction transaction) {
    return _autoCategorizationService.flowForTransactionType(transaction.type);
  }

  List<AutoCategorizationRule> autoCategorizationRulesForTransaction(
    Transaction transaction,
  ) {
    final counterparty = resolvePrimaryCounterparty(transaction);
    if (counterparty == null) return const [];

    final normalizedCounterparty =
        _autoCategorizationService.normalizeCounterparty(counterparty);
    final flow = autoCategorizationFlowForTransaction(transaction);
    final rules = _autoCategorizationRules
        .where((rule) => rule.flow == flow)
        .where((rule) => rule.normalizedCounterparty == normalizedCounterparty)
        .where((rule) => _categoryById.containsKey(rule.categoryId))
        .toList(growable: false);
    rules.sort((a, b) {
      if (a.isPrimary != b.isPrimary) {
        return a.isPrimary ? -1 : 1;
      }
      return a.categoryId.compareTo(b.categoryId);
    });
    return rules;
  }

  List<int> autoCategorizationCategoryIdsForTransaction(
    Transaction transaction,
  ) {
    final ids = <int>[];
    for (final rule in autoCategorizationRulesForTransaction(transaction)) {
      if (rule.categoryId <= 0 || ids.contains(rule.categoryId)) continue;
      ids.add(rule.categoryId);
    }
    return ids;
  }

  AutoCategorizationRule? findAutoCategorizationRuleForTransaction(
    Transaction transaction,
  ) {
    final rules = autoCategorizationRulesForTransaction(transaction);
    if (rules.isEmpty) return null;
    for (final rule in rules) {
      if (rule.isPrimary) return rule;
    }
    return rules.first;
  }

  bool canConfigureAutoCategorizationForTransaction(Transaction transaction) {
    if (!_autoCategorizationEnabled) return false;
    if (_isSelfTransfer(transaction)) return false;
    return resolvePrimaryCounterparty(transaction) != null;
  }

  String? getSelfTransferLabel(Transaction transaction) {
    final existing = _selfTransferLabelByReference[transaction.reference];
    if (existing != null) return existing;
    if (_isManualSelfCategory(transaction)) {
      return transaction.type == 'CREDIT' ? 'from self' : 'to self';
    }
    return null;
  }

  bool isSelfTransfer(Transaction transaction) {
    return _isSelfTransfer(transaction);
  }

  List<int> categoryIdsForFiltering(Transaction transaction) {
    final categoryIds = transaction.selectedCategoryIds.toSet();
    if (!_isSelfTransfer(transaction)) {
      return List<int>.unmodifiable(categoryIds);
    }

    final transactionFlow = switch (transaction.type?.trim().toUpperCase()) {
      'CREDIT' => 'income',
      'DEBIT' => 'expense',
      _ => null,
    };
    for (final category in _categories) {
      final categoryId = category.id;
      if (categoryId == null || !isSelfCategoryFilter(category)) continue;
      if (transactionFlow != null &&
          category.flow.trim().toLowerCase() != transactionFlow) {
        continue;
      }
      categoryIds.add(categoryId);
    }
    return List<int>.unmodifiable(categoryIds);
  }

  bool matchesCategoryFilterSelection(
    Transaction transaction,
    Iterable<int?> selectedCategoryIds,
  ) {
    final isSelfTransfer = _isSelfTransfer(transaction);
    final normalizedSelection = selectedCategoryIds
        .map((categoryId) => categoryId ?? uncategorizedCategoryFilterId)
        .toSet();
    return matchesTransactionCategoryFilters(
      transaction,
      normalizedSelection,
      effectiveCategoryIds: categoryIdsForFiltering(transaction),
      hasDerivedCategory: isSelfTransfer,
    );
  }

  bool isReimbursementTransaction(Transaction transaction) {
    final reference = transaction.reference.trim();
    if (reference.isNotEmpty &&
        (_reimbursementsByCreditReference[reference]?.isNotEmpty ?? false)) {
      return true;
    }
    return transaction.selectedCategoryIds.any((categoryId) {
      final category = _categoryById[categoryId];
      return category != null && isReimbursementCategory(category);
    });
  }

  List<ReimbursementAllocation> reimbursementsForCredit(
    String reference,
  ) {
    return _reimbursementsByCreditReference[reference.trim()] ??
        const <ReimbursementAllocation>[];
  }

  List<ReimbursementAllocation> reimbursementsForExpense(
    String reference,
  ) {
    return _reimbursementsByExpenseReference[reference.trim()] ??
        const <ReimbursementAllocation>[];
  }

  double allocatedReimbursementAmount(Transaction transaction) {
    return reimbursementsForCredit(transaction.reference).fold<double>(
      0.0,
      (sum, allocation) => sum + allocation.appliedAmount,
    );
  }

  double reimbursedExpenseAmount(Transaction transaction) {
    return reimbursementsForExpense(transaction.reference).fold<double>(
      0.0,
      (sum, allocation) => sum + allocation.appliedAmount,
    );
  }

  bool isReimbursedExpense(Transaction transaction) {
    return transaction.type == 'DEBIT' &&
        reimbursedExpenseAmount(transaction) > 0;
  }

  bool isExcludedFromTotals(Transaction transaction) {
    return isMiscTransaction(transaction, getCategoryById: getCategoryById);
  }

  double incomeAmountForTransaction(Transaction transaction) {
    if (isExcludedFromTotals(transaction)) return 0.0;
    if (transaction.type != 'CREDIT') return 0.0;
    return transactionIncomeAmount(
      transaction,
      isSelfTransfer: _isSelfTransfer(transaction),
      excludeFromIncome: isReimbursementTransaction(transaction),
    );
  }

  double netExpenseAmountForTransaction(Transaction transaction) {
    if (isExcludedFromTotals(transaction)) return 0.0;
    return transactionNetExpenseAmount(
      transaction,
      isSelfTransfer: _isSelfTransfer(transaction),
      reimbursedAmount: reimbursedExpenseAmount(transaction),
    );
  }

  double budgetExpenseAmountForTransaction(Transaction transaction) {
    if (isExcludedFromTotals(transaction)) return 0.0;
    return transactionNetExpenseAmount(
      transaction,
      isSelfTransfer: false,
      reimbursedAmount: reimbursedExpenseAmount(transaction),
    );
  }

  Map<int?, double> categoryAmountsForTransaction(Transaction transaction) {
    if (isExcludedFromTotals(transaction)) return const <int?, double>{};
    final total = transaction.type == 'CREDIT'
        ? incomeAmountForTransaction(transaction)
        : transaction.type == 'DEBIT'
            ? netExpenseAmountForTransaction(transaction)
            : transaction.amount.abs();
    return transaction.categoryAmounts(totalAmount: total);
  }

  Map<int?, double> categoryAmountsForSelection(
    Transaction transaction,
    Iterable<int?> selectedCategoryIds,
  ) {
    final selected = selectedCategoryIds
        .map(
          (categoryId) =>
              categoryId == uncategorizedCategoryFilterId ? null : categoryId,
        )
        .toSet();
    final amounts = categoryAmountsForTransaction(transaction);
    if (selected.isEmpty) return amounts;

    final selectedAmounts = <int?, double>{
      for (final entry in amounts.entries)
        if (selected.contains(entry.key)) entry.key: entry.value,
    };
    if (selectedAmounts.isNotEmpty) {
      return Map<int?, double>.unmodifiable(selectedAmounts);
    }

    // Transactions created before exact allocations were available (or kept
    // intentionally unsplit) can still have several category tags. Their
    // amount is indivisible, so a matching tag contributes the full amount
    // once rather than disappearing or being counted once per tag.
    if (!transaction.hasCategorySplit) {
      final matchingCategoryId =
          transaction.selectedCategoryIds.where(selected.contains).firstOrNull;
      if (matchingCategoryId != null) {
        final total = amounts.values.fold<double>(
          0.0,
          (sum, amount) => sum + amount,
        );
        if (total > 0) {
          return Map<int?, double>.unmodifiable(<int?, double>{
            matchingCategoryId: total,
          });
        }
      }
    }

    if (!_isSelfTransfer(transaction)) {
      return const <int?, double>{};
    }

    // Self-transfer categories are derived at filter time and may not be
    // stored on the transaction itself. Attribute the full eligible amount to
    // the matching derived category so filtered analytics stay consistent
    // with the filter result.
    final effectiveCategoryIds = categoryIdsForFiltering(transaction).toSet();
    final derivedCategoryId = selected
        .whereType<int>()
        .where((id) => id > 0 && effectiveCategoryIds.contains(id))
        .firstOrNull;
    if (derivedCategoryId == null) return const <int?, double>{};

    final total = amounts.values.fold<double>(
      0.0,
      (sum, amount) => sum + amount,
    );
    if (total <= 0) return const <int?, double>{};
    return Map<int?, double>.unmodifiable(<int?, double>{
      derivedCategoryId: total,
    });
  }

  double amountForCategorySelection(
    Transaction transaction,
    Iterable<int?> selectedCategoryIds,
  ) {
    return categoryAmountsForSelection(transaction, selectedCategoryIds)
        .values
        .fold<double>(0.0, (sum, amount) => sum + amount);
  }

  Future<void> refreshReimbursements() async {
    await _reloadReimbursementState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<Transaction?> unlinkReimbursementAllocation(int allocationId) async {
    final updated =
        await _transactionRepo.unlinkReimbursementAllocation(allocationId);
    return _applyReimbursementLinkChange(updated);
  }

  /// Undoes [unlinkReimbursementAllocation]. Pass the credit as it was before
  /// the unlink so a reimbursement category it took off comes back.
  Future<Transaction?> restoreReimbursementAllocation(
    ReimbursementAllocation allocation, {
    Transaction? creditBeforeUnlink,
  }) async {
    final updated = await _transactionRepo.restoreReimbursementAllocation(
      allocation,
      creditBeforeUnlink: creditBeforeUnlink,
    );
    return _applyReimbursementLinkChange(updated);
  }

  /// [updated] is the credit, when the link change also changed its
  /// categories.
  Future<Transaction?> _applyReimbursementLinkChange(
    Transaction? updated,
  ) async {
    if (updated != null) {
      _replaceTransactionLocally(updated);
    }
    await _reloadReimbursementState();
    if (updated == null) {
      _dataVersion += 1;
      notifyListeners();
      return null;
    }

    await _recomputeAfterTransactionMutation();
    unawaited(WidgetService.refreshExpenseWidget());
    return updated;
  }

  bool isDetectedSelfTransfer(Transaction transaction) {
    return _selfTransferLabelByReference.containsKey(transaction.reference);
  }

  bool _isSelfTransfer(Transaction transaction) {
    return isDetectedSelfTransfer(transaction) ||
        _isManualSelfCategory(transaction);
  }

  bool _isManualSelfCategory(Transaction transaction) {
    final category = _categoryById[transaction.categoryId];
    if (category == null) return false;
    return category.name.trim().toLowerCase() == 'self';
  }

  Future<void> loadData() {
    final existing = _activeLoadDataFuture;
    if (existing != null) {
      _reloadQueuedWhileLoading = true;
      return existing;
    }

    final future = _loadDataUntilSettled();
    _activeLoadDataFuture = future;
    future.whenComplete(() {
      if (identical(_activeLoadDataFuture, future)) {
        _activeLoadDataFuture = null;
      }
    });
    return future;
  }

  /// Joins an in-flight initial load without scheduling another full pass.
  /// Mutation paths should keep calling [loadData] so changes made during an
  /// active load still queue a refresh.
  Future<void> ensureDataLoaded() {
    if (_dataVersion > 0) return Future<void>.value();
    return _activeLoadDataFuture ?? loadData();
  }

  Future<void> _loadDataUntilSettled() async {
    do {
      _reloadQueuedWhileLoading = false;
      await _loadDataInternal();
    } while (_reloadQueuedWhileLoading);
  }

  Future<void> _loadDataInternal() async {
    _isLoading = true;
    notifyListeners();

    try {
      _accounts = await _accountRepo.getAccounts();
      // print all the accounts
      debugPrint("debug: Accounts: ${_accounts.length}");

      await _categoryRepo.ensureSeeded();
      _categories = await _categoryRepo.getCategories();
      _categoryById = {
        for (final c in _categories)
          if (c.id != null) c.id!: c,
      };
      await _reloadAutoCategorizationState();

      _allTransactions = await _transactionRepo.getTransactions();
      await _reloadReimbursementState();
      try {
        _sharedExpenseLinkedRefs =
            await _sharedExpenseRepo.getAllLinkedTxRefs();
      } catch (error) {
        if (kDebugMode) {
          debugPrint(
            'debug: Could not load shared expense links: ${error.runtimeType}',
          );
        }
        _sharedExpenseLinkedRefs = {};
      }
      await _refreshLoanDebtPeople();
      debugPrint("debug: Transactions: ${_allTransactions.length}");

      final banks = await _bankConfigService.getBanks();
      _bankNamesById = {
        CashConstants.bankId: CashConstants.bankName,
        for (final bank in banks) bank.id: bank.name,
      };
      _bankShortNamesById = {
        CashConstants.bankId: CashConstants.bankShortName,
        for (final bank in banks) bank.id: bank.shortName,
      };
      _bankImagesById = {
        CashConstants.bankId: CashConstants.bankImage,
        for (final bank in banks) bank.id: bank.image,
      };
      _rebuildSelfTransferLabels(_allTransactions, banks);

      await _calculateSummaries(_allTransactions);
      _filterTransactions(_allTransactions);
      _recomputeRedesignHomeMetrics(_allTransactions);
      _dataVersion += 1;
      _loadFailed = false;
    } catch (e) {
      _loadFailed = true;
      debugPrint("debug: Error loading data: ${e.runtimeType}");
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _refreshLoanDebtPeople() async {
    try {
      final entries = await _loanDebtRepo.getEntries();
      final repayments = await _loanDebtRepo.getRepayments();
      _loanDebtPersonByReference = _buildLoanDebtPersonLabels(
        entries: entries,
        repayments: repayments,
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'debug: Could not load loan/debt person labels: ${error.runtimeType}',
        );
      }
      _loanDebtPersonByReference = {};
    }
  }

  Future<void> _reloadReimbursementState() async {
    try {
      final allocations = await _reimbursementRepo.getAllocations();
      final byCredit = <String, List<ReimbursementAllocation>>{};
      final byExpense = <String, List<ReimbursementAllocation>>{};
      for (final allocation in allocations) {
        final credit = allocation.reimbursementTransactionReference.trim();
        final expense = allocation.expenseTransactionReference.trim();
        if (credit.isNotEmpty) {
          byCredit
              .putIfAbsent(
                credit,
                () => <ReimbursementAllocation>[],
              )
              .add(allocation);
        }
        if (expense.isNotEmpty) {
          byExpense
              .putIfAbsent(
                expense,
                () => <ReimbursementAllocation>[],
              )
              .add(allocation);
        }
      }
      _reimbursementAllocations =
          List<ReimbursementAllocation>.unmodifiable(allocations);
      _reimbursementsByCreditReference =
          Map<String, List<ReimbursementAllocation>>.unmodifiable({
        for (final entry in byCredit.entries)
          entry.key: List<ReimbursementAllocation>.unmodifiable(entry.value),
      });
      _reimbursementsByExpenseReference =
          Map<String, List<ReimbursementAllocation>>.unmodifiable({
        for (final entry in byExpense.entries)
          entry.key: List<ReimbursementAllocation>.unmodifiable(entry.value),
      });
      _reimbursementsFailed = false;
    } catch (error) {
      _reimbursementsFailed = true;
      if (kDebugMode) {
        debugPrint(
          'debug: Could not load reimbursements: ${error.runtimeType}',
        );
      }
      _reimbursementAllocations = const [];
      _reimbursementsByCreditReference = const {};
      _reimbursementsByExpenseReference = const {};
    }
  }

  Map<String, String> _buildLoanDebtPersonLabels({
    required List<LoanDebtEntry> entries,
    required List<LoanDebtRepayment> repayments,
  }) {
    final personByReference = <String, String>{};
    final personByLoanReference = <String, String>{};

    for (final entry in entries) {
      final reference = entry.transactionReference.trim();
      final personName = entry.personName.trim();
      if (reference.isEmpty || personName.isEmpty) continue;
      personByReference[reference] = personName;
      personByLoanReference[reference] = personName;
    }

    for (final repayment in repayments) {
      final repaymentReference = repayment.repaymentTransactionReference.trim();
      final loanDebtReference = repayment.loanDebtTransactionReference.trim();
      if (repaymentReference.isEmpty || loanDebtReference.isEmpty) continue;

      final personName = personByLoanReference[loanDebtReference]?.trim();
      if (personName == null || personName.isEmpty) continue;
      personByReference[repaymentReference] = personName;
    }

    return personByReference;
  }

  void updateSearchKey(String key) {
    _searchKey = key;
    loadData(); // Reload to re-filter
  }

  void updateDate(DateTime date) {
    _selectedDate = date;
    loadData();
  }

  Future<void> _calculateSummaries(List<Transaction> allTransactions) async {
    final banks = await _bankConfigService.getBanks();
    final banksById = <int, Bank>{
      CashConstants.bankId: Bank(
        id: CashConstants.bankId,
        name: CashConstants.bankName,
        shortName: CashConstants.bankShortName,
        codes: const <String>[],
        image: CashConstants.bankImage,
        colors: CashConstants.bankColors,
      ),
      for (final bank in banks) bank.id: bank,
    };

    // Group accounts by bank
    final groupedAccounts = <int, List<Account>>{};
    for (final account in _accounts) {
      groupedAccounts.putIfAbsent(account.bank, () => <Account>[]).add(account);
    }

    // Bank totals retain every transaction for a registered bank, including
    // rows whose account ownership is still ambiguous. Account totals below
    // use the centralized resolver so those rows are never counted twice.
    final validTransactions = allTransactions
        .where((transaction) =>
            transaction.bankId != null &&
            groupedAccounts.containsKey(transaction.bankId))
        .toList(growable: false);

    final resolvedAccountBalances = <String, double>{};
    final resolvedOwners = <Transaction, Account?>{};
    final unmatchedTransactionsByBank = <int, List<Transaction>>{};
    final transactionsByAccount = <String, List<Transaction>>{};
    final accountSummaryByTransactionReference = <String, AccountSummary>{};

    for (final transaction in validTransactions) {
      final bankId = transaction.bankId;
      if (bankId == null) continue;
      final bank = banksById[bankId];
      final bankAccounts = groupedAccounts[bankId] ?? const <Account>[];
      final owner = bank == null
          ? null
          : resolveTransactionOwnership(
              transaction: transaction,
              bank: bank,
              accounts: bankAccounts,
            );
      resolvedOwners[transaction] = owner;
      if (owner == null) {
        unmatchedTransactionsByBank
            .putIfAbsent(bankId, () => <Transaction>[])
            .add(transaction);
      }
    }
    _unmatchedTransactionsByBank = {
      for (final entry in unmatchedTransactionsByBank.entries)
        entry.key: List<Transaction>.unmodifiable(entry.value),
    };

    // Calculate Account Summaries
    _accountSummaries = _accounts.map((account) {
      final bank = banksById[account.bank];
      final accountTransactions = validTransactions.where((transaction) {
        if (transaction.bankId != account.bank) return false;
        if (bank == null) return false;
        final owner = resolvedOwners[transaction];
        return owner != null &&
            registeredAccountNumbersMatch(
              bank,
              owner.accountNumber,
              account.accountNumber,
            );
      }).toList(growable: false);
      transactionsByAccount[_accountPartitionKey(
        account.bank,
        account.accountNumber,
      )] = List<Transaction>.unmodifiable(accountTransactions);

      debugPrint(
        "debug: Account Transactions: ${accountTransactions.length}",
      );

      double totalDebit = 0.0;
      double totalCredit = 0.0;
      double cashBalance = 0.0;
      double transferIn = 0.0;
      double transferOut = 0.0;
      double feesAndVat = 0.0;
      var totalTransactions = 0;
      for (var t in accountTransactions) {
        cashBalance += transactionBalanceDelta(t);
        if (isExcludedFromTotals(t)) continue;
        totalTransactions += 1;
        final isSelfTransfer = _isSelfTransfer(t);
        final feeAmount = transactionFeeAmount(t);
        if (t.type == 'DEBIT') {
          feesAndVat += feeAmount;
        }
        totalCredit += incomeAmountForTransaction(t);
        totalDebit += netExpenseAmountForTransaction(t);
        if (isSelfTransfer && t.type == 'CREDIT') {
          transferIn += t.amount.abs();
        } else if (isSelfTransfer && t.type == 'DEBIT') {
          transferOut += t.amount.abs();
        }
      }

      final reconciliation = account.bank == CashConstants.bankId
          ? null
          : reconcileAccountTransactions(accountTransactions);

      final isCashAccount = account.bank == CashConstants.bankId;
      final accountBalance = resolveDisplayedAccountBalance(
        account: account,
        accountTransactions: accountTransactions,
        cashBalanceDelta: cashBalance,
        isCashAccount: isCashAccount,
      );
      resolvedAccountBalances[accountBalanceResolverKey(account)] =
          accountBalance;

      final summary = AccountSummary(
        bankId: account.bank,
        accountNumber: account.accountNumber,
        accountHolderName: account.accountHolderName,
        totalTransactions: totalTransactions.toDouble(),
        totalCredit: totalCredit,
        totalDebit: totalDebit,
        settledBalance: account.settledBalance ?? 0.0,
        balance: accountBalance,
        pendingCredit: account.pendingCredit ?? 0.0,
        includeInTotals: account.includeInTotals,
        isDormant: account.isDormant,
        isDefault: account.isDefault,
        transferIn: transferIn,
        transferOut: transferOut,
        feesAndVat: feesAndVat,
        reconciliationOpeningBalance: reconciliation?.openingBalance,
        reconciliationClosingBalance: reconciliation?.closingBalance,
        reconciliationExpectedClosingBalance:
            reconciliation?.expectedClosingBalance,
        unreconciledAdjustment: reconciliation?.adjustment ?? 0.0,
        reconciliationMismatchCount: reconciliation?.mismatchCount ?? 0,
        reconciliationTransactionReferences:
            reconciliation?.mismatchedTransactionReferences.toList(
                  growable: false,
                ) ??
                const <String>[],
        reconciliationMismatchPeriods: reconciliation?.mismatchPeriods ??
            const <ReconciliationMismatchPeriod>[],
      );
      for (final transaction in accountTransactions) {
        accountSummaryByTransactionReference[transaction.reference] = summary;
      }
      return summary;
    }).toList();
    _transactionsByAccount = Map<String, List<Transaction>>.unmodifiable(
      transactionsByAccount,
    );
    _accountSummaryByTransactionReference =
        Map<String, AccountSummary>.unmodifiable(
      accountSummaryByTransactionReference,
    );
    _accountSummaries.sort(_compareAccountSummaries);

    // Calculate Bank Summaries
    _bankSummaries = groupedAccounts.entries.map((entry) {
      final bankId = entry.key;
      final accounts = entry.value;

      // Filter transactions for this bank (using valid transactions only)
      final bankTransactions =
          validTransactions.where((t) => t.bankId == bankId).toList();
      final bankAccountSummaries = _accountSummaries
          .where((summary) => summary.bankId == bankId)
          .toList(growable: false);
      final totalDebit = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.totalDebit,
      );
      final totalCredit = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.totalCredit,
      );
      final transferIn = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.transferIn,
      );
      final transferOut = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.transferOut,
      );
      final feesAndVat = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.feesAndVat,
      );
      final unreconciledAdjustment = bankAccountSummaries.fold<double>(
        0.0,
        (sum, summary) => sum + summary.unreconciledAdjustment,
      );
      final reconciliationMismatchCount = bankAccountSummaries.fold<int>(
        0,
        (sum, summary) => sum + summary.reconciliationMismatchCount,
      );
      final reconciliationTransactionReferences = <String>{
        for (final summary in bankAccountSummaries)
          ...summary.reconciliationTransactionReferences,
      }.toList(growable: false);
      final reconciliationMismatchPeriods = <ReconciliationMismatchPeriod>[
        for (final summary in bankAccountSummaries)
          ...summary.reconciliationMismatchPeriods,
      ];
      final cashBalance = bankTransactions.fold<double>(
        0.0,
        (sum, transaction) => sum + transactionBalanceDelta(transaction),
      );

      double settledBalance =
          accounts.fold(0.0, (sum, a) => sum + (a.settledBalance ?? 0.0));
      double pendingCredit =
          accounts.fold(0.0, (sum, a) => sum + (a.pendingCredit ?? 0.0));
      final isCashBank = bankId == CashConstants.bankId;
      final includedAccounts = accounts
          .where((account) => account.includeInTotals && !account.isDormant)
          .toList();
      final totalBalance = isCashBank
          ? includedAccountBalanceTotal(accounts: includedAccounts) +
              (includedAccounts.isEmpty ? 0.0 : cashBalance)
          : includedAccountBalanceTotal(
              accounts: includedAccounts,
              resolvedBalances: resolvedAccountBalances,
            );

      return BankSummary(
        bankId: bankId,
        totalCredit: totalCredit,
        totalDebit: totalDebit,
        settledBalance: settledBalance,
        pendingCredit: pendingCredit,
        totalBalance: totalBalance,
        accountCount: accounts.length,
        hasAccountsIncludedInTotalBalance: includedAccounts.isNotEmpty,
        transferIn: transferIn,
        transferOut: transferOut,
        feesAndVat: feesAndVat,
        unreconciledAdjustment: unreconciledAdjustment,
        reconciliationMismatchCount: reconciliationMismatchCount,
        reconciliationTransactionReferences:
            reconciliationTransactionReferences,
        reconciliationMismatchPeriods: reconciliationMismatchPeriods,
      );
    }).toList();
    _bankSummaries.sort(_compareBankSummaries);

    // Calculate AllSummary
    double grandTotalCredit =
        _bankSummaries.fold(0.0, (sum, b) => sum + b.totalCredit);
    double grandTotalDebit =
        _bankSummaries.fold(0.0, (sum, b) => sum + b.totalDebit);
    double grandTotalBalance = _bankSummaries.fold<double>(
      0.0,
      (sum, bank) => sum + bank.totalBalance,
    );
    final grandTransferIn =
        _bankSummaries.fold<double>(0.0, (sum, bank) => sum + bank.transferIn);
    final grandTransferOut = _bankSummaries.fold<double>(
      0.0,
      (sum, bank) => sum + bank.transferOut,
    );
    final grandFeesAndVat = _bankSummaries.fold<double>(
      0.0,
      (sum, bank) => sum + bank.feesAndVat,
    );
    final grandUnreconciledAdjustment = _bankSummaries.fold<double>(
      0.0,
      (sum, bank) => sum + bank.unreconciledAdjustment,
    );
    final grandReconciliationMismatchCount = _bankSummaries.fold<int>(
      0,
      (sum, bank) => sum + bank.reconciliationMismatchCount,
    );
    final grandReconciliationTransactionReferences = <String>{
      for (final bank in _bankSummaries)
        ...bank.reconciliationTransactionReferences,
    }.toList(growable: false);
    final grandReconciliationMismatchPeriods = <ReconciliationMismatchPeriod>[
      for (final bank in _bankSummaries) ...bank.reconciliationMismatchPeriods,
    ];

    _summary = AllSummary(
      totalCredit: grandTotalCredit,
      totalDebit: grandTotalDebit,
      banks: groupedAccounts.length,
      accounts: _accounts.length,
      totalBalance: grandTotalBalance,
      transferIn: grandTransferIn,
      transferOut: grandTransferOut,
      feesAndVat: grandFeesAndVat,
      unreconciledAdjustment: grandUnreconciledAdjustment,
      reconciliationMismatchCount: grandReconciliationMismatchCount,
      reconciliationTransactionReferences:
          grandReconciliationTransactionReferences,
      reconciliationMismatchPeriods: grandReconciliationMismatchPeriods,
    );
  }

  static String _accountPartitionKey(int bankId, String accountNumber) {
    return '$bankId:${accountNumber.trim()}';
  }

  void _filterTransactions(List<Transaction> allTransactions) {
    // Filter by date and search key
    // Normalize selected date to start of day for comparison
    DateTime selectedDateStart = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );

    _transactions = allTransactions.where((t) {
      if (t.time == null) return false;

      // Parse ISO8601 date string
      try {
        DateTime? transactionDate;
        if (t.time!.contains('T')) {
          // ISO8601 format: "2024-01-15T10:30:00.000Z"
          transactionDate = DateTime.parse(t.time!);
        } else {
          // Try other formats if needed
          transactionDate = DateTime.tryParse(t.time!);
        }

        if (transactionDate == null) return false;

        // Normalize transaction date to start of day for comparison
        DateTime transactionDateStart = DateTime(
          transactionDate.year,
          transactionDate.month,
          transactionDate.day,
        );

        // Compare dates (ignoring time)
        bool dateMatch =
            transactionDateStart.isAtSameMomentAs(selectedDateStart);
        if (!dateMatch) return false;
      } catch (e) {
        debugPrint(
          "debug: Error parsing a transaction date: ${e.runtimeType}",
        );
        return false;
      }

      if (_searchKey.isEmpty) return true;

      return (t.creditor?.toLowerCase().contains(_searchKey.toLowerCase()) ??
              false) ||
          (t.receiver?.toLowerCase().contains(_searchKey.toLowerCase()) ??
              false) ||
          (t.note?.toLowerCase().contains(_searchKey.toLowerCase()) ?? false) ||
          (t.reference.toLowerCase().contains(_searchKey.toLowerCase()));
    }).toList();
  }

  Transaction? _replaceTransactionLocally(Transaction updated) {
    Transaction? previous;

    List<Transaction> replaceInList(List<Transaction> source) {
      return source.map((transaction) {
        if (transaction.reference != updated.reference) return transaction;
        previous ??= transaction;
        return updated;
      }).toList();
    }

    _allTransactions = replaceInList(_allTransactions);
    _transactions = replaceInList(_transactions);
    _todayTransactions = replaceInList(_todayTransactions);
    _monthTransactions = replaceInList(_monthTransactions);
    return previous;
  }

  /// [_replaceTransactionLocally] for many at once. Returns them as they were.
  List<Transaction> _replaceTransactionsLocally(Iterable<Transaction> updates) {
    final byReference = <String, Transaction>{
      for (final updated in updates) updated.reference: updated,
    };
    final previous = _allTransactions
        .where((transaction) => byReference.containsKey(transaction.reference))
        .toList(growable: false);
    List<Transaction> replaceInList(List<Transaction> source) => [
          for (final transaction in source)
            byReference[transaction.reference] ?? transaction,
        ];

    _allTransactions = replaceInList(_allTransactions);
    _transactions = replaceInList(_transactions);
    _todayTransactions = replaceInList(_todayTransactions);
    _monthTransactions = replaceInList(_monthTransactions);
    return previous;
  }

  void _notifyOptimisticChange() {
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> _reloadAutoCategorizationState() async {
    _autoCategorizationEnabled = await NotificationSettingsService.instance
        .isAutoCategorizationEnabled();
    _autoCategorizationRules = await _autoCategorizationService.getRules();
    _autoCategoryPromptDismissals =
        await _autoCategorizationService.getDismissals();
  }

  Future<void> _recomputeAfterTransactionMutation() async {
    _rebuildSelfTransferLabels(
      _allTransactions,
      await _bankConfigService.getBanks(),
    );
    await _calculateSummaries(_allTransactions);
    _filterTransactions(_allTransactions);
    _recomputeRedesignHomeMetrics(_allTransactions);
    _dataVersion += 1;
    notifyListeners();
  }

  void _rebuildSelfTransferLabels(
    List<Transaction> transactions,
    List<Bank> banks,
  ) {
    final labels = <String, String>{};
    final matches = _ownedAccountTransferService.findMatches(
      transactions: transactions,
      banks: banks,
      accounts: _accounts,
    );
    for (final match in matches) {
      labels[match.debitTransaction.reference] = 'to self';
      labels[match.creditTransaction.reference] = 'from self';
    }
    labels.addAll(_buildCashTransferLabels(transactions));
    _selfTransferLabelByReference = labels;
  }

  Map<String, String> _buildCashTransferLabels(
    List<Transaction> transactions,
  ) {
    final labels = <String, String>{};
    final byReference = {
      for (final transaction in transactions)
        transaction.reference: transaction,
    };

    for (final transaction in transactions) {
      if (transaction.bankId != CashConstants.bankId) continue;
      final reference = transaction.reference;
      if (!reference.startsWith(CashConstants.atmReferencePrefix)) continue;

      final linkedReference =
          reference.substring(CashConstants.atmReferencePrefix.length);
      if (!byReference.containsKey(linkedReference)) continue;

      labels[reference] = 'from self';
      labels[linkedReference] = 'to self';
    }

    return labels;
  }

  void _recomputeRedesignHomeMetrics(List<Transaction> transactions) {
    final now = DateTime.now();
    final wrapped = WrappedHome.start(
      now,
      transactions.firstOrNull?.profileId ?? _accounts.firstOrNull?.profileId,
    );
    final salaryId = wrapped == null
        ? null
        : _categories
            .where((c) => c.builtInKey == 'income_salary')
            .firstOrNull
            ?.id;
    final todayStart = DateTime(now.year, now.month, now.day);
    final tomorrowStart = todayStart.add(const Duration(days: 1));
    // Rolling 7-day window (today + previous 6 days).
    final weekStart = todayStart.subtract(const Duration(days: 6));
    final monthStart = DateTime(now.year, now.month, 1);
    final nextMonthStart = DateTime(now.year, now.month + 1, 1);
    final last30Start = todayStart.subtract(const Duration(days: 29));
    final last90Start = todayStart.subtract(const Duration(days: 89));

    final todayEntries = <MapEntry<Transaction, DateTime>>[];
    final monthTransactions = <Transaction>[];

    var todayIncome = 0.0;
    var todayExpense = 0.0;
    var weekIncome = 0.0;
    var weekExpense = 0.0;
    var todayCashIn = 0.0;
    var todayCashOut = 0.0;
    var weekCashIn = 0.0;
    var weekCashOut = 0.0;
    var monthIncome = 0.0;
    var monthExpense = 0.0;
    var thirtyDayIncome = 0.0;
    var thirtyDayExpense = 0.0;
    var selfTransferCount = 0;

    final weekIncomeBuckets = List<double>.filled(7, 0);
    final weekExpenseBuckets = List<double>.filled(7, 0);
    final monthIncomeBuckets = List<double>.filled(30, 0);
    final monthExpenseBuckets = List<double>.filled(30, 0);

    final monthNetByOffset = List<double>.filled(4, 0);
    final monthHasTransactions = List<bool>.filled(4, false);
    final healthMonthIncomeByOffset = List<double>.filled(4, 0);
    final healthMonthExpenseByOffset = List<double>.filled(4, 0);

    var ninetyDayIncome = 0.0;
    var ninetyDayExpense = 0.0;
    var ninetyDayCategorizedExpense = 0.0;
    var ninetyDayEssentialExpense = 0.0;

    for (final transaction in transactions) {
      final dt = _parseTransactionTimeLocal(transaction.time);
      final wrappedDate = wrapped?.paymentTime(transaction, dt);
      if (dt == null) {
        // Numeric imports are cheap to recognize even when Home skips them.
        // Textual legacy formats are handled later by the yielding reader.
        if (wrapped != null && wrappedDate != null) {
          wrapped.add(transaction, wrappedDate,
              spent: netExpenseAmountForTransaction(transaction),
              income: incomeAmountForTransaction(transaction),
              salaryId: salaryId);
        }
        continue;
      }

      final dateOnly = DateTime(dt.year, dt.month, dt.day);
      final isToday =
          !dateOnly.isBefore(todayStart) && dateOnly.isBefore(tomorrowStart);
      final isWeek =
          !dateOnly.isBefore(weekStart) && !dateOnly.isAfter(todayStart);
      final isMonth =
          !dateOnly.isBefore(monthStart) && dateOnly.isBefore(nextMonthStart);
      final isLast30 =
          !dateOnly.isBefore(last30Start) && !dateOnly.isAfter(todayStart);
      final isLast90 =
          !dateOnly.isBefore(last90Start) && !dateOnly.isAfter(todayStart);
      final isSelfTransfer = _isSelfTransfer(transaction);

      if (isToday) {
        todayEntries.add(MapEntry(transaction, dt));
      }
      if (isMonth) {
        monthTransactions.add(transaction);
      }
      if (isExcludedFromTotals(transaction)) {
        // A filed-away payment is evidence of coverage even on a quiet day.
        wrapped?.add(transaction, wrappedDate ?? dt);
        continue;
      }
      if (isSelfTransfer) {
        selfTransferCount += 1;
      }

      final monthOffset =
          (now.year - dateOnly.year) * 12 + (now.month - dateOnly.month);
      if (monthOffset >= 0 && monthOffset <= 3) {
        monthHasTransactions[monthOffset] = true;
      }

      final isCredit = transaction.type == 'CREDIT';
      final isDebit = transaction.type == 'DEBIT';
      if (!isCredit && !isDebit) continue;

      final incomeAmount = incomeAmountForTransaction(transaction);
      final expenseAmount = netExpenseAmountForTransaction(transaction);
      wrapped?.add(transaction, wrappedDate ?? dt,
          spent: expenseAmount, income: incomeAmount, salaryId: salaryId);
      // The balance card is a cash-flow surface: reimbursements remain money
      // in and reimbursed debits remain money out. Spending analytics below
      // continue to exclude reimbursement income and use net expenses.
      final cashInAmount = transactionIncomeAmount(
        transaction,
        isSelfTransfer: isSelfTransfer,
      );
      final cashOutAmount = transactionExpenseAmount(
        transaction,
        isSelfTransfer: isSelfTransfer,
      );
      if (isToday) {
        todayIncome += incomeAmount;
        todayExpense += expenseAmount;
        todayCashIn += cashInAmount;
        todayCashOut += cashOutAmount;
      }

      if (isWeek) {
        weekIncome += incomeAmount;
        weekExpense += expenseAmount;
        weekCashIn += cashInAmount;
        weekCashOut += cashOutAmount;

        final weekIndex = dateOnly.difference(weekStart).inDays;
        if (weekIndex >= 0 && weekIndex < 7) {
          weekIncomeBuckets[weekIndex] += incomeAmount;
          weekExpenseBuckets[weekIndex] += expenseAmount;
        }
      }

      if (isMonth) {
        monthIncome += incomeAmount;
        monthExpense += expenseAmount;
      }

      if (isLast30) {
        thirtyDayIncome += incomeAmount;
        thirtyDayExpense += expenseAmount;

        final monthIndex = dateOnly.difference(last30Start).inDays;
        if (monthIndex >= 0 && monthIndex < 30) {
          monthIncomeBuckets[monthIndex] += incomeAmount;
          monthExpenseBuckets[monthIndex] += expenseAmount;
        }
      }

      if (monthOffset >= 0 && monthOffset <= 3) {
        monthNetByOffset[monthOffset] += incomeAmount - expenseAmount;
        healthMonthIncomeByOffset[monthOffset] += incomeAmount;
        healthMonthExpenseByOffset[monthOffset] += expenseAmount;
      }

      if (isLast90) {
        ninetyDayIncome += incomeAmount;
        ninetyDayExpense += expenseAmount;
        if (expenseAmount > 0) {
          for (final allocation
              in categoryAmountsForTransaction(transaction).entries) {
            final category = _categoryById[allocation.key];
            if (allocation.value <= 0 ||
                category == null ||
                category.uncategorized) {
              continue;
            }
            ninetyDayCategorizedExpense += allocation.value;
            if (category.essential) {
              ninetyDayEssentialExpense += allocation.value;
            }
          }
        }
      }
    }

    _wrappedHome = wrapped;
    _wrappedHomeVersion = _dataVersion + 1;
    todayEntries.sort((a, b) => b.value.compareTo(a.value));

    _todayTransactions =
        todayEntries.map((entry) => entry.key).toList(growable: false);
    _monthTransactions = monthTransactions.toList(growable: false);
    _todayCashFlowTotals =
        TransactionTotals(income: todayCashIn, expense: todayCashOut);
    _weekCashFlowTotals =
        TransactionTotals(income: weekCashIn, expense: weekCashOut);
    _todayTotals =
        TransactionTotals(income: todayIncome, expense: todayExpense);
    _weekTotals = TransactionTotals(income: weekIncome, expense: weekExpense);
    _monthTotals =
        TransactionTotals(income: monthIncome, expense: monthExpense);
    _thirtyDayTotals = TransactionTotals(
      income: thirtyDayIncome,
      expense: thirtyDayExpense,
    );
    _selfTransferCount = selfTransferCount;
    _weekTrendSeries =
        _buildTrendSeriesFromBuckets(weekIncomeBuckets, weekExpenseBuckets);
    _monthTrendSeries =
        _buildTrendSeriesFromBuckets(monthIncomeBuckets, monthExpenseBuckets);
    _monthlyInsight =
        _buildMonthlyInsightFromNets(monthNetByOffset, monthHasTransactions);
    _financialHealth = _buildFinancialHealthSnapshot(
      trailingIncome: ninetyDayIncome,
      trailingExpense: ninetyDayExpense,
      categorizedExpense: ninetyDayCategorizedExpense,
      essentialExpense: ninetyDayEssentialExpense,
      monthlyIncomeByOffset: healthMonthIncomeByOffset,
      monthlyExpenseByOffset: healthMonthExpenseByOffset,
      totalBalance: _summary?.totalBalance ??
          _accountSummaries
              .where(
                (summary) => summary.includeInTotals && !summary.isDormant,
              )
              .fold<double>(
                0.0,
                (sum, summary) => sum + summary.balance,
              ),
    );
  }

  DateTime? _parseTransactionTimeLocal(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return DateTime.parse(raw).toLocal();
    } catch (_) {
      return null;
    }
  }

  TransactionTrendSeries _buildTrendSeriesFromBuckets(
    List<double> income,
    List<double> expense,
  ) {
    final days = income.length;
    final totalIncome = income.fold<double>(0.0, (sum, value) => sum + value);
    final totalExpense = expense.fold<double>(0.0, (sum, value) => sum + value);
    final maxIncome = income.fold<double>(0.0, math.max);
    final maxExpense = expense.fold<double>(0.0, math.max);
    final maxValue = math.max(maxIncome, maxExpense);

    if (maxValue <= 0) {
      return TransactionTrendSeries.empty(days);
    }

    List<double> normalize(List<double> values) {
      return values
          .map((value) => (value / maxValue).clamp(0.0, 1.0).toDouble())
          .toList(growable: false);
    }

    return TransactionTrendSeries(
      incomePoints: normalize(income),
      expensePoints: normalize(expense),
      maxValue: maxValue,
      totalIncome: totalIncome,
      totalExpense: totalExpense,
      days: days,
    );
  }

  // Composite redesign score: recent cash flow, liquidity runway,
  // stability across prior full months, and essential-cost pressure.
  FinancialHealthSnapshot _buildFinancialHealthSnapshot({
    required double trailingIncome,
    required double trailingExpense,
    required double categorizedExpense,
    required double essentialExpense,
    required List<double> monthlyIncomeByOffset,
    required List<double> monthlyExpenseByOffset,
    required double totalBalance,
  }) {
    final savingsRate = trailingIncome <= 0
        ? 0.0
        : ((trailingIncome - trailingExpense) / trailingIncome)
            .clamp(-1.0, 1.0);
    final averageMonthlyExpense = trailingExpense / 3.0;
    final runwayMonths = averageMonthlyExpense <= 0
        ? (totalBalance > 0 ? double.infinity : 0.0)
        : (totalBalance <= 0 ? 0.0 : totalBalance / averageMonthlyExpense);
    final categorizedCoverage = trailingExpense <= 0
        ? 0.0
        : (categorizedExpense / trailingExpense).clamp(0.0, 1.0);
    final essentialBurden = trailingIncome <= 0
        ? 0.0
        : (essentialExpense / trailingIncome).clamp(0.0, 2.0);
    final stabilityMetrics = _buildStabilityMetrics(
      monthlyIncomeByOffset: monthlyIncomeByOffset,
      monthlyExpenseByOffset: monthlyExpenseByOffset,
    );
    final cashFlowScore = _computeCashFlowScore(
      savingsRate: savingsRate,
    );
    final runwayScore = _computeRunwayScore(
      runwayMonths: runwayMonths,
      totalBalance: totalBalance,
      averageMonthlyExpense: averageMonthlyExpense,
    );
    final stabilityScore = stabilityMetrics.score;
    final fixedCostScore = _computeFixedCostScore(
      trailingIncome: trailingIncome,
      trailingExpense: trailingExpense,
      categorizedCoverage: categorizedCoverage,
      essentialBurden: essentialBurden,
    );

    final weightedScore = 0.40 * cashFlowScore +
        0.30 * runwayScore +
        0.20 * stabilityScore +
        0.10 * fixedCostScore;

    return FinancialHealthSnapshot(
      score: weightedScore.round().clamp(0, 100),
      cashFlowScore: cashFlowScore.round().clamp(0, 100),
      runwayScore: runwayScore.round().clamp(0, 100),
      stabilityScore: stabilityScore.round().clamp(0, 100),
      fixedCostScore: fixedCostScore.round().clamp(0, 100),
      trailingIncome: trailingIncome,
      trailingExpense: trailingExpense,
      savingsRate: savingsRate,
      totalBalance: totalBalance,
      averageMonthlyExpense: averageMonthlyExpense,
      runwayMonths: runwayMonths,
      stabilityAverageDeviation: stabilityMetrics.averageDeviation,
      stabilitySampleCount: stabilityMetrics.sampleCount,
      categorizedCoverage: categorizedCoverage,
      essentialBurden: essentialBurden,
    );
  }

  double _computeCashFlowScore({
    required double savingsRate,
  }) {
    return _scoreLinear(savingsRate, min: -0.20, max: 0.20);
  }

  double _computeRunwayScore({
    required double runwayMonths,
    required double totalBalance,
    required double averageMonthlyExpense,
  }) {
    if (averageMonthlyExpense <= 0) {
      if (totalBalance > 0) return 75;
      return 50;
    }

    return _scoreLinear(runwayMonths, min: 0.0, max: 6.0);
  }

  _StabilityHealthMetrics _buildStabilityMetrics({
    required List<double> monthlyIncomeByOffset,
    required List<double> monthlyExpenseByOffset,
  }) {
    final monthlySavingsRates = <double>[];

    for (var offset = 1; offset < monthlyIncomeByOffset.length; offset++) {
      final income = monthlyIncomeByOffset[offset];
      final expense = monthlyExpenseByOffset[offset];
      if (income <= 0 && expense <= 0) continue;

      if (income <= 0) {
        monthlySavingsRates.add(-1.0);
        continue;
      }

      monthlySavingsRates.add(
        ((income - expense) / income).clamp(-1.0, 1.0),
      );
    }

    if (monthlySavingsRates.length < 2) {
      return const _StabilityHealthMetrics(
        score: 50,
        averageDeviation: 0.0,
        sampleCount: 0,
      );
    }

    final mean = monthlySavingsRates.fold<double>(
          0.0,
          (sum, value) => sum + value,
        ) /
        monthlySavingsRates.length;
    final averageDeviation = monthlySavingsRates.fold<double>(
          0.0,
          (sum, value) => sum + (value - mean).abs(),
        ) /
        monthlySavingsRates.length;

    return _StabilityHealthMetrics(
      score: _inverseScoreLinear(averageDeviation, min: 0.05, max: 0.35),
      averageDeviation: averageDeviation,
      sampleCount: monthlySavingsRates.length,
    );
  }

  double _computeFixedCostScore({
    required double trailingIncome,
    required double trailingExpense,
    required double categorizedCoverage,
    required double essentialBurden,
  }) {
    if (trailingExpense <= 0 || trailingIncome <= 0) return 50;

    if (categorizedCoverage < 0.4) return 50;

    return _inverseScoreLinear(essentialBurden, min: 0.50, max: 0.85);
  }

  double _scoreLinear(
    double value, {
    required double min,
    required double max,
  }) {
    if (max <= min) return 50;
    return (((value - min) / (max - min)).clamp(0.0, 1.0)) * 100.0;
  }

  double _inverseScoreLinear(
    double value, {
    required double min,
    required double max,
  }) {
    return 100.0 - _scoreLinear(value, min: min, max: max);
  }

  String _buildMonthlyInsightFromNets(
    List<double> monthNetByOffset,
    List<bool> monthHasTransactions,
  ) {
    final currentNet = monthNetByOffset[0];
    final priorNets = <double>[];

    for (int offset = 1; offset <= 3; offset++) {
      if (!monthHasTransactions[offset]) continue;
      priorNets.add(monthNetByOffset[offset]);
    }

    if (!monthHasTransactions[0] && priorNets.isEmpty) {
      return 'No monthly activity yet. Keep using Totals to unlock insights.';
    }

    final currentLabel = _formatEtbValue(currentNet.abs());
    final currentSign = currentNet >= 0 ? 'saved' : 'spent more than earned';

    if (priorNets.isEmpty) {
      return currentNet >= 0
          ? "You've saved ETB $currentLabel so far this month."
          : "You've spent ETB $currentLabel more than you earned this month.";
    }

    final avgNet =
        priorNets.reduce((sum, value) => sum + value) / priorNets.length;
    if (avgNet.abs() < 0.01) {
      return currentNet >= 0
          ? "You've saved ETB $currentLabel so far this month."
          : "You've spent ETB $currentLabel more than you earned this month.";
    }

    final deltaPercent = ((currentNet - avgNet).abs() / avgNet.abs()) * 100;
    final roundedPercent = deltaPercent.isFinite ? deltaPercent.round() : 0;
    final direction = currentNet >= avgNet ? 'better' : 'lower';

    return "You've $currentSign ETB $currentLabel this month, $roundedPercent% $direction than your 3-month average.";
  }

  String _formatEtbValue(double value) {
    final rounded = value.roundToDouble();
    return formatNumberWithComma(rounded).replaceFirst(RegExp(r'\\.00$'), '');
  }

  Future<bool> updateAccountPreferences({
    required int bankId,
    required String accountNumber,
    bool? includeInTotals,
    bool? isDormant,
  }) async {
    final changed = await _accountRepo.updateAccountPreferences(
      accountNumber: accountNumber,
      bank: bankId,
      includeInTotals: includeInTotals,
      isDormant: isDormant,
    );
    if (!changed) return false;
    await loadData();
    await WidgetService.refreshWidget();
    return true;
  }

  Future<bool> setDefaultAccount({
    required int bankId,
    required String accountNumber,
  }) async {
    final changed = await _accountRepo.setDefaultAccount(
      accountNumber: accountNumber,
      bank: bankId,
    );
    if (!changed) return false;
    await loadData();
    return true;
  }

  Future<double> setCashWalletBalance({
    required double targetBalance,
    required String accountNumber,
  }) async {
    if (targetBalance < 0) {
      throw ArgumentError('Target balance cannot be negative');
    }

    final cashAccounts =
        _accounts.where((a) => a.bank == CashConstants.bankId).toList();

    if (cashAccounts.isEmpty) {
      final accountToCreate = accountNumber.isNotEmpty
          ? accountNumber
          : CashConstants.defaultAccountNumber;
      await _accountRepo.saveAccount(
        Account(
          accountNumber: accountToCreate,
          bank: CashConstants.bankId,
          balance: targetBalance,
          accountHolderName: CashConstants.defaultAccountHolderName,
          includeInTotals: false,
        ),
      );
      await loadData();
      await WidgetService.refreshWidget();
      return targetBalance;
    }

    final cashAccount = cashAccounts.firstWhere(
      (a) => a.accountNumber == accountNumber,
      orElse: () => cashAccounts.first,
    );

    final walletSummaries = _accountSummaries
        .where((summary) => summary.bankId == CashConstants.bankId)
        .toList();
    final currentBalance = walletSummaries.isNotEmpty
        ? walletSummaries.fold<double>(
            0.0, (sum, summary) => sum + summary.balance)
        : cashAccounts.fold<double>(
            0.0, (sum, account) => sum + account.balance);

    final delta = targetBalance - currentBalance;
    if (delta.abs() < 0.0001) return 0.0;

    final updatedCashAccount = Account(
      accountNumber: cashAccount.accountNumber,
      bank: cashAccount.bank,
      balance: cashAccount.balance + delta,
      accountHolderName: cashAccount.accountHolderName,
      settledBalance: cashAccount.settledBalance,
      pendingCredit: cashAccount.pendingCredit,
      profileId: cashAccount.profileId,
    );
    await _accountRepo.saveAccount(updatedCashAccount);
    await loadData();
    await WidgetService.refreshWidget();
    return delta;
  }

  // Method to handle new incoming SMS transaction
  Future<void> addTransaction(Transaction t) async {
    await _transactionRepo.saveTransaction(t);
    // Update account balance if match found
    // This logic was in onBackgroundMessage, we should probably centralize it here or in a Service
    // For now, simpler to just reload everything
    await loadData();
    await WidgetService.refreshWidget();
    // Check budget alerts after adding transaction (only for DEBIT transactions)
    if (t.type == 'DEBIT') {
      try {
        await _budgetAlertService.checkAndNotifyBudgetAlerts();
      } catch (e) {
        debugPrint(
          "debug: Error checking budget alerts after transaction: "
          "${e.runtimeType}",
        );
      }
    }
  }

  Future<void> setCategoryForTransaction(
    Transaction transaction,
    Category category,
  ) async {
    if (category.id == null) return;
    await updateCategoriesForTransaction(
      transaction,
      categoryIds: <int>[category.id!],
      primaryCategoryId: category.id,
    );
  }

  /// Adds a category to many transactions in one database batch without
  /// removing their existing categories. Mixed selections receive the
  /// category matching their ledger flow.
  Future<int> setCategoriesForTransactionsByType(
    Iterable<Transaction> transactions, {
    Category? debitCategory,
    Category? creditCategory,
  }) async {
    final debitCategoryId = debitCategory?.id;
    final creditCategoryId = creditCategory?.id;
    if (debitCategoryId == null && creditCategoryId == null) return 0;
    if (debitCategoryId != null &&
        debitCategory!.flow.toLowerCase() != 'expense') {
      throw ArgumentError.value(
        debitCategory.flow,
        'debitCategory.flow',
        'Debit transactions require an expense category.',
      );
    }
    if (creditCategoryId != null &&
        creditCategory!.flow.toLowerCase() != 'income') {
      throw ArgumentError.value(
        creditCategory.flow,
        'creditCategory.flow',
        'Credit transactions require an income category.',
      );
    }

    final originalsByReference = <String, Transaction>{
      for (final transaction in transactions)
        if (transaction.reference.trim().isNotEmpty)
          transaction.reference: transaction,
    };
    final updates = <Transaction>[];

    for (final transaction in originalsByReference.values) {
      final isDebit = transaction.type?.trim().toUpperCase() == 'DEBIT';
      final isCredit = transaction.type?.trim().toUpperCase() == 'CREDIT';
      final targetCategory = isDebit
          ? debitCategory
          : isCredit
              ? creditCategory
              : null;
      final targetCategoryId = targetCategory?.id;
      if (targetCategoryId == null) continue;

      final nextCategoryIds = <int>[];
      for (final categoryId in transaction.selectedCategoryIds) {
        if (categoryId > 0 && !nextCategoryIds.contains(categoryId)) {
          nextCategoryIds.add(categoryId);
        }
      }
      if (nextCategoryIds.contains(targetCategoryId)) continue;
      nextCategoryIds.add(targetCategoryId);

      final currentPrimaryCategoryId = transaction.categoryId;
      final nextPrimaryCategoryId = currentPrimaryCategoryId != null &&
              nextCategoryIds.contains(currentPrimaryCategoryId)
          ? currentPrimaryCategoryId
          : targetCategoryId;
      updates.add(
        transaction.copyWith(
          categoryId: nextPrimaryCategoryId,
          categoryIds: nextCategoryIds,
        ),
      );
    }

    await _saveCategoryChanges(
      updates,
      budgetCategoryIds: <int>[if (debitCategoryId != null) debitCategoryId],
    );
    return updates.length;
  }

  /// Shows [updates] at once and saves their categories together. When that
  /// fails, everything goes back to how it was.
  Future<void> _saveCategoryChanges(
    List<Transaction> updates, {
    Iterable<int> budgetCategoryIds = const <int>[],
  }) async {
    if (updates.isEmpty) return;
    final previous = _replaceTransactionsLocally(updates);
    _notifyOptimisticChange();

    try {
      await _transactionRepo.updateTransactionCategories(updates);
    } catch (_) {
      _replaceTransactionsLocally(previous);
      _filterTransactions(_allTransactions);
      _notifyOptimisticChange();
      rethrow;
    }

    unawaited(() async {
      for (final transaction in updates) {
        if (transaction.selectedCategoryIds.isEmpty) continue;
        await NotificationService.instance
            .dismissTransactionNotification(transaction);
      }
    }());
    final changedDebit = updates.any(
      (transaction) => transaction.type?.trim().toUpperCase() == 'DEBIT',
    );
    unawaited(
      _finalizeCategoryMutationAfterSave(
        transactionType: changedDebit ? 'DEBIT' : null,
        categoryIds: changedDebit ? budgetCategoryIds : const <int>[],
      ),
    );
  }

  /// [transaction] as it is saved now, for an edit that writes all of it back.
  /// The page it's shown on can be older than the bank's second SMS about it,
  /// which brought the name or the balance.
  ///
  /// It can also be older than right answers on Teach a bank, and those can
  /// have found that this is the second SMS about another payment. Then the
  /// edit is for that one. Writing this one back would count it twice.
  Future<Transaction> _asSaved(Transaction transaction) async {
    final saved = await _transactionRepo
        .getTransactionByReference(transaction.reference);
    if (saved != null) return saved;
    if (transaction.sourceType != SmsTransactionSource.smsType) {
      return transaction;
    }
    final other = await JoinedSmsRepository().joinedTo(transaction);
    final stays = other == null
        ? null
        : await _transactionRepo.getTransactionByReference(other);
    if (stays == null) throw StateError('This payment is gone');
    return stays;
  }

  Future<Transaction> updateCategoriesForTransaction(
    Transaction transaction, {
    required List<int> categoryIds,
    int? primaryCategoryId,
  }) async {
    bool hasReimbursementCategory(Iterable<int> ids) {
      return ids.any((categoryId) {
        final category = _categoryById[categoryId];
        return category != null && isReimbursementCategory(category);
      });
    }

    transaction = await _asSaved(transaction);
    final hadReimbursementCategory =
        hasReimbursementCategory(transaction.selectedCategoryIds);
    final normalizedCategoryIds = <int>[];
    for (final categoryId in categoryIds) {
      if (categoryId <= 0 || normalizedCategoryIds.contains(categoryId)) {
        continue;
      }
      normalizedCategoryIds.add(categoryId);
    }

    final resolvedPrimaryCategoryId = normalizedCategoryIds.isEmpty
        ? null
        : (primaryCategoryId != null &&
                normalizedCategoryIds.contains(primaryCategoryId)
            ? primaryCategoryId
            : normalizedCategoryIds.first);

    final updated = normalizedCategoryIds.isEmpty
        ? transaction.copyWith(
            clearCategoryId: true,
            clearCategoryIds: true,
          )
        : transaction.copyWith(
            categoryId: resolvedPrimaryCategoryId,
            categoryIds: normalizedCategoryIds,
          );

    final hasSelectionChanged = updated.categoryId != transaction.categoryId ||
        !listEquals(
          updated.selectedCategoryIds,
          transaction.selectedCategoryIds,
        ) ||
        !listEquals(updated.categorySplits, transaction.categorySplits);
    if (!hasSelectionChanged) {
      if (normalizedCategoryIds.isNotEmpty) {
        await NotificationService.instance
            .dismissTransactionNotification(transaction);
      }
      return transaction;
    }

    final previous = _replaceTransactionLocally(updated);
    if (previous != null) {
      _notifyOptimisticChange();
    }

    try {
      await _transactionRepo.saveTransaction(
        updated,
        skipAutoCategorization: true,
      );
    } catch (e) {
      if (previous != null) {
        _replaceTransactionLocally(previous);
        _notifyOptimisticChange();
      }
      rethrow;
    }

    if (updated.selectedCategoryIds.isNotEmpty) {
      await NotificationService.instance
          .dismissTransactionNotification(updated);
    }

    final removedReimbursementCategory = hadReimbursementCategory &&
        !hasReimbursementCategory(updated.selectedCategoryIds);
    if (removedReimbursementCategory) {
      try {
        await _reimbursementRepo.deleteForReimbursement(
          updated.reference,
        );
        await _reloadReimbursementState();
      } catch (error) {
        if (kDebugMode) {
          debugPrint(
            'debug: Could not remove reimbursement links after '
            'category change: ${error.runtimeType}',
          );
        }
      }
    }

    unawaited(
      _finalizeCategoryMutationAfterSave(
        transactionType: transaction.type,
        categoryIds: updated.selectedCategoryIds,
        refreshBudgetWidget: removedReimbursementCategory,
      ),
    );

    return updated;
  }

  Future<Transaction> updateCategorySplitsForTransaction(
    Transaction transaction,
    List<TransactionCategorySplit> categorySplits,
  ) async {
    final transactionFlow = switch (transaction.type?.trim().toUpperCase()) {
      'CREDIT' => 'income',
      'DEBIT' => 'expense',
      _ => null,
    };
    if (transactionFlow == null) {
      throw ArgumentError('Only debit or credit transactions can be split.');
    }

    transaction = await _asSaved(transaction);
    final updated = transaction.copyWith(categorySplits: categorySplits);
    if (!updated.hasCategorySplit) {
      throw ArgumentError(
        'Split amounts must use at least two categories and equal the transaction total.',
      );
    }

    for (final categoryId in updated.selectedCategoryIds) {
      final category = _categoryById[categoryId];
      if (category == null ||
          category.flow.trim().toLowerCase() != transactionFlow ||
          isSelfCategoryFilter(category) ||
          isLoanDebtCategory(category) ||
          isRepaymentCategory(category) ||
          isReimbursementCategory(category)) {
        throw ArgumentError('That category cannot be used in an amount split.');
      }
    }

    if (listEquals(updated.categorySplits, transaction.categorySplits)) {
      return transaction;
    }

    final hadReimbursementCategory = transaction.selectedCategoryIds.any(
      (categoryId) {
        final category = _categoryById[categoryId];
        return category != null && isReimbursementCategory(category);
      },
    );
    final previous = _replaceTransactionLocally(updated);
    if (previous != null) {
      _notifyOptimisticChange();
    }

    try {
      await _transactionRepo.saveTransaction(
        updated,
        skipAutoCategorization: true,
      );
    } catch (_) {
      if (previous != null) {
        _replaceTransactionLocally(previous);
        _notifyOptimisticChange();
      }
      rethrow;
    }

    await NotificationService.instance.dismissTransactionNotification(updated);

    if (hadReimbursementCategory) {
      try {
        await _reimbursementRepo.deleteForReimbursement(updated.reference);
        await _reloadReimbursementState();
      } catch (error) {
        if (kDebugMode) {
          debugPrint(
            'debug: Could not remove reimbursement links after splitting: '
            '${error.runtimeType}',
          );
        }
      }
    }

    unawaited(
      _finalizeCategoryMutationAfterSave(
        transactionType: transaction.type,
        categoryIds: updated.selectedCategoryIds,
        refreshBudgetWidget: hadReimbursementCategory,
      ),
    );
    return updated;
  }

  Future<void> updateNoteForTransaction(
    Transaction transaction,
    String? note,
  ) async {
    final normalizedNote = note?.trim();
    transaction = await _asSaved(transaction);
    final updated = normalizedNote == null || normalizedNote.isEmpty
        ? transaction.copyWith(clearNote: true)
        : transaction.copyWith(note: normalizedNote);
    final previous = _replaceTransactionLocally(updated);
    if (previous != null) {
      _filterTransactions(_allTransactions);
      _notifyOptimisticChange();
    }

    try {
      await _transactionRepo.saveTransaction(
        updated,
        skipAutoCategorization: true,
      );
    } catch (e) {
      if (previous != null) {
        _replaceTransactionLocally(previous);
        _filterTransactions(_allTransactions);
        _notifyOptimisticChange();
      }
      rethrow;
    }

    _filterTransactions(_allTransactions);
    _dataVersion += 1;
    notifyListeners();
  }

  /// Moves a transaction the user added by hand to [time]. Bank SMS
  /// transactions keep the date the bank reported.
  Future<Transaction> updateTimeForTransaction(
    Transaction transaction,
    DateTime time,
  ) async {
    if (!isManuallyAddedTransaction(transaction)) {
      throw StateError('Only transactions you added can change date');
    }
    final updated = transaction.copyWith(time: time.toIso8601String());
    await _transactionRepo.saveTransaction(
      updated,
      skipAutoCategorization: true,
    );
    // A new date can move the transaction into another day, month or
    // budget period, so every total is rebuilt like after adding one.
    await loadData();
    try {
      await WidgetService.refreshWidget();
      if (updated.type == 'DEBIT') {
        await _budgetAlertService.checkAndNotifyBudgetAlerts();
      }
    } catch (e) {
      debugPrint(
        "debug: Error refreshing after changing a date: ${e.runtimeType}",
      );
    }
    return updated;
  }

  Future<Transaction> updateAccountForTransaction(
    Transaction transaction,
    String ownerAccountNumber,
  ) async {
    final normalizedOwner = ownerAccountNumber.trim();
    if (normalizedOwner.isEmpty) {
      throw ArgumentError('Account number cannot be empty');
    }
    final updated = transaction.copyWith(
      ownerAccountNumber: normalizedOwner,
      ownerAssignmentSource: Transaction.manualOwnerAssignment,
    );
    final changed = await _transactionRepo.updateTransactionOwnership(
      reference: transaction.reference,
      ownerAccountNumber: normalizedOwner,
      ownerAssignmentSource: Transaction.manualOwnerAssignment,
    );
    if (!changed) {
      throw StateError('Transaction could not be assigned to that account');
    }
    await _storeBalancesAfterMove(<Transaction>[transaction]);
    await loadData();
    return updated;
  }

  /// Payments that went to another account take their balance along. [moved]
  /// are the payments as they were before.
  Future<void> _storeBalancesAfterMove(Iterable<Transaction> moved) async {
    for (final bankId in {for (final payment in moved) payment.bankId}) {
      if (bankId == null) continue;
      await AccountOwnershipService.instance.refreshStoredBalances(
        bankId: bankId,
        before: moved,
      );
    }
  }

  Future<int> updateAccountForTransactions(
    Iterable<Transaction> transactions,
    String ownerAccountNumber,
  ) async {
    final normalizedOwner = ownerAccountNumber.trim();
    if (normalizedOwner.isEmpty) {
      throw ArgumentError('Account number cannot be empty');
    }
    final moved = transactions.toList(growable: false);
    final updates = moved
        .map(
          (transaction) => TransactionOwnershipUpdate(
            reference: transaction.reference,
            ownerAccountNumber: normalizedOwner,
            ownerAssignmentSource: Transaction.manualOwnerAssignment,
          ),
        )
        .toList(growable: false);
    if (updates.isEmpty) return 0;

    final changed = await _transactionRepo.updateTransactionOwnerships(updates);
    if (changed > 0) {
      await _storeBalancesAfterMove(moved);
      await loadData();
    }
    return changed;
  }

  Future<void> updateCounterpartyForTransaction(
    Transaction transaction,
    String? counterparty,
  ) async {
    final normalizedCounterparty = counterparty?.trim();
    final updatedValue =
        normalizedCounterparty == null || normalizedCounterparty.isEmpty
            ? null
            : normalizedCounterparty;
    transaction = await _asSaved(transaction);
    final updated = Transaction(
      amount: transaction.amount,
      reference: transaction.reference,
      creditor:
          transaction.type == 'CREDIT' ? updatedValue : transaction.creditor,
      receiver:
          transaction.type == 'CREDIT' ? transaction.receiver : updatedValue,
      note: transaction.note,
      time: transaction.time,
      status: transaction.status,
      currentBalance: transaction.currentBalance,
      bankId: transaction.bankId,
      type: transaction.type,
      transactionLink: transaction.transactionLink,
      accountNumber: transaction.accountNumber,
      ownerAccountNumber: transaction.ownerAccountNumber,
      ownerAssignmentSource: transaction.ownerAssignmentSource,
      categoryId: transaction.categoryId,
      categoryIds: transaction.categoryIds,
      categorySplits: transaction.categorySplits,
      profileId: transaction.profileId,
      serviceCharge: transaction.serviceCharge,
      vat: transaction.vat,
      sourceType: transaction.sourceType,
      sourceMessageId: transaction.sourceMessageId,
      sourceFingerprint: transaction.sourceFingerprint,
      sourceSubscriptionId: transaction.sourceSubscriptionId,
    );

    final previous = _replaceTransactionLocally(updated);
    if (previous != null) {
      _filterTransactions(_allTransactions);
      _notifyOptimisticChange();
    }

    try {
      await _transactionRepo.saveTransaction(
        updated,
        skipAutoCategorization: true,
      );
    } catch (e) {
      if (previous != null) {
        _replaceTransactionLocally(previous);
        _filterTransactions(_allTransactions);
        _notifyOptimisticChange();
      }
      rethrow;
    }

    _filterTransactions(_allTransactions);
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> clearCategoryForTransaction(Transaction transaction) async {
    await updateCategoriesForTransaction(
      transaction,
      categoryIds: const <int>[],
    );
  }

  Future<void> _finalizeCategoryMutationAfterSave({
    required String? transactionType,
    Iterable<int> categoryIds = const <int>[],
    bool refreshBudgetWidget = false,
  }) async {
    try {
      await _recomputeAfterTransactionMutation();
      if (transactionType == 'DEBIT' || refreshBudgetWidget) {
        await WidgetService.refreshWidget();
      } else {
        await WidgetService.refreshExpenseWidget();
      }
    } catch (e) {
      debugPrint(
        "debug: Error recomputing state after categorizing: ${e.runtimeType}",
      );
    }

    if (transactionType == 'DEBIT') {
      for (final categoryId in categoryIds.toSet()) {
        try {
          await _budgetAlertService
              .checkAndNotifyBudgetAlertsForCategory(categoryId);
        } catch (e) {
          debugPrint(
            "debug: Error checking budget alerts after categorizing: "
            "${e.runtimeType}",
          );
        }
      }
    }
  }

  Future<void> deleteTransactionsByReferences(
      Iterable<String> references) async {
    await _transactionRepo.deleteTransactionsByReferences(
      references,
      remember: true,
    );
    await loadData();
    await WidgetService.refreshWidget();
  }

  Future<void> createCategory({
    required String name,
    required bool essential,
    bool uncategorized = false,
    String? iconKey,
    String? colorKey,
    String? description,
    String flow = 'expense',
    bool recurring = false,
  }) async {
    await _categoryRepo.createCategory(
      name: name,
      essential: essential,
      uncategorized: uncategorized,
      iconKey: iconKey,
      colorKey: colorKey,
      description: description,
      flow: flow,
      recurring: recurring,
    );
    await loadData();
  }

  Future<void> updateCategory(Category category) async {
    await _categoryRepo.updateCategory(category);
    await loadData();
  }

  Future<void> deleteCategory(Category category) async {
    await _categoryRepo.deleteCategory(category);
    await loadData();
  }

  Future<AutoCategorizationRulesImportResult>
      importAutoCategorizationRulesPayload(
    AutoCategorizationRulesSharePayload payload,
  ) async {
    final localCategories = await _categoryRepo.getCategories();
    final categoryIdBySourceId = <int, int>{};
    var createdCategories = 0;
    var matchedCategories = 0;

    for (final sharedCategory in payload.categories) {
      if (categoryIdBySourceId.containsKey(sharedCategory.sourceId)) {
        continue;
      }

      var localCategory = _findMatchingSharedCategory(
        sharedCategory,
        localCategories,
      );

      if (localCategory == null) {
        localCategory = await _createSharedCategory(
          sharedCategory,
          localCategories,
        );
        createdCategories++;
      } else {
        matchedCategories++;
      }

      final localCategoryId = localCategory.id;
      if (localCategoryId != null && localCategoryId > 0) {
        categoryIdBySourceId[sharedCategory.sourceId] = localCategoryId;
      }
    }

    final groups = <String, _AutoCategorizationRuleImportGroup>{};
    for (final sharedRule in payload.rules) {
      final localCategoryId = categoryIdBySourceId[sharedRule.sourceCategoryId];
      if (localCategoryId == null || localCategoryId <= 0) continue;

      final flow = _autoCategorizationService.normalizeFlow(sharedRule.flow);
      final normalizedCounterparty =
          sharedRule.normalizedCounterparty.trim().isNotEmpty
              ? sharedRule.normalizedCounterparty
              : _autoCategorizationService.normalizeCounterparty(
                  sharedRule.counterparty,
                );
      if (normalizedCounterparty.isEmpty) continue;

      final key = '$normalizedCounterparty::$flow';
      final group = groups.putIfAbsent(
        key,
        () => _AutoCategorizationRuleImportGroup(
          counterparty: sharedRule.counterparty,
          flow: flow,
        ),
      );
      group.addCategory(localCategoryId, isPrimary: sharedRule.isPrimary);
    }

    var importedRuleGroups = 0;
    var importedRules = 0;
    for (final group in groups.values) {
      if (group.categoryIds.isEmpty) continue;

      await _autoCategorizationService.replaceRules(
        counterparty: group.counterparty,
        flow: group.flow,
        categoryIds: group.categoryIds,
        primaryCategoryId: group.primaryCategoryId,
      );
      await _autoCategorizationService.clearPromptDismissal(
        counterparty: group.counterparty,
        flow: group.flow,
      );
      importedRuleGroups++;
      importedRules += group.categoryIds.length;
    }

    await loadData();
    final filledIn = await _fillIn({
      for (final group in groups.values)
        (
          _autoCategorizationService.normalizeCounterparty(group.counterparty),
          group.flow,
        ),
    });
    return AutoCategorizationRulesImportResult(
      createdCategories: createdCategories,
      matchedCategories: matchedCategories,
      importedRuleGroups: importedRuleGroups,
      importedRules: importedRules,
      filledIn: filledIn,
    );
  }

  Future<Category> _createSharedCategory(
    AutoCategorizationRulesShareCategory sharedCategory,
    List<Category> localCategories,
  ) async {
    try {
      final category = await _categoryRepo.createCategory(
        name: sharedCategory.name,
        essential: sharedCategory.essential,
        uncategorized: sharedCategory.uncategorized,
        iconKey: sharedCategory.iconKey,
        colorKey: sharedCategory.colorKey,
        description: sharedCategory.description,
        flow: _normalizeSharedCategoryFlow(sharedCategory.flow),
        recurring: sharedCategory.recurring,
      );
      localCategories.add(category);
      return category;
    } catch (_) {
      final refreshedCategories = await _categoryRepo.getCategories();
      localCategories
        ..clear()
        ..addAll(refreshedCategories);
      final existing = _findMatchingSharedCategory(
        sharedCategory,
        localCategories,
      );
      if (existing != null) return existing;
      rethrow;
    }
  }

  Category? _findMatchingSharedCategory(
    AutoCategorizationRulesShareCategory sharedCategory,
    List<Category> localCategories,
  ) {
    final builtInKey = sharedCategory.builtInKey?.trim();
    if (builtInKey != null && builtInKey.isNotEmpty) {
      for (final category in localCategories) {
        if (category.builtInKey == builtInKey) return category;
      }
    }

    final targetFlow = _normalizeSharedCategoryFlow(sharedCategory.flow);
    final targetName = _normalizeSharedCategoryName(sharedCategory.name);
    for (final category in localCategories) {
      if (_normalizeSharedCategoryFlow(category.flow) != targetFlow) continue;
      if (_normalizeSharedCategoryName(category.name) == targetName) {
        return category;
      }
    }
    return null;
  }

  String _normalizeSharedCategoryFlow(String? flow) {
    return flow?.trim().toLowerCase() == 'income' ? 'income' : 'expense';
  }

  String _normalizeSharedCategoryName(String name) {
    return name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }

  String? resolvePrimaryCounterparty(Transaction transaction) {
    return _autoCategorizationService.resolvePrimaryCounterparty(
      type: transaction.type,
      receiver: transaction.receiver,
      creditor: transaction.creditor,
    );
  }

  Future<AutoCategorizationPromptDecision?>
      buildAutoCategorizationPromptDecision(
    Transaction transaction,
    Category category,
  ) async {
    if (!_autoCategorizationEnabled) return null;
    final categoryId = category.id;
    if (categoryId == null) return null;
    if (_isLoanDebtManagedCategory(category)) return null;
    if (transaction.categoryId == categoryId) return null;
    if (_isSelfTransfer(transaction)) return null;

    final counterparty = resolvePrimaryCounterparty(transaction);
    if (counterparty == null) return null;

    final flow = _autoCategorizationService.normalizeFlow(category.flow);
    final isDismissed = await _autoCategorizationService.isPromptDismissed(
      counterparty: counterparty,
      flow: flow,
    );
    if (isDismissed) return null;

    final existingRule =
        await _autoCategorizationService.getRuleForCounterparty(
      counterparty,
      flow,
    );
    if (existingRule != null && existingRule.categoryId == categoryId) {
      return null;
    }

    return AutoCategorizationPromptDecision(
      counterparty: counterparty,
      flow: flow,
      categoryId: categoryId,
      existingRule: existingRule,
    );
  }

  Future<void> saveAutoCategorizationRule(
    AutoCategorizationPromptDecision decision,
  ) async {
    await _autoCategorizationService.upsertRule(
      counterparty: decision.counterparty,
      flow: decision.flow,
      categoryId: decision.categoryId,
    );
    await _autoCategorizationService.clearPromptDismissal(
      counterparty: decision.counterparty,
      flow: decision.flow,
    );
    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> syncAutoCategorizationRuleForSelection({
    required Transaction transaction,
    required Category category,
    required bool shouldAutoCategorize,
  }) async {
    final categoryId = category.id;
    if (categoryId == null) return;
    await syncAutoCategorizationRulesForSelection(
      transaction: transaction,
      categoryIds: <int>[categoryId],
      primaryCategoryId: categoryId,
      shouldAutoCategorize: shouldAutoCategorize,
    );
  }

  Future<void> syncAutoCategorizationRulesForSelection({
    required Transaction transaction,
    required List<int> categoryIds,
    int? primaryCategoryId,
    required bool shouldAutoCategorize,
  }) async {
    if (!_autoCategorizationEnabled) return;

    final counterparty = resolvePrimaryCounterparty(transaction);
    if (counterparty == null) return;

    final normalizedCategoryIds = <int>[];
    for (final categoryId in categoryIds) {
      if (categoryId <= 0 || normalizedCategoryIds.contains(categoryId)) {
        continue;
      }
      final category = _categoryById[categoryId];
      if (category == null || _isLoanDebtManagedCategory(category)) continue;
      normalizedCategoryIds.add(categoryId);
    }

    final resolvedPrimaryCategoryId = normalizedCategoryIds.isEmpty
        ? null
        : (primaryCategoryId != null &&
                normalizedCategoryIds.contains(primaryCategoryId)
            ? primaryCategoryId
            : normalizedCategoryIds.first);

    final flow = autoCategorizationFlowForTransaction(transaction);

    if (shouldAutoCategorize && resolvedPrimaryCategoryId != null) {
      await _autoCategorizationService.replaceRules(
        counterparty: counterparty,
        flow: flow,
        categoryIds: normalizedCategoryIds,
        primaryCategoryId: resolvedPrimaryCategoryId,
      );
      await _autoCategorizationService.clearPromptDismissal(
        counterparty: counterparty,
        flow: flow,
      );
    } else {
      await _autoCategorizationService.deleteRulesForCounterparty(
        counterparty,
        flow,
      );
    }

    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  bool _isLoanDebtManagedCategory(Category category) {
    return isLoanDebtCategory(category) || isRepaymentCategory(category);
  }

  Future<void> clearAutoCategorizationRuleForTransaction(
    Transaction transaction,
  ) async {
    if (!_autoCategorizationEnabled) return;

    final counterparty = resolvePrimaryCounterparty(transaction);
    if (counterparty == null) return;

    await _autoCategorizationService.deleteRulesForCounterparty(
      counterparty,
      autoCategorizationFlowForTransaction(transaction),
    );
    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> dismissAutoCategorizationPrompt(
    AutoCategorizationPromptDecision decision,
  ) async {
    await _autoCategorizationService.dismissPrompt(
      counterparty: decision.counterparty,
      flow: decision.flow,
    );
    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> deleteAutoCategorizationRule(
    AutoCategorizationRule rule,
  ) async {
    final id = rule.id;
    if (id == null) return;
    await _autoCategorizationService.deleteRule(id);
    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> clearAutoCategoryPromptDismissal(
    AutoCategoryPromptDismissal dismissal,
  ) async {
    final id = dismissal.id;
    if (id != null) {
      await _autoCategorizationService.clearPromptDismissalById(id);
    } else {
      await _autoCategorizationService.clearPromptDismissal(
        counterparty: dismissal.counterparty,
        flow: dismissal.flow,
      );
    }
    await _reloadAutoCategorizationState();
    _dataVersion += 1;
    notifyListeners();
  }

  Future<void> setAutoCategorizationEnabled(bool enabled) async {
    if (_autoCategorizationEnabled == enabled) return;
    await NotificationSettingsService.instance
        .setAutoCategorizationEnabled(enabled);
    _autoCategorizationEnabled = enabled;
    _dataVersion += 1;
    notifyListeners();
  }

  /// Gives the rule that was just set for the name on [transaction] to the
  /// other transactions with that name, wherever there is no category yet. One
  /// that somebody chose stays.
  ///
  /// Pass what the same rule filled in a moment ago as [earlier], and those
  /// follow it too. Returns what is filled in now, for [takeBackFilledIn].
  Future<FilledInTransactions> fillInEarlierTransactions(
    Transaction transaction, {
    FilledInTransactions earlier = FilledInTransactions.none,
  }) async {
    final name = _ruleNameOf(transaction);
    if (name == null) return FilledInTransactions.none;
    return _fillIn({name}, except: transaction.reference, earlier: earlier);
  }

  /// What a rule goes by: the name, and whether money comes in or goes out.
  (String, String)? _ruleNameOf(Transaction transaction) {
    final counterparty = resolvePrimaryCounterparty(transaction);
    return counterparty == null
        ? null
        : (
            _autoCategorizationService.normalizeCounterparty(counterparty),
            autoCategorizationFlowForTransaction(transaction),
          );
  }

  Future<FilledInTransactions> _fillIn(
    Set<(String, String)> names, {
    String? except,
    FilledInTransactions earlier = FilledInTransactions.none,
  }) async {
    if (!_autoCategorizationEnabled) return FilledInTransactions.none;
    final categoryIdsByName = <(String, String), List<int>>{};
    for (final rule in _autoCategorizationRules) {
      final name = (rule.normalizedCounterparty, rule.flow);
      if (!names.contains(name) ||
          !_categoryById.containsKey(rule.categoryId)) {
        continue;
      }
      final ids = categoryIdsByName.putIfAbsent(name, () => <int>[]);
      if (ids.contains(rule.categoryId)) continue;
      ids.insert(rule.isPrimary ? 0 : ids.length, rule.categoryId);
    }
    if (categoryIdsByName.isEmpty) return FilledInTransactions.none;

    final given = <String, List<int>>{};
    final updates = <Transaction>[];
    for (final transaction in _allTransactions) {
      final current = transaction.selectedCategoryIds;
      if (transaction.reference == except ||
          current.isNotEmpty && !earlier.holds(transaction)) {
        continue;
      }
      final ids = categoryIdsByName[_ruleNameOf(transaction)];
      if (ids == null || _isSelfTransfer(transaction)) continue;
      given[transaction.reference] = ids;
      if (listEquals(current, ids)) continue;
      updates
          .add(transaction.copyWith(categoryId: ids.first, categoryIds: ids));
    }
    await _saveCategoryChanges(
      updates,
      budgetCategoryIds: categoryIdsByName.values.expand((ids) => ids).toSet(),
    );
    return FilledInTransactions(given);
  }

  /// Takes the categories away again that a rule gave to earlier transactions,
  /// except where they were changed since.
  Future<void> takeBackFilledIn(FilledInTransactions filledIn) =>
      _saveCategoryChanges([
        for (final transaction in _allTransactions)
          if (filledIn.holds(transaction))
            transaction.copyWith(clearCategoryId: true, clearCategoryIds: true),
      ]);
}
