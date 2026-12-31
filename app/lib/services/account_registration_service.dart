import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/services/account_history_choice.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_import_queue.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/payments_import_tracker.dart';
import 'package:totals/services/sms_payment_importer.dart';
import 'package:totals/services/taught_history_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/transaction_duplicate_detector.dart';

const int _dashenBankId = 4;

/// What adding an account number comes down to.
enum AccountNumberUse {
  /// A new account.
  isNew,

  /// The whole number of an account that is there the way an SMS shows it.
  completes,

  /// An account that is there already, with nothing to add to it.
  isThere,

  /// An account of another profile on this phone.
  isInAnotherProfile,
}

class AccountRegistrationService {
  final AccountRepository _accountRepo = AccountRepository();
  final TransactionRepository _transactionRepo = TransactionRepository();
  final AccountSyncStatusService _syncStatusService =
      AccountSyncStatusService.instance;
  final NotificationService _notificationService = NotificationService.instance;

  /// How the first import ends, in the notification.
  static String paymentsAdded(int count) => switch (count) {
        0 => 'No payments found.',
        1 => '1 payment added.',
        _ => '$count payments added.',
      };

  /// What it says when the phone didn't give the messages, for one.
  static const String paymentsNotAdded =
      "Totals couldn't add your old payments yet, but will try again.";

  /// Asked before the form closes, so what was typed isn't lost when there is
  /// nothing to add.
  Future<AccountNumberUse> useOf(String accountNumber, int bankId) async {
    final existing = await _accountRepo.accountWithNumber(
      accountNumber,
      bankId,
    );
    if (existing == null) {
      return await _accountRepo.isInAnotherProfile(accountNumber, bankId)
          ? AccountNumberUse.isInAnotherProfile
          : AccountNumberUse.isNew;
    }
    return await _completes(existing, accountNumber)
        ? AccountNumberUse.completes
        : AccountNumberUse.isThere;
  }

  Future<bool> _completes(Account account, String typed) async =>
      completesAccountNumber(number: account.accountNumber, typed: typed) &&
      !await _accountRepo.isNumberTaken(typed, account.bank);

  /// Gives [account], which Totals only has the way an SMS shows it, its
  /// whole number. Everything it has stays: payments, balance, preferences.
  /// Returns the account as it is then, or null when [wholeNumber] isn't the
  /// number of this account, or another one has it, say in another profile.
  Future<Account?> completeAccount(
    Account account, {
    required String wholeNumber,
    String? accountHolderName,
  }) async {
    if (!await _completes(account, wholeNumber)) return null;
    final bankId = account.bank;
    final from = account.accountNumber;
    final to = wholeNumber.trim();
    final name = _betterName(account.accountHolderName, accountHolderName);
    await AccountHistoryChoice.copy(bankId: bankId, from: from, to: to);
    final isDone = await _accountRepo.completeAccountNumber(
      bank: bankId,
      number: from,
      wholeNumber: to,
      accountHolderName: name,
    );
    if (!isDone) return null;
    await AccountHistoryChoice.move(bankId: bankId, from: from, to: to);
    await UnfinishedImports.moveAccount(bankId: bankId, from: from, to: to);
    // An import at work took down the old number before this.
    unawaited(
      BankImportQueue.run(
        bankId,
        () => _accountRepo.movePaymentsToWholeNumber(
          bank: bankId,
          number: from,
          wholeNumber: to,
        ),
      ).catchError((Object error) {
        debugPrint('debug: Payments not moved: ${error.runtimeType}');
      }),
    );
    return (await _accountRepo.getAccounts())
        .where(
            (account) => account.bank == bankId && account.accountNumber == to)
        .firstOrNull;
  }

  /// The name [typed] with the whole number, or null to keep [current]:
  /// "Abebe" says less than "Abebe Kebede" does.
  static String? _betterName(String current, String? typed) {
    final name = canonicalAccountHolderName(typed);
    if (name == null) return null;
    final words = {...?canonicalAccountHolderName(current)?.split(' ')};
    return words.containsAll(name.split(' ')) ? null : typed!.trim();
  }

