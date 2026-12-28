import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/budget_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/user_account_repository.dart';
import 'package:totals/services/auto_categorization_service.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_covers.dart';

class ClearDataSelection {
  final bool financialData;
  final Set<int>? bankIds;
  final bool budgets;
  final bool quickAccessAccounts;
  final bool autoCategorization;
  final bool loansAndDebts;
  final bool failedParses;

  /// Banks the user taught Totals to read, and the messages they said aren't
  /// payments. Both keep whole messages as examples.
  final bool taughtBanks;

  const ClearDataSelection({
    this.financialData = false,
    this.bankIds,
    this.budgets = false,
    this.quickAccessAccounts = false,
    this.autoCategorization = false,
    this.loansAndDebts = false,
    this.failedParses = false,
    this.taughtBanks = false,
  });

  bool get hasSelection =>
      financialData ||
      budgets ||
      quickAccessAccounts ||
      autoCategorization ||
      loansAndDebts ||
      failedParses ||
      taughtBanks;
}

class DataClearService {
  Future<void> clear(ClearDataSelection selection) async {
    if (!selection.hasSelection) return;

    if (selection.financialData) {
      final bankIds = selection.bankIds;
      if (bankIds == null) {
        await TransactionRepository().clearAll();
        await WrappedCovers.shared.clear();
        await AccountRepository().clearAll();
      } else if (bankIds.isNotEmpty) {
        await TransactionRepository().clearBanks(bankIds);
        await AccountRepository().clearBanks(bankIds);
      }
    }
    if (selection.budgets) {
      await BudgetRepository().clearAll();
    }
    if (selection.quickAccessAccounts) {
      await UserAccountRepository().clearAll();
    }
    if (selection.autoCategorization) {
      await AutoCategorizationService.instance.clearAll();
    }
    if (selection.loansAndDebts) {
      await LoanDebtRepository().clearAll();
    }
    if (selection.failedParses) {
      await FailedParseRepository().clear();
    }
    if (selection.taughtBanks) {
      // After the accounts, so a bank whose account just went goes too.
      await CustomSmsPatternRepository().clearAll(
        keepBankIds: await AccountRepository().bankIdsOfAllProfiles(),
      );
      await IgnoredSmsKindRepository().clearAll();
      await CustomPatternService.instance.refreshAfterRestore();
    }
  }
}
