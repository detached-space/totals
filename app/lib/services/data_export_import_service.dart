import 'dart:convert';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/auto_categorization.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/budget.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/models/left_out_sms.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/transaction_category_split.dart';
import 'package:totals/models/transaction_location.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/loan_debt_entry.dart';
import 'package:totals/models/reimbursement_allocation.dart';
import 'package:totals/models/saved_location.dart';
import 'package:totals/utils/sms_message_classifier.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/models/user_account.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/budget_repository.dart';
import 'package:totals/repositories/category_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:totals/repositories/left_out_sms_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_location_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/reimbursement_repository.dart';
import 'package:totals/repositories/saved_location_repository.dart';
import 'package:totals/repositories/user_account_repository.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/account_registration_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/transaction_sms_source_service.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/loan_debt_utils.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/reimbursement_utils.dart';
import 'package:totals/utils/sms_transaction_source.dart';
import 'package:totals/utils/transaction_duplicate_detector.dart';

const int _dashenBankId = 4;

bool _isLoanDebtManagedCategory(Category category) {
  return isLoanDebtCategory(category) ||
      isRepaymentCategory(category) ||
      isReimbursementCategory(category);
}

class DataExportOptions {
  final Set<int>? bankIds;
  final DateTime? transactionStart;
  final DateTime? transactionEnd;
  final bool includeBudgets;
  final bool includeAutoCategorization;
  final bool includeFailedParses;
  final bool includeLoansAndDebts;
  final bool includeQuickAccessAccounts;

  const DataExportOptions({
    this.bankIds,
    this.transactionStart,
    this.transactionEnd,
    this.includeBudgets = true,
    this.includeAutoCategorization = true,
    this.includeFailedParses = true,
    this.includeLoansAndDebts = true,
    this.includeQuickAccessAccounts = true,
  });

  bool get isFullBackup =>
      bankIds == null &&
      transactionStart == null &&
      transactionEnd == null &&
      includeBudgets &&
      includeAutoCategorization &&
      includeFailedParses &&
      includeLoansAndDebts &&
      includeQuickAccessAccounts;

  bool get hasTransactionFilter =>
      bankIds != null || transactionStart != null || transactionEnd != null;

  bool includesBank(int? bankId) {
    final selectedBankIds = bankIds;
    if (selectedBankIds == null) return true;
    return bankId != null && selectedBankIds.contains(bankId);
  }