  /// Registers a new account and, unless [syncPreviousSms] is off, brings in
  /// the payments from the bank's old SMS after that. The whole number of an
  /// account that is there with hidden digits completes that one instead.
  /// Returns the account, or null when it was there already, here or in
  /// another profile.
  Future<Account?> registerAccount({
    required String accountNumber,
    required String accountHolderName,
    required int bankId,
    bool syncPreviousSms = true,
    Function(String stage, double progress)? onProgress,
    Function()? onSyncComplete,
  }) async {
    // Check if account already exists
    final existing = await _accountRepo.accountWithNumber(
      accountNumber,
      bankId,
    );
    final Account account;
    var wantsOldPayments = syncPreviousSms;
    if (existing != null) {
      final completed = await completeAccount(
        existing,
        wholeNumber: accountNumber,
        accountHolderName: accountHolderName,
      );
      if (completed == null) return null;
      account = completed;
      // It has its old payments, unless they weren't wanted at first.
      wantsOldPayments = syncPreviousSms &&
          await AccountHistoryChoice.startOf(
                bankId: bankId,
                accountNumber: account.accountNumber,
              ) !=
              null;
    } else {
      if (await _accountRepo.isInAnotherProfile(accountNumber, bankId)) {
        return null;
      }
      await _accountRepo.takeOverFromDeletedProfile(
        accountNumber,
        bankId,
        withPayments: syncPreviousSms,
      );
      // Create and save the account immediately
      account = Account(
        accountNumber: accountNumber,
        bank: bankId,
        balance: 0.0,
        accountHolderName: accountHolderName,
      );
      await _accountRepo.saveAccount(account);
    }
    try {
      await AccountOwnershipService.instance.movePaymentsToTheirAccount(bankId);
    } catch (error) {
      debugPrint('debug: Payments not sorted by account: '
          '${error.runtimeType}');
    }
    // What is taught later keeps to this answer too.
    if (existing == null || wantsOldPayments) {
      await AccountHistoryChoice.remember(
        bankId: bankId,
        accountNumber: account.accountNumber,
        wantsOldPayments: wantsOldPayments,
      );
    }

    if (wantsOldPayments) {
      // Start in the background (don't await)
      unawaited(
        _addOldPayments(bankId, account.accountNumber, onProgress)
            .whenComplete(() => onSyncComplete?.call()),
      );
    }

    return account;
  }

  /// The first import: every payment in the bank's old SMS that isn't in
  /// Totals yet.
  Future<void> _addOldPayments(
    int bankId,
    String accountNumber,
    Function(String stage, double progress)? onProgress,
  ) async {
    final tracker = PaymentsImportTracker.instance..started(bankId);
    UnfinishedImport? entry;
    var added = 0;
    try {
      // On the list until it's done, in case the app is closed meanwhile.
      final first = await UnfinishedImports.addFirstImport(
        bankId,
        accountNumber: accountNumber,
      );
      entry = first;
      added = await BankImportQueue.run(
        bankId,
        () => _import(first, accountNumber, onProgress),
      );
      // A save that was cut short may have left payments to put right.
      unawaited(
        TaughtHistoryService.instance.finishUnfinished(bankId: bankId),
      );
    } catch (error) {
      // Only what kind of error: its text can hold a payment.
      debugPrint('debug: First import failed: ${error.runtimeType}');
      onProgress?.call(paymentsNotAdded, 1.0);
      await _notificationService.showAccountSyncComplete(
        accountNumber: accountNumber,
        bankId: bankId,
        title: BankConfigService.bankOrPlaceholder(bankId).shortName,
        message: paymentsNotAdded,
      );
    } finally {
      if (entry != null) UnfinishedImports.firstImportOver(entry);
      tracker.finished(bankId, PaymentsImportResult(added: added));
    }
  }

  Future<int> _import(
    UnfinishedImport entry,
    String accountNumber,
    Function(String stage, double progress)? onProgress,
  ) async {
    final bankId = entry.bankId;
    void show(double progress) {
      _syncStatusService.setSyncStatus(
        accountNumber,
        bankId,
        BankImportQueue.addingPayments,
        progress: progress,
      );
      onProgress?.call(BankImportQueue.addingPayments, progress);
    }

    Future<SmsPaymentImporter> asItIsNow() async {
      final importer = await SmsPaymentImporter.forBank(
        bankId,
        profileId: entry.profileId,
      );
      return importer ?? (throw StateError('Bank not found'));
    }

    show(0);
    try {
      var importer = await asItIsNow();
      final bank = importer.bank;

      Future<void> report(double progress) async {
        show(progress);
        await _notificationService.showAccountSyncProgress(
          accountNumber: accountNumber,
          bankId: bankId,
          title: bank.shortName,
          stage: BankImportQueue.addingPayments,
          progress: progress,
        );
      }

      await report(0);
      final messages = await importer.messages();
      final payments = <SmsPayment>[];
      Future<void> readAll() async {
        for (var triesLeft = 5; triesLeft > 0; triesLeft--) {
          payments.clear();
          // In about twenty steps, so the progress moves.
          final step = (messages.length / 20).ceil().clamp(10, 500).toInt();
          for (var start = 0; start < messages.length; start += step) {
            final end =
                start + step < messages.length ? start + step : messages.length;
            payments.addAll(await importer.read(messages.sublist(start, end)));
            await report(end / messages.length);
          }
          // "Stop" can have come meanwhile. Then once more, with what is taught
          // now.
          if (!await importer.isOutdated()) break;
          importer = await asItIsNow();
        }
      }

      await readAll();
      var added = const <SmsPayment>[];
      // The payments that are the bank's since the first look.
      var cameOver = const <String>{};
      if (payments.isNotEmpty) {
        Future<SavedSmsPayments> look() => SavedSmsPayments.load(
              bank,
              payments,
              profileId: importer.profileId,
            );
        var known = await look();
        // Some are at another bank, where their sender was taught first. They
        // come over before anything is added, so that what hangs on them stays:
        // a second SMS about one is joined to it then. On the list first, in
        // case the app is closed meanwhile.
        if (importer.hasOnesElsewhere(payments, known)) {
          Set<String> here() => {
                for (final payment in known.all)
                  if (payment.bankId == bankId) payment.reference,
              };
          final before = here();
          await UnfinishedImports.addTaught(
            bankId,
            saved:
                await CustomSmsPatternRepository().getPatterns(bankId: bankId),
            profileId: entry.profileId,
          );
          await TaughtHistoryService.instance
              .finishInTurn(bankId, entry.profileId);
          // That goes over all messages too, so there was time for a "Stop".
          if (await importer.isOutdated()) {
            importer = await asItIsNow();
            await readAll();
          }
          known = await look();
          cameOver = here().difference(before);
        }
        final result = await importer.addMissing(
          payments,
          known: known,
          newAccounts: {accountNumber},
        );
        added = result.added;
      }
      await UnfinishedImports.done([
        entry,
        for (final left in await UnfinishedImports.left(
          bankId: bankId,
          profileId: entry.profileId,
        ))
          if (left.isFirstImport) left,
      ]);
      await importer.takeOffUnread(payments);

      var doubles = 0;
      if (messages.isNotEmpty) {
        await _assignToAccounts(bankId);
        doubles = await _removeImportedDuplicates(
          importer: importer,
          accountNumber: accountNumber,
        );
      }
      doubles += await importer.takeBackDoubles(added);

      final said = paymentsAdded(
        await _paymentsNow(importer, accountNumber, {
          ...cameOver,
          for (final payment in added) payment.transaction.reference,
        }),
      );
      onProgress?.call(said, 1.0);
      await _notificationService.showAccountSyncComplete(
        accountNumber: accountNumber,
        bankId: bankId,
        title: bank.shortName,
        message: said,
      );
      return cameOver.length +
          (added.length > doubles ? added.length - doubles : 0);
    } finally {
      _syncStatusService.clearSyncStatus(accountNumber, bankId);
    }
  }

  /// How many payments came with the account: the ones that just [came], and its
  /// own that were in Totals already, from when the bank had only the other
  /// account, or because a save on Teach a bank was quicker.
  Future<int> _paymentsNow(
    SmsPaymentImporter importer,
    String accountNumber,
    Set<String> came,
  ) async {
    final account = importer.accounts
        .where((account) => account.accountNumber == accountNumber)
        .firstOrNull;
    final payments = await _transactionRepo.getTransactions(
      profileId: importer.profileId,
    );
    return payments
        .where(
          (payment) =>
              came.contains(payment.reference) ||
              (account != null &&
                  transactionBelongsToAccount(
                    transaction: payment,
                    account: account,
                    bank: importer.bank,
                    accounts: importer.accounts,
                  )),
        )
        .length;
  }

  AccountSyncStatusService get syncStatusService => _syncStatusService;

  /// Looks at whose payment each one is, now that there's another account.
  /// The payments are in either way.
  Future<void> _assignToAccounts(int bankId) async {
    try {
      await AccountOwnershipService.instance.reconcile(bankId: bankId);
    } catch (error) {
      debugPrint('debug: Accounts not looked at: ${error.runtimeType}');
    }
  }

  Future<int> _removeImportedDuplicates({
    required SmsPaymentImporter importer,
    required String accountNumber,
  }) async {
    final bank = importer.bank;
    if (bank.id != _dashenBankId) return 0;

    final accountSuffix = _accountSuffixForBank(
      bank: bank,
      accountNumber: accountNumber,
    );
    if (accountSuffix == null) return 0;

    final plans = buildExactAmountAndBalanceDeduplicationPlans(
      bankId: bank.id,
      type: 'DEBIT',
      transactions: await _transactionRepo.getTransactions(
        profileId: importer.profileId,
      ),
      accountSuffix: accountSuffix,
    );
    if (plans.isEmpty) return 0;

    for (final plan in plans) {
      await _transactionRepo.saveTransaction(
        plan.mergedKeeper,
        skipAutoCategorization: true,
      );
    }
    // Their SMS are about payments that are in already, for good.
    await _transactionRepo.deleteTransactionsByReferences(
      plans.expand((plan) => plan.duplicateReferences),
      remember: true,
    );

    final removedCount = plans.fold<int>(
      0,
      (sum, plan) => sum + plan.duplicates.length,
    );
    return removedCount;
  }

  String? _accountSuffixForBank({
    required Bank bank,
    required String accountNumber,
  }) {
    final trimmedAccount = accountNumber.trim();
    if (trimmedAccount.isEmpty) return null;
    final maskPattern = bank.maskPattern;
    if (bank.uniformMasking == true &&
        maskPattern != null &&
        maskPattern > 0 &&
        trimmedAccount.length > maskPattern) {
      return trimmedAccount.substring(trimmedAccount.length - maskPattern);
    }
    return trimmedAccount;
  }
}