  bool includesTransaction(Transaction transaction) {
    if (!includesBank(transaction.bankId)) return false;
    if (transactionStart == null && transactionEnd == null) return true;

    final timestamp = DateTime.tryParse(transaction.time?.trim() ?? '');
    // Preserve legacy rows whose timestamps cannot be interpreted. Dropping
    // them silently would make a date-filtered backup unsafe as a backup.
    if (timestamp == null) return true;
    if (transactionStart != null && timestamp.isBefore(transactionStart!)) {
      return false;
    }
    if (transactionEnd != null && timestamp.isAfter(transactionEnd!)) {
      return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() {
    final selectedBanks = bankIds;
    final selectedBankIds =
        selectedBanks == null ? null : (selectedBanks.toList()..sort());
    return {
      'scope': isFullBackup ? 'full' : 'custom',
      if (selectedBankIds != null) 'bankIds': selectedBankIds,
      if (transactionStart != null)
        'transactionStart': transactionStart!.toIso8601String(),
      if (transactionEnd != null)
        'transactionEnd': transactionEnd!.toIso8601String(),
      'includeBudgets': includeBudgets,
      'includeAutoCategorization': includeAutoCategorization,
      'includeFailedParses': includeFailedParses,
      'includeLoansAndDebts': includeLoansAndDebts,
      'includeQuickAccessAccounts': includeQuickAccessAccounts,
    };
  }
}

class ExportBankSummary {
  final int id;
  final String name;
  final String shortName;
  final int accountCount;
  final int transactionCount;

  const ExportBankSummary({
    required this.id,
    required this.name,
    required this.shortName,
    required this.accountCount,
    required this.transactionCount,
  });
}

class DataImportOptions {
  final Set<int>? bankIds;
  final bool includeBudgets;
  final bool includeAutoCategorization;
  final bool includeFailedParses;
  final bool includeSmsPatterns;
  final bool includeLoansAndDebts;

  const DataImportOptions({
    this.bankIds,
    this.includeBudgets = true,
    this.includeAutoCategorization = true,
    this.includeFailedParses = true,
    this.includeSmsPatterns = true,
    this.includeLoansAndDebts = true,
  });

  bool get isFullImport =>
      bankIds == null &&
      includeBudgets &&
      includeAutoCategorization &&
      includeFailedParses &&
      includeSmsPatterns &&
      includeLoansAndDebts;

  bool includesBank(int? bankId) {
    final selectedBankIds = bankIds;
    if (selectedBankIds == null) return true;
    return bankId != null && selectedBankIds.contains(bankId);
  }
}

class BackupImportSummary {
  final int schemaVersion;
  final DateTime? exportDate;
  final bool isFilteredExport;
  final List<ExportBankSummary> banks;
  final int budgetCount;
  final int autoCategorizationRuleCount;
  final int failedParseCount;
  final int smsPatternCount;
  final int loanDebtEntryCount;

  const BackupImportSummary({
    required this.schemaVersion,
    required this.exportDate,
    required this.isFilteredExport,
    required this.banks,
    required this.budgetCount,
    required this.autoCategorizationRuleCount,
    required this.failedParseCount,
    required this.smsPatternCount,
    required this.loanDebtEntryCount,
  });
}

class DataExportImportService {
  static const int currentSchemaVersion = 15;
  static const int minimumSchemaVersion = 1;

  final AccountRepository _accountRepo = AccountRepository();
  final BudgetRepository _budgetRepo = BudgetRepository();
  final CategoryRepository _categoryRepo = CategoryRepository();
  final TransactionRepository _transactionRepo = TransactionRepository();
  TransactionLocationRepository get _transactionLocationRepo =>
      TransactionLocationRepository();
  SavedLocationRepository get _savedLocationRepo => SavedLocationRepository();
  final TransactionSourceSmsRepository _transactionSourceSmsRepo =
      TransactionSourceSmsRepository();
  final FailedParseRepository _failedParseRepo = FailedParseRepository();
  final LoanDebtRepository _loanDebtRepo = LoanDebtRepository();
  final ReimbursementRepository _reimbursementRepo = ReimbursementRepository();
  final UserAccountRepository _userAccountRepo = UserAccountRepository();
  final AutoCategorizationService _autoCategorizationService =
      AutoCategorizationService.instance;
  final SmsConfigService _smsConfigService = SmsConfigService();
  final TransactionSmsSourceService _transactionSmsSourceService =
      TransactionSmsSourceService();

  static String _bankSummaryLabel(
    int bankId,
    String? preferredName,
    String? alternateName,
  ) {
    if (bankId == CashConstants.bankId) return CashConstants.displayName;

    final preferred = preferredName?.trim();
    if (preferred != null && preferred.isNotEmpty) return preferred;

    final alternate = alternateName?.trim();
    if (alternate != null && alternate.isNotEmpty) return alternate;

    return 'Bank $bankId';
  }

  Future<List<ExportBankSummary>> getExportBankSummaries({
    bool includeQuickAccessAccounts = true,
  }) async {
    final banks = await _getBanksFromDb();
    final accounts = await _accountRepo.getAccounts();
    final transactions = await _transactionRepo.getTransactions();
    final userAccounts = await _userAccountRepo.getUserAccounts();

    final accountKeys = <String>{};
    final accountCounts = <int, int>{};
    for (final account in accounts) {
      final key = '${account.bank}::${account.accountNumber.trim()}';
      if (!accountKeys.add(key)) continue;
      accountCounts.update(account.bank, (count) => count + 1,
          ifAbsent: () => 1);
    }
    if (includeQuickAccessAccounts) {
      for (final account in userAccounts) {
        final key = '${account.bankId}::${account.accountNumber.trim()}';
        if (!accountKeys.add(key)) continue;
        accountCounts.update(account.bankId, (count) => count + 1,
            ifAbsent: () => 1);
      }
    }

    final transactionCounts = <int, int>{};
    for (final transaction in transactions) {
      final bankId = transaction.bankId;
      if (bankId == null) continue;
      transactionCounts.update(bankId, (count) => count + 1, ifAbsent: () => 1);
    }

    final banksById = {for (final bank in banks) bank.id: bank};
    final ids = <int>{
      ...accountCounts.keys,
      ...transactionCounts.keys,
    }.toList()
      ..sort((a, b) {
        final aBank = banksById[a];
        final bBank = banksById[b];
        final aName =
            _bankSummaryLabel(a, aBank?.name, aBank?.shortName).toLowerCase();
        final bName =
            _bankSummaryLabel(b, bBank?.name, bBank?.shortName).toLowerCase();
        final byName = aName.compareTo(bName);
        return byName != 0 ? byName : a.compareTo(b);
      });

    return ids.map((id) {
      final bank = banksById[id];
      return ExportBankSummary(
        id: id,
        name: _bankSummaryLabel(id, bank?.name, bank?.shortName),
        shortName: _bankSummaryLabel(id, bank?.shortName, bank?.name),
        accountCount: accountCounts[id] ?? 0,
        transactionCount: transactionCounts[id] ?? 0,
      );
    }).toList(growable: false);
  }

  /// Tells this phone's own backups from those of another phone. Each phone
  /// numbers its messages itself, so the numbers in another one's backup are
  /// other messages here.
  ///
  /// When Android moves Totals to a new phone, this comes along, and so do the
  /// old numbers. That's why nothing may go by such a number alone.
  static Future<String> _inboxId() async {
    const key = 'local_sms_inbox_id';
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(key);
    if (existing != null) return existing;
    final random = Random.secure();
    final id = base64Url.encode(List.generate(16, (_) => random.nextInt(256)));
    await prefs.setString(key, id);
    return id;
  }

  /// Export data to JSON. Defaults remain a full backup for compatibility.
  Future<String> exportAllData({
    DataExportOptions options = const DataExportOptions(),
  }) async {
    try {
      final accounts = await _accountRepo.getAccounts();
      final banks = await _getBanksFromDb();
      final budgets = await _budgetRepo.getAllBudgets();
      final categories = await _categoryRepo.getCategories();
      final userAccounts = await _userAccountRepo.getUserAccounts();
      final transactions = await _transactionRepo.getTransactions();
      final failedParses = await _failedParseRepo.getAll();
      final autoCategoryRules = await _autoCategorizationService.getRules();
      final autoCategoryPromptDismissals =
          await _autoCategorizationService.getDismissals();
      final loanDebtEntries = await _getLoanDebtEntriesFromDb();
      final loanDebtRepayments = await _getLoanDebtRepaymentsFromDb();
      final reimbursementAllocations =
          await _reimbursementRepo.getAllocations();
      final savedLocations = await _savedLocationRepo.getSavedLocations();
      final customPatternRepo = CustomSmsPatternRepository();
      final customBanks = await customPatternRepo.getBanks();
      final customPatterns = await customPatternRepo.getPatterns();
      final ignoredKinds = await IgnoredSmsKindRepository().getAll();
      final joinedSms = await JoinedSmsRepository().getAll();
      final leftOutSms = await LeftOutSmsRepository().getAll();

      final scopedAccounts =
          accounts.where((account) => options.includesBank(account.bank));
      final startOf = <Account, DateTime?>{
        for (final account in scopedAccounts)
          account: await AccountHistoryChoice.startOf(
            bankId: account.bank,
            accountNumber: account.accountNumber,
          ),
      };
      final scopedUserAccounts =
          userAccounts.where((account) => options.includesBank(account.bankId));
      final scopedTransactions =
          transactions.where(options.includesTransaction).toList();
      final scopedTransactionReferences = scopedTransactions
          .map((transaction) => transaction.reference)
          .toSet();
      final scopedTransactionLocations =
          await _transactionLocationRepo.getForTransactionReferences(
        scopedTransactionReferences,
      );
      final locationNamesByReference = <String, String?>{
        for (final location in scopedTransactionLocations)
          location.transactionReference: location.placeName,
      };
      final scopedSavedLocationIds = scopedTransactionLocations
          .map((location) => location.savedLocationId)
          .whereType<String>()
          .toSet();
      final scopedSavedLocations = options.hasTransactionFilter
          ? savedLocations.where(
              (location) => scopedSavedLocationIds.contains(location.id),
            )
          : savedLocations;
      await _transactionSmsSourceService.captureAvailableSources(
        scopedTransactions,
      );
      final scopedTransactionSourceSms =
          await _transactionSourceSmsRepo.getForTransactionReferences(
        scopedTransactionReferences,
      );
      final scopedLoanDebtEntries = !options.includeLoansAndDebts
          ? const <LoanDebtEntry>[]
          : !options.hasTransactionFilter
              ? loanDebtEntries
              : loanDebtEntries.where(
                  (entry) => scopedTransactionReferences.contains(
                    entry.transactionReference,
                  ),
                );
      final scopedLoanDebtRepayments = !options.includeLoansAndDebts
          ? const <LoanDebtRepayment>[]
          : !options.hasTransactionFilter
              ? loanDebtRepayments
              : loanDebtRepayments.where(
                  (repayment) =>
                      scopedTransactionReferences.contains(
                        repayment.repaymentTransactionReference,
                      ) &&
                      scopedTransactionReferences.contains(
                        repayment.loanDebtTransactionReference,
                      ),
                );
      final scopedReimbursementAllocations = !options.hasTransactionFilter
          ? reimbursementAllocations
          : reimbursementAllocations.where(
              (allocation) =>
                  scopedTransactionReferences.contains(
                    allocation.reimbursementTransactionReference,
                  ) &&
                  scopedTransactionReferences.contains(
                    allocation.expenseTransactionReference,
                  ),
            );

      final exportData = {
        'inboxId': await _inboxId(),
        'schemaVersion': currentSchemaVersion,
        'version': '1.0',
        'exportDate': DateTime.now().toIso8601String(),
        if (!options.isFullBackup) 'exportOptions': options.toJson(),
        'accounts': scopedAccounts
            .map(
              (account) => <String, dynamic>{
                ..._portableAccountData(account.toJson()),
                // Added without its old payments.
                if (startOf[account] case final start?)
                  'paymentsFrom': start.toIso8601String(),
              },
            )
            .toList(),
        // Keep the complete bank configuration even for a filtered export.
        // Older Totals versions replace their bank table during import.
        'banks': banks.map((b) => b.toJson()).toList(),
        'budgets': options.includeBudgets
            ? budgets.map((b) => b.toJson()).toList()
            : [],
        // Categories are dependencies of transactions, budgets and rules.
        'categories': categories.map((c) => c.toJson()).toList(),
        'userAccounts': options.includeQuickAccessAccounts
            ? scopedUserAccounts.map((a) => a.toJson()).toList()
            : [],
        'transactions': scopedTransactions
            .map((transaction) => _portableTransactionData(transaction.toJson())
              ..['locationName'] =
                  locationNamesByReference[transaction.reference])
            .toList(),
        'savedLocations': scopedSavedLocations
            .map((location) => location.toBackupJson())
            .toList(),
        'transactionLocations': scopedTransactionLocations
            .map((location) => location.toBackupJson())
            .toList(),
        'transactionSourceSms': scopedTransactionSourceSms
            .map((sourceSms) => sourceSms.toJson())
            .toList(),
        'failedParses': options.includeFailedParses
            ? failedParses.map((f) => f.toJson()).toList()
            : [],
        'autoCategoryRules': options.includeAutoCategorization
            ? autoCategoryRules.map((rule) => rule.toJson()).toList()
            : [],
        'autoCategoryPromptDismissals': options.includeAutoCategorization
            ? autoCategoryPromptDismissals
                .map((dismissal) => dismissal.toJson())
                .toList()
            : [],
        'loanDebtEntries':
            scopedLoanDebtEntries.map((e) => e.toJson()).toList(),
        'loanDebtRepayments':
            scopedLoanDebtRepayments.map((e) => e.toJson()).toList(),
        'reimbursementAllocations':
            scopedReimbursementAllocations.map((e) => e.toJson()).toList(),
        // What the user taught Totals: banks they added or gave a new
        // sender, the patterns for them, and the kinds of messages they said
        // aren't payments. Without these, a restored phone can't read those
        // banks, and one the user added shows up as "Bank 10000".
        'customBanks': customBanks
            .where((bank) => options.includesBank(bank.id))
            .map((bank) => bank.toJson())
            .toList(),
        'customSmsPatterns': customPatterns
            .where((pattern) => options.includesBank(pattern.bankId))
            .map((pattern) => pattern.toJson())
            .toList(),
        'ignoredSmsKinds': ignoredKinds
            .where(
              (kind) =>
                  options.bankIds == null ||
                  options.includesBank(_scopeBankId(kind.scope)),
            )
            .map((kind) => kind.toJson())
            .toList(),
        // The second SMS about a payment. Without these, a phone that reads
        // its inbox after a restore can take one for a payment of its own.
        'joinedSms': joinedSms
            .where(
              (joined) =>
                  options.includesBank(joined.bankId) &&
                  ((options.transactionStart == null &&
                          options.transactionEnd == null) ||
                      scopedTransactionReferences
                          .contains(joined.transactionReference)),
            )
            .map((joined) => joined.toJson())
            .toList(),
        // The SMS of payments that were deleted or typed in by hand. Without
        // these, the next lesson brings them in again.
        'leftOutSms': leftOutSms
            .where((message) => options.includesBank(message.bankId))
            .map((message) => message.toJson())
            .toList(),
      };

      return jsonEncode(exportData);
    } catch (e) {
      throw Exception('Failed to export data: $e');
    }
  }

  /// Import data from JSON (appends to existing data).
  ///
  /// [options] defaults to the historical import-everything behavior.
  Future<void> importAllData(
    String jsonData, {
    DataImportOptions options = const DataImportOptions(),
  }) async {
    try {
      final data = prepareImportPayload(jsonData, options: options);
      if (data['inboxId'] != await _inboxId()) {
        for (final key in [
          'transactions',
          'transactionSourceSms',
          'joinedSms',
          'leftOutSms'
        ]) {
          data[key] = [
            for (final row in _asMapList(data[key]))
              row
                ..remove(
                    key == 'transactions' ? 'sourceMessageId' : 'messageId'),
          ];
        }
      }
      final db = await DatabaseHelper.instance.database;
      await _moveClashingCustomBanks(data);

      final categoriesRaw = _asMapList(data['categories']);
      final categoryIdsCanBeMapped = categoriesRaw.isNotEmpty;

      String normalizedFlow(String? flow) {
        final normalized = flow?.trim().toLowerCase();
        return normalized == 'income' ? 'income' : 'expense';
      }

      String categoryKey(String name, String flow) {
        return '${name.trim().toLowerCase()}|${normalizedFlow(flow)}';
      }

      final Map<int, int> categoryIdMap = {};

      // Import banks (replace - configuration)
      final banksRaw = _asMapList(data['banks']);
      if (banksRaw.isNotEmpty) {
        final banksList =
            banksRaw.map(Bank.fromJson).map(_normalizeImportedBank).toList();

        if (banksList.isNotEmpty) {
          await db.delete('banks');
          final batch = db.batch();
          for (final bank in banksList) {
            batch.insert(
              'banks',
              {
                'id': bank.id,
                'name': bank.name,
                'shortName': bank.shortName,
                'codes': jsonEncode(bank.codes),
                'image': bank.image,
                'maskPattern': bank.maskPattern,
                'uniformMasking': bank.uniformMasking == null
                    ? null
                    : (bank.uniformMasking! ? 1 : 0),
                'simBased':
                    bank.simBased == null ? null : (bank.simBased! ? 1 : 0),
                'colors': bank.colors != null ? jsonEncode(bank.colors) : null,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }
      }

      // Import what the user taught (append, skip duplicates)
      final taughtImported = await _importTaughtData(data);

      // Import categories (append, skip duplicates)
      if (categoriesRaw.isNotEmpty) {
        final categoriesList = categoriesRaw.map(Category.fromJson).toList();

        final existingCategories = await _categoryRepo.getCategories();
        final builtInKeyMap = <String, Category>{};
        final nameFlowMap = <String, Category>{};

        for (final category in existingCategories) {
          final builtInKey = category.builtInKey?.trim();
          if (builtInKey != null && builtInKey.isNotEmpty) {
            builtInKeyMap[builtInKey] = category;
          }
          nameFlowMap[categoryKey(category.name, category.flow)] = category;
        }

        for (final category in categoriesList) {
          final exportId = category.id;
          final name = category.name.trim();
          if (name.isEmpty) {
            continue;
          }

          final builtInKey = category.builtInKey?.trim();
          final flow = normalizedFlow(category.flow);
          final key = categoryKey(name, flow);
          final isBuiltIn = builtInKey != null && builtInKey.isNotEmpty
              ? true
              : category.builtIn;

          Category? existing;
          if (builtInKey != null && builtInKey.isNotEmpty) {
            existing = builtInKeyMap[builtInKey];
          }
          existing ??= nameFlowMap[key];

          if (existing != null) {
            if (exportId != null && existing.id != null) {
              categoryIdMap[exportId] = existing.id!;
            }
            continue;
          }

          final insertId = await db.insert(
            'categories',
            {
              'name': name,
              'essential': category.essential ? 1 : 0,
              'uncategorized': category.uncategorized ? 1 : 0,
              'iconKey': category.iconKey,
              'description': category.description,
              'flow': flow,
              'recurring': category.recurring ? 1 : 0,
              'builtIn': isBuiltIn ? 1 : 0,
              'builtInKey': category.builtInKey,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );

          int? resolvedId = insertId == 0 ? null : insertId;
          if (resolvedId == null) {
            List<Map<String, dynamic>> match = [];
            if (builtInKey != null && builtInKey.isNotEmpty) {
              match = await db.query(
                'categories',
                columns: ['id'],
                where: 'builtInKey = ?',
                whereArgs: [builtInKey],
                limit: 1,
              );
            }
            if (match.isEmpty) {
              match = await db.query(
                'categories',
                columns: ['id'],
                where: 'name = ? COLLATE NOCASE AND flow = ?',
                whereArgs: [name, flow],
                limit: 1,
              );
            }
            if (match.isNotEmpty) {
              resolvedId = match.first['id'] as int?;
            }
          }

          if (resolvedId != null) {
            if (exportId != null) {
              categoryIdMap[exportId] = resolvedId;
            }
            final insertedCategory = category.copyWith(
                id: resolvedId, flow: flow, builtIn: isBuiltIn);
            if (builtInKey != null && builtInKey.isNotEmpty) {
              builtInKeyMap[builtInKey] = insertedCategory;
            }
            nameFlowMap[key] = insertedCategory;
          }
        }
      }

      // Import accounts (append, skip duplicates)
      // Use repository to ensure they're associated with active profile
      final accountsRaw = _asMapList(data['accounts']);
      if (accountsRaw.isNotEmpty) {
        final existingAccountKeys = await _getExistingAccountKeys(db);
        final accountsList = <Account>[];
        for (final rawAccount in accountsRaw) {
          final account = Account.fromJson(rawAccount);
          final accountNumber = account.accountNumber.trim();
          if (accountNumber.isEmpty) {
            continue;
          }
          final key = _accountKey(accountNumber, account.bank);
          if (existingAccountKeys.contains(key)) {
            // Preserve local account balances for existing accounts.
            continue;
          }
          final known = await _accountRepo.accountWithNumber(
            accountNumber,
            account.bank,
          );
          if (known != null) {
            // The same account: one of the two has the number the way an SMS
            // shows it. The whole one stays.
            await AccountRegistrationService()
                .completeAccount(known, wholeNumber: accountNumber);
            continue;
          }

          accountsList.add(
            Account(
              accountNumber: accountNumber,
              bank: account.bank,
              balance: account.balance,
              accountHolderName: account.accountHolderName,
              settledBalance: account.settledBalance,
              pendingCredit: account.pendingCredit,
              profileId: account.profileId,
              includeInTotals: account.includeInTotals,
              isDormant: account.isDormant,
              isDefault: account.isDefault,
            ),
          );
          existingAccountKeys.add(key);
          final start =
              DateTime.tryParse(rawAccount['paymentsFrom']?.toString() ?? '');
          if (start != null) {
            await AccountHistoryChoice.restore(
              bankId: account.bank,
              accountNumber: accountNumber,
              start: start,
            );
          }
        }
        // Use saveAllAccounts which will auto-associate with active profile
        if (accountsList.isNotEmpty) {
          await _accountRepo.saveAllAccounts(accountsList);
        }
      }

      // Import saved user accounts (append, skip duplicates based on account+bank)
      final userAccountsRaw = _asMapList(data['userAccounts']);
      if (userAccountsRaw.isNotEmpty) {
        final userAccountsList =
            userAccountsRaw.map(UserAccount.fromJson).toList();
        final batch = db.batch();
        for (final account in userAccountsList) {
          batch.insert(
            'user_accounts',
            {
              'accountNumber': account.accountNumber,
              'bankId': account.bankId,
              'accountHolderName': account.accountHolderName,
              'createdAt': account.createdAt,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await batch.commit(noResult: true);
      }

      // Import transactions (append, skip duplicates based on reference)
      // Use repository to ensure they're associated with active profile
      final transactionsRaw = _asMapList(data['transactions']);
      final joinedSms = _asMapList(data['joinedSms'])
          .map(JoinedSms.tryFromJson)
          .whereType<JoinedSms>()
          .toList();
      if (transactionsRaw.isNotEmpty) {
        final existingReferences = await _getExistingTransactionReferences(db);
        final existingSourceMessageIds =
            await _getExistingTransactionSourceValues(db, 'sourceMessageId');
        final knownSms = await _getKnownSms(db, existingReferences);
        final taughtBankIds = {
          for (final pattern
              in await CustomSmsPatternRepository().getPatterns())
            pattern.bankId,
        };
        final joinedByReference = <String, List<JoinedSms>>{};
        for (final joined in joinedSms) {
          joinedByReference
              .putIfAbsent(joined.transactionReference, () => <JoinedSms>[])
              .add(joined);
        }
        final transactionsList = <Transaction>[];

        for (final rawTransaction in transactionsRaw) {
          var transaction = Transaction.fromJson(rawTransaction);
          final reference = transaction.reference.trim();
          if (reference.isEmpty || existingReferences.contains(reference)) {
            continue;
          }
          // With two SMS about it, this phone can have saved the payment from
          // the one and the backup from the other.
          final seconds = joinedByReference[reference] ?? const <JoinedSms>[];
          if (_transactionSourceExists(
                transaction,
                sourceMessageIds: existingSourceMessageIds,
                knownSms: knownSms,
                isTaught: taughtBankIds.contains(transaction.bankId),
              ) ||
              seconds.any((joined) => _isKnownSms(
                    joined.fingerprint,
                    joined.receivedAt,
                    canRepeat: joined.number == null,
                    knownSms: knownSms,
                  ))) {
            joinedSms.removeWhere(seconds.contains);
            continue;
          }

          if (reference != transaction.reference) {
            transaction = transaction.copyWith(reference: reference);
          }

          final sourceCategoryIds = transaction.selectedCategoryIds;
          var mappedSplitAmounts = false;
          if (transaction.hasCategorySplit) {
            final mappedSplits = <TransactionCategorySplit>[];
            for (final split in transaction.categorySplits!) {
              final mappedId = categoryIdMap[split.categoryId] ??
                  (categoryIdsCanBeMapped ? null : split.categoryId);
              if (mappedId == null) continue;
              mappedSplits.add(
                TransactionCategorySplit(
                  categoryId: mappedId,
                  amountMinor: split.amountMinor,
                ),
              );
            }
            if (mappedSplits.length == transaction.categorySplits!.length) {
              final mapped = transaction.copyWith(
                categorySplits: mappedSplits,
              );
              if (mapped.hasCategorySplit) {
                transaction = mapped;
                mappedSplitAmounts = true;
              }
            }
          }

          if (!mappedSplitAmounts && sourceCategoryIds.isNotEmpty) {
            final mappedCategoryIds = <int>[];
            for (final sourceId in sourceCategoryIds) {
              final mappedId = categoryIdMap[sourceId];
              if (mappedId != null) {
                mappedCategoryIds.add(mappedId);
              } else if (!categoryIdsCanBeMapped) {
                mappedCategoryIds.add(sourceId);
              }
            }

            int? mappedPrimaryCategoryId;
            final sourcePrimaryCategoryId = transaction.categoryId;
            if (sourcePrimaryCategoryId != null) {
              mappedPrimaryCategoryId =
                  categoryIdMap[sourcePrimaryCategoryId] ??
                      (categoryIdsCanBeMapped ? null : sourcePrimaryCategoryId);
            }

            if (mappedCategoryIds.isNotEmpty) {
              transaction = transaction.copyWith(
                categoryId: mappedPrimaryCategoryId ?? mappedCategoryIds.first,
                categoryIds: mappedCategoryIds,
              );
            } else if (categoryIdsCanBeMapped) {
              // If categories are included but none of the referenced IDs are
              // resolvable, clear the category linkage instead of keeping stale
              // foreign keys from the source database.
              transaction = transaction.copyWith(
                clearCategoryId: true,
                clearCategoryIds: true,
              );
            }
          }

          transactionsList.add(transaction);
          existingReferences.add(reference);
          _trackTransactionSource(
            transaction,
            sourceMessageIds: existingSourceMessageIds,
            knownSms: knownSms,
          );
        }

        // Use saveAllTransactions which will auto-associate with active profile
        if (transactionsList.isNotEmpty) {
          await _transactionRepo.saveAllTransactions(transactionsList);
        }

        await _removeImportedDashenDuplicates();
        await _removeImportedLegacySmsDuplicates();
      }

      // Source messages are restored independently so an existing transaction
      // can gain its original SMS even when the transaction itself was skipped
      // as a duplicate during an append import.
      final transactionSourceSmsRaw = _asMapList(data['transactionSourceSms']);
      if (transactionSourceSmsRaw.isNotEmpty) {
        final existingReferences = await _getExistingTransactionReferences(db);
        final sourceMessages = transactionSourceSmsRaw
            .map(TransactionSourceSms.fromJson)
            .where(
              (sourceSms) =>
                  existingReferences.contains(sourceSms.transactionReference),
            );
        await _transactionSourceSmsRepo.upsertAll(sourceMessages);
      }
      await JoinedSmsRepository().restore(joinedSms);
      await LeftOutSmsRepository().restore(
        _asMapList(data['leftOutSms'])
            .map(LeftOutSms.tryFromJson)
            .whereType<LeftOutSms>(),
      );

      final savedLocationsRaw = _asMapList(data['savedLocations']);
      if (savedLocationsRaw.isNotEmpty) {
        final savedLocations = <SavedLocation>[];
        for (final row in savedLocationsRaw) {
          try {
            savedLocations.add(SavedLocation.fromBackupJson(row));
          } on FormatException {
            // Skip malformed saved places without blocking the remaining
            // backup from being restored.
          }
        }
        await _savedLocationRepo.restoreLocations(savedLocations);
      }

      // Locations are restored independently so importing a backup can fill in
      // a missing location for a transaction that already exists locally.
      // Existing local locations win to avoid replacing newer device data.
      final transactionLocationsRaw = _asMapList(data['transactionLocations']);
      if (transactionLocationsRaw.isNotEmpty) {
        final availableSavedLocationIds =
            (await _savedLocationRepo.getSavedLocations())
                .map((location) => location.id)
                .toSet();
        final exportedLocationNamesByReference = <String, String>{};
        for (final row in transactionsRaw) {
          final reference = row['reference']?.toString().trim() ?? '';
          if (reference.isEmpty) continue;
          try {
            final locationName = normalizeTransactionPlaceName(
              row['locationName']?.toString(),
            );
            if (locationName != null) {
              exportedLocationNamesByReference[reference] = locationName;
            }
          } on ArgumentError {
            // Ignore invalid transaction-level enrichment. The canonical
            // transactionLocations row is validated independently below.
          }
        }
        final locations = <TransactionLocation>[];
        for (final row in transactionLocationsRaw) {
          try {
            final locationRow = Map<String, dynamic>.from(row);
            final reference =
                locationRow['transactionReference']?.toString().trim() ?? '';
            final canonicalName =
                locationRow['placeName']?.toString().trim() ?? '';
            if (canonicalName.isEmpty) {
              final exportedName = exportedLocationNamesByReference[reference];
              if (exportedName != null) {
                locationRow['placeName'] = exportedName;
              }
            }
            final savedLocationId =
                locationRow['savedLocationId']?.toString().trim();
            if (savedLocationId != null &&
                savedLocationId.isNotEmpty &&
                !availableSavedLocationIds.contains(savedLocationId)) {
              locationRow['savedLocationId'] = null;
            }
            locations.add(TransactionLocation.fromBackupJson(locationRow));
          } on FormatException {
            // Skip malformed or legacy rows without blocking the rest of the
            // backup from being restored.
          }
        }
        await _transactionLocationRepo.restoreLocations(locations);
      }

      // Restore reimbursement links only after both sides of each relationship
      // exist. Stable transaction references make this independent of row IDs,
      // accounts, category renames, and the date the reimbursement arrived.
      final reimbursementRaw = _asMapList(data['reimbursementAllocations']);
      if (reimbursementRaw.isNotEmpty) {
        final existingReferences = await _getExistingTransactionReferences(db);
        final allocationsByReimbursement =
            <String, List<ReimbursementAllocationDraft>>{};
        for (final row in reimbursementRaw) {
          final reimbursementReference =
              row['reimbursementTransactionReference']?.toString().trim() ?? '';
          final expenseReference =
              row['expenseTransactionReference']?.toString().trim() ?? '';
          final rawAmount = row['appliedAmount'];
          final amount = rawAmount is num
              ? rawAmount.toDouble()
              : double.tryParse(rawAmount?.toString().trim() ?? '');
          if (reimbursementReference.isEmpty ||
              expenseReference.isEmpty ||
              amount == null ||
              !amount.isFinite ||
              amount <= 0 ||
              !existingReferences.contains(reimbursementReference) ||
              !existingReferences.contains(expenseReference)) {
            continue;
          }
          allocationsByReimbursement
              .putIfAbsent(
                reimbursementReference,
                () => <ReimbursementAllocationDraft>[],
              )
              .add(
                ReimbursementAllocationDraft(
                  expenseTransactionReference: expenseReference,
                  appliedAmount: amount,
                ),
              );
        }
        for (final entry in allocationsByReimbursement.entries) {
          try {
            await _reimbursementRepo.replaceForReimbursement(
              reimbursementTransactionReference: entry.key,
              allocations: entry.value,
            );
          } catch (_) {
            // A malformed or stale relationship should not prevent the rest of
            // an otherwise valid backup from being restored.
          }
        }
      }

      // Import budgets (append, skip duplicates)
      final budgetsRaw = _asMapList(data['budgets']);
      if (budgetsRaw.isNotEmpty) {
        String budgetKey(Budget budget) {
          final name = budget.name.trim().toLowerCase();
          final type = budget.type.trim().toLowerCase();
          final category = budget.selectedCategoryIds.toList()
            ..sort((a, b) => a - b);
          final start = budget.startDate.toIso8601String();
          final end = budget.endDate?.toIso8601String() ?? '';
          final amount = budget.amount.toStringAsFixed(2);
          final threshold = budget.alertThreshold.toStringAsFixed(2);
          final rollover = budget.rollover ? '1' : '0';
          final isActive = budget.isActive ? '1' : '0';
          final timeFrame = (budget.timeFrame ?? '').trim().toLowerCase();
          final calendar = budget.calendar.trim().toLowerCase();
          return '$name|$type|$amount|$category|$start|$end|$rollover|$threshold|$isActive|$timeFrame|$calendar';
        }

        final existingBudgets = await _budgetRepo.getAllBudgets();
        final existingKeys = existingBudgets.map(budgetKey).toSet();

        final budgetsList = budgetsRaw.map(Budget.fromJson).map((budget) {
          final sourceIds = budget.selectedCategoryIds;
          if (sourceIds.isEmpty) return budget;
          final mappedIds = <int>[];
          for (final id in sourceIds) {
            final mapped = categoryIdMap[id];
            if (mapped != null) {
              mappedIds.add(mapped);
            }
          }
          if (mappedIds.isNotEmpty) {
            mappedIds.sort();
            final deduped = mappedIds.toSet().toList(growable: false);
            return budget.copyWith(
              categoryId: deduped.first,
              categoryIds: deduped,
            );
          }
          if (categoryIdsCanBeMapped) {
            final cleared = Map<String, dynamic>.from(budget.toJson());
            cleared['categoryId'] = null;
            cleared['categoryIds'] = null;
            return Budget.fromJson(cleared);
          }
          return budget;
        }).toList();

        for (final budget in budgetsList) {
          final key = budgetKey(budget);
          if (existingKeys.contains(key)) continue;
          final dataToSave = budget.toDb();
          dataToSave.remove('id');
          await db.insert(
            'budgets',
            dataToSave,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          existingKeys.add(key);
        }
      }

      // Import loan/debt state after transactions/categories exist. Row IDs are
      // intentionally ignored; transactionReference is the stable identity.
      final loanDebtRaw = _asMapList(data['loanDebtEntries']);
      final loanDebtEntriesByReference = <String, LoanDebtEntry>{};
      if (loanDebtRaw.isNotEmpty) {
        final batch = db.batch();
        for (final rawEntry in loanDebtRaw) {
          final entry = LoanDebtEntry.fromJson(rawEntry);
          final reference = entry.transactionReference.trim();
          final personName = entry.personName.trim();
          if (reference.isEmpty || personName.isEmpty) continue;
          loanDebtEntriesByReference[reference] = entry;
          final entryData = entry.toDb()..remove('id');
          entryData['transactionReference'] = reference;
          entryData['personName'] = personName;
          batch.insert(
            'loan_debt_entries',
            entryData,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      final loanDebtRepaymentRaw = _asMapList(data['loanDebtRepayments']);
      if (loanDebtRepaymentRaw.isNotEmpty) {
        final repaymentAllocationsByReference =
            <String, List<LoanDebtRepaymentAllocation>>{};
        for (final rawRepayment in loanDebtRepaymentRaw) {
          final repayment = LoanDebtRepayment.fromJson(rawRepayment);
          final repaymentReference =
              repayment.repaymentTransactionReference.trim();
          final loanDebtReference =
              repayment.loanDebtTransactionReference.trim();
          if (repaymentReference.isEmpty ||
              loanDebtReference.isEmpty ||
              repayment.appliedAmount <= 0) {
            continue;
          }
          repaymentAllocationsByReference
              .putIfAbsent(
                repaymentReference,
                () => <LoanDebtRepaymentAllocation>[],
              )
              .add(
                LoanDebtRepaymentAllocation(
                  loanDebtTransactionReference: loanDebtReference,
                  appliedAmount: repayment.appliedAmount,
                ),
              );
        }
        for (final entry in repaymentAllocationsByReference.entries) {
          final surplusEntry = loanDebtEntriesByReference[entry.key];
          final isSurplusEntry =
              surplusEntry?.source == LoanDebtEntrySource.repaymentSurplus ||
                  surplusEntry?.principalAmount != null;
          try {
            await _loanDebtRepo.saveRepaymentFlow(
              repaymentTransactionReference: entry.key,
              allocations: entry.value,
              surplusPersonName:
                  isSurplusEntry ? surplusEntry?.personName : null,
              surplusDirection: isSurplusEntry ? surplusEntry?.direction : null,
              surplusPrincipalAmount:
                  isSurplusEntry ? surplusEntry?.principalAmount : null,
              allowResolvedTargets: true,
            );
          } catch (_) {}
        }
      }

      // Import explicit auto-category rules.
      final autoCategoryRulesRaw = _asMapList(data['autoCategoryRules']);
      if (autoCategoryRulesRaw.isNotEmpty) {
        final rules = autoCategoryRulesRaw
            .map(AutoCategorizationRule.fromJson)
            .toList(growable: false);
        final categoriesById = {
          for (final category in await _categoryRepo.getCategories())
            if (category.id != null) category.id!: category,
        };
        final batch = db.batch();
        for (final rule in rules) {
          final categoryId = categoryIdMap[rule.categoryId] ?? rule.categoryId;
          if (categoryId == 0) continue;
          if (categoryIdsCanBeMapped &&
              categoryIdMap.isNotEmpty &&
              categoryId == rule.categoryId &&
              !categoryIdMap.containsKey(rule.categoryId)) {
            continue;
          }
          final category = categoriesById[categoryId];
          if (category == null || _isLoanDebtManagedCategory(category)) {
            continue;
          }
          batch.insert(
            'auto_category_rules',
            {
              'counterparty': rule.counterparty,
              'normalizedCounterparty': rule.normalizedCounterparty.isNotEmpty
                  ? rule.normalizedCounterparty
                  : _autoCategorizationService.normalizeCounterparty(
                      rule.counterparty,
                    ),
              'flow': rule.flow,
              'categoryId': categoryId,
              'isPrimary': rule.isPrimary ? 1 : 0,
              'createdAt': rule.createdAt,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      // Import dismissed prompts.
      final autoCategoryPromptDismissalsRaw =
          _asMapList(data['autoCategoryPromptDismissals']);
      if (autoCategoryPromptDismissalsRaw.isNotEmpty) {
        final dismissals = autoCategoryPromptDismissalsRaw
            .map(AutoCategoryPromptDismissal.fromJson)
            .toList(growable: false);
        final batch = db.batch();
        for (final dismissal in dismissals) {
          batch.insert(
            'auto_category_prompt_dismissals',
            {
              'counterparty': dismissal.counterparty,
              'normalizedCounterparty':
                  dismissal.normalizedCounterparty.isNotEmpty
                      ? dismissal.normalizedCounterparty
                      : _autoCategorizationService.normalizeCounterparty(
                          dismissal.counterparty,
                        ),
              'flow': dismissal.flow,
              'createdAt': dismissal.createdAt,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      // Import legacy receiver category mappings by converting them into
      // flow-aware auto-category rules.
      final mappingsRaw = _asMapList(data['receiverCategoryMappings']);
      if (mappingsRaw.isNotEmpty) {
        final categoriesById = {
          for (final category in await _categoryRepo.getCategories())
            if (category.id != null) category.id!: category,
        };
        final batch = db.batch();
        for (final mapping in mappingsRaw) {
          final categoryId = _asInt(mapping['categoryId']);
          final mappedId =
              categoryId == null ? null : categoryIdMap[categoryId];
          if (mappedId == null &&
              categoryId != null &&
              categoryIdsCanBeMapped) {
            // Skip unresolved mappings when categories are part of the backup.
            continue;
          }
          final resolvedCategoryId = mappedId ?? categoryId;
          if (resolvedCategoryId == null) continue;
          final category = categoriesById[resolvedCategoryId];
          if (category == null) continue;
          if (_isLoanDebtManagedCategory(category)) continue;
          final rawCounterparty = mapping['accountNumber']?.toString().trim();
          if (rawCounterparty == null || rawCounterparty.isEmpty) continue;
          batch.insert(
            'auto_category_rules',
            {
              'counterparty': rawCounterparty,
              'normalizedCounterparty':
                  _autoCategorizationService.normalizeCounterparty(
                rawCounterparty,
              ),
              'flow': _autoCategorizationService.normalizeFlow(category.flow),
              'categoryId': resolvedCategoryId,
              'isPrimary': 1,
              'createdAt':
                  mapping['createdAt'] ?? DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }

      // Import failed parses (append)
      final failedParsesRaw = _asMapList(data['failedParses']);
      if (failedParsesRaw.isNotEmpty) {
        final batch = db.batch();
        for (final json in failedParsesRaw) {
          if (SmsMessageClassifier.isVerification(
              json['body']?.toString() ?? '')) {
            continue;
          }
          final failedParse = FailedParse.fromJson(json);
          batch.insert('failed_parses', {
            'address': failedParse.address,
            'body': failedParse.body,
            'reason': failedParse.reason,
            'timestamp': failedParse.timestamp,
          });
        }
        await batch.commit(noResult: true);
      }

      // Import SMS patterns (replace - these are configuration)
      final smsPatternsRaw = _asMapList(data['smsPatterns']);
      if (smsPatternsRaw.isNotEmpty) {
        final patternsList = smsPatternsRaw.map(SmsPattern.fromJson).toList();
        await _smsConfigService.savePatterns(patternsList);
      }

      if (taughtImported) {
        // Banks and senders changed under the services that cache them.
        await CustomPatternService.instance.refreshAfterRestore();
      }

      // Older Totals backups predate durable account ownership. Reconnect
      // imported SMS rows to the original inbox before the UI builds account
      // totals; ambiguous rows remain in Other transactions.
      try {
        await AccountOwnershipService.instance.reconcile();
      } catch (_) {
        // Import is already committed. Ownership repair is best-effort and
        // ambiguous rows remain available for a later account reparse.
      }
    } catch (e) {
      throw Exception('Failed to import data: $e');
    }
  }

  static Map<String, dynamic> normalizeImportPayload(String jsonData) {
    final decoded = jsonDecode(jsonData);
    if (decoded is! Map) {
      throw const FormatException('Backup data must be a JSON object.');
    }
    final raw = Map<String, dynamic>.from(decoded.cast<String, dynamic>());
    final schemaVersion = _resolveSchemaVersion(raw);

    if (schemaVersion < minimumSchemaVersion) {
      throw FormatException(
          'Unsupported backup schema version: $schemaVersion');
    }
    if (schemaVersion > currentSchemaVersion) {
      throw FormatException(
        'Backup schema v$schemaVersion is newer than supported '
        'v$currentSchemaVersion. Update the app and try again.',
      );
    }

    return {
      'schemaVersion': schemaVersion,
      'version': raw['version'],
      'inboxId': raw['inboxId'],
      'exportDate': raw['exportDate'],
      'exportOptions': raw['exportOptions'] is Map
          ? Map<String, dynamic>.from(
              (raw['exportOptions'] as Map).cast<String, dynamic>(),
            )
          : null,
      'accounts': _readList(raw, 'accounts')
          .map(_portableAccountEntry)
          .toList(growable: false),
      'banks': _readList(raw, 'banks'),
      'budgets': _readList(raw, 'budgets'),
      'categories': _readList(raw, 'categories'),
      'userAccounts': _readList(
        raw,
        'userAccounts',
        aliases: const ['user_accounts'],
      ),
      'transactions': _readList(raw, 'transactions')
          .map(_portableTransactionEntry)
          .toList(growable: false),
      'savedLocations': _readList(
        raw,
        'savedLocations',
        aliases: const ['saved_locations'],
      ),
      'transactionLocations': _readList(
        raw,
        'transactionLocations',
        aliases: const ['transaction_locations'],
      ),
      'transactionSourceSms': _readList(
        raw,
        'transactionSourceSms',
        aliases: const [
          'transaction_source_sms',
          'sourceSms',
          'source_sms',
        ],
      ),
      'failedParses': _readList(
        raw,
        'failedParses',
        aliases: const ['failed_parses'],
      ),
      'receiverCategoryMappings': _readList(
        raw,
        'receiverCategoryMappings',
        aliases: const ['receiver_category_mappings'],
      ),
      'autoCategoryRules': _readList(
        raw,
        'autoCategoryRules',
        aliases: const ['auto_category_rules'],
      ),
      'autoCategoryPromptDismissals': _readList(
        raw,
        'autoCategoryPromptDismissals',
        aliases: const ['auto_category_prompt_dismissals'],
      ),
      'loanDebtEntries': _readList(
        raw,
        'loanDebtEntries',
        aliases: const ['loan_debt_entries'],
      ),
      'loanDebtRepayments': _readList(
        raw,
        'loanDebtRepayments',
        aliases: const ['loan_debt_repayments'],
      ),
      'reimbursementAllocations': _readList(
        raw,
        'reimbursementAllocations',
        aliases: const ['reimbursement_allocations'],
      ),
      'smsPatterns': _readList(
        raw,
        'smsPatterns',
        aliases: const ['sms_patterns'],
      ),
      'customBanks': _readList(
        raw,
        'customBanks',
        aliases: const ['custom_banks'],
      ),
      'customSmsPatterns': _readList(
        raw,
        'customSmsPatterns',
        aliases: const ['custom_sms_patterns'],
      ),
      'ignoredSmsKinds': _readList(
        raw,
        'ignoredSmsKinds',
        aliases: const ['ignored_sms_kinds'],
      ),
      'joinedSms': _readList(
        raw,
        'joinedSms',
        aliases: const ['joined_sms'],
      ),
      'leftOutSms': _readList(
        raw,
        'leftOutSms',
        aliases: const ['left_out_sms'],
      ),
    };
  }

  static BackupImportSummary inspectImportPayload(String jsonData) {
    final data = normalizeImportPayload(jsonData);
    // Banks the user added come after, and only name what the bank list
    // doesn't.
    final bankDefinitions = [
      ..._asMapList(data['banks']),
      ..._asMapList(data['customBanks']),
    ];
    final bankNames = <int, ({String name, String shortName})>{};
    for (final bank in bankDefinitions) {
      final id = _asInt(bank['id']);
      if (id == null || bankNames.containsKey(id)) continue;
      final name = bank['name']?.toString().trim();
      final shortName = bank['shortName']?.toString().trim();
      bankNames[id] = (
        name: _bankSummaryLabel(id, name, shortName),
        shortName: _bankSummaryLabel(id, shortName, name),
      );
    }

    final accountKeys = <String>{};
    final accountCounts = <int, int>{};
    for (final account in _asMapList(data['accounts'])) {
      final bankId = _asInt(account['bank']);
      if (bankId == null) continue;
      final accountNumber = account['accountNumber']?.toString().trim() ?? '';
      if (!accountKeys.add('$bankId::$accountNumber')) continue;
      accountCounts.update(bankId, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final account in _asMapList(data['userAccounts'])) {
      final bankId = _asInt(account['bankId']);
      if (bankId == null) continue;
      final accountNumber = account['accountNumber']?.toString().trim() ?? '';
      if (!accountKeys.add('$bankId::$accountNumber')) continue;
      accountCounts.update(bankId, (count) => count + 1, ifAbsent: () => 1);
    }

    final transactionCounts = <int, int>{};
    for (final transaction in _asMapList(data['transactions'])) {
      final bankId = _asInt(transaction['bankId']);
      if (bankId == null) continue;
      transactionCounts.update(bankId, (count) => count + 1, ifAbsent: () => 1);
    }

    final ids = <int>{
      ...accountCounts.keys,
      ...transactionCounts.keys,
    }.toList()
      ..sort((a, b) {
        final aName = _bankSummaryLabel(
          a,
          bankNames[a]?.name,
          bankNames[a]?.shortName,
        ).toLowerCase();
        final bName = _bankSummaryLabel(
          b,
          bankNames[b]?.name,
          bankNames[b]?.shortName,
        ).toLowerCase();
        final byName = aName.compareTo(bName);
        return byName != 0 ? byName : a.compareTo(b);
      });

    final exportOptions = data['exportOptions'];
    final scope = exportOptions is Map ? exportOptions['scope'] : null;
    return BackupImportSummary(
      schemaVersion: _asInt(data['schemaVersion']) ?? minimumSchemaVersion,
      exportDate: DateTime.tryParse(data['exportDate']?.toString() ?? ''),
      isFilteredExport: scope == 'custom',
      banks: ids
          .map(
            (id) => ExportBankSummary(
              id: id,
              name: _bankSummaryLabel(
                id,
                bankNames[id]?.name,
                bankNames[id]?.shortName,
              ),
              shortName: _bankSummaryLabel(
                id,
                bankNames[id]?.shortName,
                bankNames[id]?.name,
              ),
              accountCount: accountCounts[id] ?? 0,
              transactionCount: transactionCounts[id] ?? 0,
            ),
          )
          .toList(growable: false),
      budgetCount: _asMapList(data['budgets']).length,
      autoCategorizationRuleCount: _asMapList(data['autoCategoryRules']).length,
      failedParseCount: _asMapList(data['failedParses']).length,
      smsPatternCount: _asMapList(data['smsPatterns']).length +
          _asMapList(data['customSmsPatterns']).length,
      loanDebtEntryCount: _asMapList(data['loanDebtEntries']).length,
    );
  }

  static Map<String, dynamic> prepareImportPayload(
    String jsonData, {
    DataImportOptions options = const DataImportOptions(),
  }) {
    return _filterImportPayload(normalizeImportPayload(jsonData), options);
  }

  static Map<String, dynamic> _filterImportPayload(
    Map<String, dynamic> data,
    DataImportOptions options,
  ) {
    if (options.isFullImport) return data;

    final filtered = Map<String, dynamic>.from(data);
    final transactions = _asMapList(data['transactions'])
        .where((row) => options.includesBank(_asInt(row['bankId'])))
        .toList(growable: false);
    final transactionReferences = transactions
        .map((row) => row['reference']?.toString().trim())
        .whereType<String>()
        .where((reference) => reference.isNotEmpty)
        .toSet();

    filtered['accounts'] = _asMapList(data['accounts'])
        .where((row) => options.includesBank(_asInt(row['bank'])))
        .toList(growable: false);
    filtered['userAccounts'] = _asMapList(data['userAccounts'])
        .where((row) => options.includesBank(_asInt(row['bankId'])))
        .toList(growable: false);
    filtered['transactions'] = transactions;
    // What the user taught goes with the banks it's for. A bank they added
    // is kept even without its patterns: its accounts need the name.
    filtered['customBanks'] = _asMapList(data['customBanks'])
        .where((row) => options.includesBank(_asInt(row['id'])))
        .toList(growable: false);
    filtered['customSmsPatterns'] = !options.includeSmsPatterns
        ? const <dynamic>[]
        : _asMapList(data['customSmsPatterns'])
            .where((row) => options.includesBank(_asInt(row['bankId'])))
            .toList(growable: false);
    filtered['joinedSms'] = _asMapList(data['joinedSms'])
        .where((row) => options.includesBank(_asInt(row['bankId'])))
        .toList(growable: false);
    filtered['leftOutSms'] = _asMapList(data['leftOutSms'])
        .where((row) => options.includesBank(_asInt(row['bankId'])))
        .toList(growable: false);
    filtered['ignoredSmsKinds'] = !options.includeSmsPatterns
        ? const <dynamic>[]
        : _asMapList(data['ignoredSmsKinds'])
            .where(
              (row) =>
                  options.bankIds == null ||
                  options.includesBank(
                    _scopeBankId(row['scope']?.toString() ?? ''),
                  ),
            )
            .toList(growable: false);
    final transactionLocations = _asMapList(data['transactionLocations'])
        .where(
          (row) => transactionReferences.contains(
            row['transactionReference']?.toString().trim(),
          ),
        )
        .toList(growable: false);
    final savedLocationIds = transactionLocations
        .map((row) => row['savedLocationId']?.toString().trim())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
    filtered['savedLocations'] = _asMapList(data['savedLocations'])
        .where(
          (row) => savedLocationIds.contains(row['id']?.toString().trim()),
        )
        .toList(growable: false);
    filtered['transactionLocations'] = transactionLocations;
    filtered['transactionSourceSms'] = _asMapList(data['transactionSourceSms'])
        .where(
          (row) => transactionReferences.contains(
            row['transactionReference']?.toString().trim(),
          ),
        )
        .toList(growable: false);
    filtered['reimbursementAllocations'] =
        _asMapList(data['reimbursementAllocations'])
            .where(
              (row) =>
                  transactionReferences.contains(
                    row['reimbursementTransactionReference']?.toString().trim(),
                  ) &&
                  transactionReferences.contains(
                    row['expenseTransactionReference']?.toString().trim(),
                  ),
            )
            .toList(growable: false);
    if (!options.includeBudgets) {
      filtered['budgets'] = const <dynamic>[];
    }
    if (!options.includeAutoCategorization) {
      filtered['autoCategoryRules'] = const <dynamic>[];
      filtered['autoCategoryPromptDismissals'] = const <dynamic>[];
      filtered['receiverCategoryMappings'] = const <dynamic>[];
    }
    if (!options.includeFailedParses) {
      filtered['failedParses'] = const <dynamic>[];
    }
    if (!options.includeSmsPatterns) {
      filtered['smsPatterns'] = const <dynamic>[];
    }
    if (!options.includeLoansAndDebts) {
      filtered['loanDebtEntries'] = const <dynamic>[];
      filtered['loanDebtRepayments'] = const <dynamic>[];
    } else if (options.bankIds != null) {
      filtered['loanDebtEntries'] = _asMapList(data['loanDebtEntries'])
          .where(
            (row) => transactionReferences.contains(
              row['transactionReference']?.toString().trim(),
            ),
          )
          .toList(growable: false);
      filtered['loanDebtRepayments'] = _asMapList(data['loanDebtRepayments'])
          .where(
            (row) =>
                transactionReferences.contains(
                  row['repaymentTransactionReference']?.toString().trim(),
                ) &&
                transactionReferences.contains(
                  row['loanDebtTransactionReference']?.toString().trim(),
                ),
          )
          .toList(growable: false);
    }
    return filtered;
  }

  static int _resolveSchemaVersion(Map<String, dynamic> data) {
    final explicit =
        _asInt(data['schemaVersion']) ?? _asInt(data['schema_version']);
    if (explicit != null) return explicit;

    if (_hasAnySection(data, const [
      'customBanks',
      'custom_banks',
      'customSmsPatterns',
      'custom_sms_patterns',
      'ignoredSmsKinds',
      'ignored_sms_kinds',
      'joinedSms',
      'joined_sms',
      'leftOutSms',
      'left_out_sms',
    ])) {
      return 15;
    }

    if (_hasAnySection(data, const [
      'savedLocations',
      'saved_locations',
    ])) {
      return 14;
    }

    if (_hasAnySection(data, const [
      'transactionLocations',
      'transaction_locations',
    ])) {
      return 13;
    }

    if (_containsTransactionCategorySplits(data)) {
      return 12;
    }

    if (_hasAnySection(data, const [
      'transactionSourceSms',
      'transaction_source_sms',
      'sourceSms',
      'source_sms',
    ])) {
      return 11;
    }

    if (_containsTransactionOwnership(data)) {
      return currentSchemaVersion;
    }

    if (_hasAnySection(data, const [
      'reimbursementAllocations',
      'reimbursement_allocations',
    ])) {
      return 10;
    }

    if (_hasAnySection(data, const [
      'loanDebtRepayments',
      'loan_debt_repayments',
    ])) {
      return 8;
    }
    if (_hasAnySection(data, const [
      'autoCategoryRules',
      'auto_category_rules',
      'autoCategoryPromptDismissals',
      'auto_category_prompt_dismissals',
    ])) {
      return 4;
    }
    if (_hasAnySection(
        data, const ['banks', 'budgets', 'userAccounts', 'user_accounts'])) {
      return 3;
    }
    if (_hasAnySection(data, const ['categories'])) {
      return 2;
    }
    if (_hasAnySection(data, const [
      'accounts',
      'transactions',
      'failedParses',
      'failed_parses',
      'smsPatterns',
      'sms_patterns',
    ])) {
      return 1;
    }
    throw const FormatException(
      'Backup data does not contain any supported sections.',
    );
  }

  static bool _hasAnySection(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      if (!data.containsKey(key)) continue;
      final value = data[key];
      if (value is List || value is Map) return true;
      if (value != null) return true;
    }
    return false;
  }

  static bool _containsTransactionCategorySplits(Map<String, dynamic> data) {
    final transactions = _readList(data, 'transactions');
    for (final transaction in transactions) {
      if (transaction is! Map) continue;
      if (transaction.containsKey('categorySplits') ||
          transaction.containsKey('category_splits')) {
        return true;
      }
    }
    return false;
  }

  static bool _containsTransactionOwnership(Map<String, dynamic> data) {
    final transactions = _readList(data, 'transactions');
    for (final transaction in transactions) {
      if (transaction is Map && transaction.containsKey('ownerAccountNumber')) {
        return true;
      }
    }
    return false;
  }

  static dynamic _portableAccountEntry(dynamic value) {
    if (value is! Map) return value;
    return _portableAccountData(
      Map<String, dynamic>.from(value.cast<String, dynamic>()),
    );
  }

  static Map<String, dynamic> _portableAccountData(
    Map<String, dynamic> value,
  ) {
    return Map<String, dynamic>.from(value)..remove('smsSubscriptionId');
  }

  static dynamic _portableTransactionEntry(dynamic value) {
    if (value is! Map) return value;
    return _portableTransactionData(
      Map<String, dynamic>.from(value.cast<String, dynamic>()),
    );
  }

  static Map<String, dynamic> _portableTransactionData(
    Map<String, dynamic> value,
  ) {
    return Map<String, dynamic>.from(value)..remove('sourceSubscriptionId');
  }

  static List<dynamic> _readList(
    Map<String, dynamic> data,
    String key, {
    List<String> aliases = const [],
  }) {
    for (final candidate in [key, ...aliases]) {
      if (!data.containsKey(candidate)) continue;
      final value = data[candidate];
      if (value is List) return value;
      if (value is Map) return [value];
    }
    return const [];
  }

  static List<Map<String, dynamic>> _asMapList(dynamic value) {
    if (value is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final entry in value) {
      if (entry is Map) {
        out.add(Map<String, dynamic>.from(entry.cast<String, dynamic>()));
      }
    }
    return out;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  String _accountKey(String accountNumber, int bank) {
    return '${bank.toString()}::${accountNumber.trim()}';
  }

  Future<Set<String>> _getExistingAccountKeys(Database db) async {
    final rows = await db.query(
      'accounts',
      columns: ['accountNumber', 'bank'],
    );
    final keys = <String>{};
    for (final row in rows) {
      final accountNumber = row['accountNumber']?.toString().trim();
      final bank = _asInt(row['bank']);
      if (accountNumber == null || accountNumber.isEmpty || bank == null) {
        continue;
      }
      keys.add(_accountKey(accountNumber, bank));
    }
    return keys;
  }

  Future<Set<String>> _getExistingTransactionReferences(Database db) async {
    final rows = await db.query(
      'transactions',
      columns: ['reference'],
    );
    final references = <String>{};
    for (final row in rows) {
      final reference = row['reference']?.toString().trim();
      if (reference == null || reference.isEmpty) {
        continue;
      }
      references.add(reference);
    }
    return references;
  }

  Future<Set<String>> _getExistingTransactionSourceValues(
    Database db,
    String column,
  ) async {
    final rows = await db.query(
      'transactions',
      columns: [column],
    );
    final values = <String>{};
    for (final row in rows) {
      final value = row[column]?.toString().trim();
      if (value == null || value.isEmpty) continue;
      values.add(value);
    }
    return values;
  }

  /// The SMS that the payments on this phone came from, the second ones about
  /// a payment too: when each of them came in, by its fingerprint.
  Future<Map<String, List<DateTime?>>> _getKnownSms(
    Database db,
    Set<String> existingReferences,
  ) async {
    final known = <String, List<DateTime?>>{};
    void add(String? fingerprint, DateTime? time) {
      final key = fingerprint?.trim() ?? '';
      if (key.isNotEmpty) known.putIfAbsent(key, () => []).add(time);
    }

    for (final row in await db.query(
      'transactions',
      columns: ['sourceFingerprint', 'time'],
    )) {
      add(
        row['sourceFingerprint'] as String?,
        DateTime.tryParse(row['time'] as String? ?? ''),
      );
    }
    for (final joined in await JoinedSmsRepository().getAll()) {
      if (!existingReferences.contains(joined.transactionReference)) continue;
      add(joined.fingerprint, joined.receivedAt);
    }
    return known;
  }

  /// Whether a payment on this phone came from the SMS with this fingerprint.
  /// When the bank can send the same words again, the time has to fit too.
  bool _isKnownSms(
    String fingerprint,
    DateTime? time, {
    required bool canRepeat,
    required Map<String, List<DateTime?>> knownSms,
  }) {
    final times = knownSms[fingerprint];
    return times != null &&
        (!canRepeat || times.any((known) => isSameSmsTime(known, time)));
  }

  bool _transactionSourceExists(
    Transaction transaction, {
    required Set<String> sourceMessageIds,
    required Map<String, List<DateTime?>> knownSms,
    required bool isTaught,
  }) {
    final sourceFingerprint = transaction.sourceFingerprint?.trim();
    if (sourceFingerprint != null &&
        sourceFingerprint.isNotEmpty &&
        _isKnownSms(
          sourceFingerprint,
          DateTime.tryParse(transaction.time ?? ''),
          // As in [canSmsRepeat], by what the payment still shows.
          canRepeat:
              SmsTransactionSource.isMadeFromDate(transaction.reference) &&
                  (isTaught ||
                      transaction.creditor != null ||
                      transaction.receiver != null),
          knownSms: knownSms,
        )) {
      return true;
    }

    final sourceMessageId = transaction.sourceMessageId?.trim();
    if (sourceMessageId == null ||
        sourceMessageId.isEmpty ||
        !sourceMessageIds.contains(sourceMessageId)) {
      return false;
    }

    return sourceFingerprint == null || sourceFingerprint.isEmpty;
  }

  void _trackTransactionSource(
    Transaction transaction, {
    required Set<String> sourceMessageIds,
    required Map<String, List<DateTime?>> knownSms,
  }) {
    final sourceMessageId = transaction.sourceMessageId?.trim();
    if (sourceMessageId != null && sourceMessageId.isNotEmpty) {
      sourceMessageIds.add(sourceMessageId);
    }

    final sourceFingerprint = transaction.sourceFingerprint?.trim();
    if (sourceFingerprint != null && sourceFingerprint.isNotEmpty) {
      knownSms
          .putIfAbsent(sourceFingerprint, () => <DateTime?>[])
          .add(DateTime.tryParse(transaction.time ?? ''));
    }
  }

  Future<List<Bank>> _getBanksFromDb() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('banks');

    return rows.map((row) {
      final codesRaw = row['codes'];
      final colorsRaw = row['colors'];
      final codes = codesRaw is String && codesRaw.isNotEmpty
          ? List<String>.from(jsonDecode(codesRaw) as List)
          : <String>[];
      final colors = colorsRaw is String && colorsRaw.isNotEmpty
          ? List<String>.from(jsonDecode(colorsRaw) as List)
          : null;

      return Bank.fromJson({
        'id': row['id'],
        'name': row['name'],
        'shortName': row['shortName'],
        'codes': codes,
        'image': row['image'],
        'maskPattern': row['maskPattern'],
        'uniformMasking':
            row['uniformMasking'] == null ? null : (row['uniformMasking'] == 1),
        'simBased': row['simBased'] == null ? null : (row['simBased'] == 1),
        'colors': colors,
      });
    }).toList();
  }

  Future<List<LoanDebtEntry>> _getLoanDebtEntriesFromDb() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'loan_debt_entries',
      orderBy: 'updatedAt DESC, id DESC',
    );
    return rows.map(LoanDebtEntry.fromDb).toList(growable: false);
  }

  Future<List<LoanDebtRepayment>> _getLoanDebtRepaymentsFromDb() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'loan_debt_repayments',
      orderBy: 'updatedAt DESC, id DESC',
    );
    return rows.map(LoanDebtRepayment.fromDb).toList(growable: false);
  }

  Future<void> _removeImportedDashenDuplicates() async {
    final transactions = await _transactionRepo.getTransactions();
    if (transactions.isEmpty) return;

    final dashenDebitTransactions = transactions
        .where((transaction) =>
            transaction.bankId == _dashenBankId &&
            (transaction.type ?? '').trim().toUpperCase() == 'DEBIT')
        .toList(growable: false);
    if (dashenDebitTransactions.isEmpty) return;

    final dashenAccounts = (await _accountRepo.getAccounts())
        .where((account) => account.bank == _dashenBankId)
        .toList(growable: false);
    final suffixes = buildDashenDeduplicationSuffixes(
      accountNumbers: dashenAccounts.map((account) => account.accountNumber),
      transactionAccountNumbers: dashenDebitTransactions
          .map((transaction) => transaction.accountNumber),
    );
    if (suffixes.isEmpty) return;

    final plans = <TransactionDeduplicationPlan>[];
    final matchMissingAccountNumbers = dashenAccounts.length == 1;
    for (final suffix in suffixes) {
      plans.addAll(
        buildExactAmountAndBalanceDeduplicationPlans(
          bankId: _dashenBankId,
          type: 'DEBIT',
          transactions: transactions,
          accountSuffix: suffix,
          matchTransactionsWithoutAccountNumber: matchMissingAccountNumbers,
        ),
      );
    }
    if (plans.isEmpty) return;

    final dedupedPlans = <String, TransactionDeduplicationPlan>{};
    for (final plan in plans) {
      final duplicateRefs = [...plan.duplicateReferences]..sort();
      final key = '${plan.keeper.reference}|${duplicateRefs.join(",")}';
      dedupedPlans[key] = plan;
    }

    for (final plan in dedupedPlans.values) {
      await _transactionRepo.saveTransaction(
        plan.mergedKeeper,
        skipAutoCategorization: true,
      );
    }
    await _transactionRepo.deleteTransactionsByReferences(
      dedupedPlans.values.expand((plan) => plan.duplicateReferences),
    );
  }

  Future<void> _removeImportedLegacySmsDuplicates() async {
    final plans = buildLegacySmsReferenceDeduplicationPlans(
      transactions: await _transactionRepo.getTransactions(),
    );
    if (plans.isEmpty) return;

    for (final plan in plans) {
      await _transactionRepo.saveTransaction(
        plan.mergedKeeper,
        skipAutoCategorization: true,
      );
    }
    await _transactionRepo.deleteTransactionsByReferences(
      plans.expand((plan) => plan.duplicateReferences),
    );
  }

  /// The bank id in a scope like `bank:14`, or null for `sender:...`.
  static int? _scopeBankId(String scope) =>
      scope.startsWith('bank:') ? int.tryParse(scope.substring(5)) : null;

  /// A bank the user added gets the first free id from 10000 up on each
  /// phone, so a backup's bank 10000 can be a different bank from this
  /// phone's, and the same bank can have another id here. The backup's bank
  /// moves to the id of the same bank on this phone, or to a free one when
  /// its own is taken by another bank, along with its accounts,
  /// transactions and patterns.
  Future<void> _moveClashingCustomBanks(Map<String, dynamic> data) async {
    final incoming = _asMapList(data['customBanks']);
    if (incoming.isEmpty) return;
    final mine = {
      for (final bank in await CustomSmsPatternRepository().getBanks())
        bank.id: bank,
    };
    if (mine.isEmpty) return;

    final taken = <int>{
      ...mine.keys,
      for (final row in incoming)
        if (_asInt(row['id']) case final id?) id,
    };
    var nextId = CustomPatternConstants.firstCustomBankId;
    final moved = <int, int>{};
    for (final row in incoming) {
      final id = _asInt(row['id']);
      if (id == null || !CustomPatternConstants.isCustomBankId(id)) continue;
      Bank? same;
      for (final bank in mine.values) {
        if (CustomPatternConstants.isCustomBankId(bank.id) &&
            _isSameBank(bank, row)) {
          same = bank;
          break;
        }
      }
      if (same != null) {
        // Restoring the same backup twice lands here, not on a new copy.
        if (same.id != id) moved[id] = same.id;
        continue;
      }
      if (!mine.containsKey(id)) continue;
      while (taken.contains(nextId)) {
        nextId++;
      }
      taken.add(nextId);
      moved[id] = nextId;
    }
    if (moved.isEmpty) return;

    List<Map<String, dynamic>> move(String section, String key) => [
          for (final row in _asMapList(data[section]))
            {
              ...row,
              if (moved[_asInt(row[key])] case final to?) key: to,
            },
        ];
    data['customBanks'] = move('customBanks', 'id');
    data['customSmsPatterns'] = move('customSmsPatterns', 'bankId');
    data['accounts'] = move('accounts', 'bank');
    data['userAccounts'] = move('userAccounts', 'bankId');
    data['transactions'] = move('transactions', 'bankId');
    data['joinedSms'] = move('joinedSms', 'bankId');
    data['leftOutSms'] = move('leftOutSms', 'bankId');
    data['ignoredSmsKinds'] = [
      for (final row in _asMapList(data['ignoredSmsKinds']))
        {
          ...row,
          if (moved[_scopeBankId(row['scope']?.toString() ?? '')]
              case final to?)
            'scope': 'bank:$to',
        },
    ];
  }

  /// Whether a backup's bank is the one already saved under its id: the
  /// same name, or a sender in common.
  static bool _isSameBank(Bank existing, Map<String, dynamic> row) {
    final name = row['name']?.toString().trim().toLowerCase() ?? '';
    if (name.isNotEmpty && name == existing.name.trim().toLowerCase()) {
      return true;
    }
    final senders = {
      for (final code in existing.codes) normalizeBankSenderToken(code),
    };
    final codes = row['codes'];
    if (codes is! List) return false;
    return codes.any(
      (code) => senders.contains(normalizeBankSenderToken(code.toString())),
    );
  }

  /// Adds what the backup's user taught to what's on this phone: banks they
  /// added (or new senders for banks Totals knows), the patterns, and the
  /// kinds of messages they said aren't payments. Returns whether the
  /// backup had any.
  Future<bool> _importTaughtData(Map<String, dynamic> data) async {
    final banks = _asMapList(data['customBanks']);
    final patterns = _asMapList(data['customSmsPatterns']);
    final ignored = _asMapList(data['ignoredSmsKinds']);
    if (banks.isEmpty && patterns.isEmpty && ignored.isEmpty) return false;

    final repository = CustomSmsPatternRepository();
    for (final row in banks) {
      final Bank bank;
      try {
        bank = Bank.fromJson(row);
      } catch (_) {
        continue;
      }
      if (bank.name.trim().isEmpty) continue;
      // Adds the senders to a bank that's already here.
      await repository.upsertBank(bank);
    }

    final knownPatterns = {
      for (final pattern in await repository.getPatterns())
        '${pattern.bankId}|${pattern.regex}',
    };
    for (final row in patterns) {
      final pattern = CustomSmsPattern.tryFromJson(row);
      if (pattern == null) continue;
      if (!knownPatterns.add('${pattern.bankId}|${pattern.regex}')) continue;
      await repository.insertPattern(pattern);
    }

    final ignoredRepository = IgnoredSmsKindRepository();
    final knownIgnored = {
      for (final kind in await ignoredRepository.getAll())
        '${kind.scope}|${kind.exampleBody}',
    };
    for (final row in ignored) {
      final kind = IgnoredSmsKind.tryFromJson(row);
      if (kind == null) continue;
      if (!knownIgnored.add('${kind.scope}|${kind.exampleBody}')) continue;
      await ignoredRepository.insert(kind);
    }
    return true;
  }

  Bank _normalizeImportedBank(Bank bank) {
    if (bank.id != _dashenBankId ||
        bank.maskPattern == dashenCanonicalMaskPattern) {
      return bank;
    }

    return Bank(
      id: bank.id,
      name: bank.name,
      shortName: bank.shortName,
      codes: bank.codes,
      image: bank.image,
      maskPattern: dashenCanonicalMaskPattern,
      uniformMasking: bank.uniformMasking,
      simBased: bank.simBased,
      colors: bank.colors,
    );
  }
}
