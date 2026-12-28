import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show AssetBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_bills.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_merchant.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_places.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_story_source.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_switch.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year_builder.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';
import 'package:totals/repositories/loan_debt_repository.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/utils/category_filter_utils.dart';
import 'package:totals/utils/loan_debt_utils.dart';

/// Reads the active profile again on each open, including after a correction.
class WrappedYearSource implements WrappedStorySource {
  WrappedYearSource(
    this.provider, {
    this.preview = false,
    this.now = DateTime.now,
    this.config,
    this.mapBundle,
    this.storage = const FlutterSecureStorage(),
    this.optionalReadLimit = const Duration(seconds: 3),
    LoanDebtRepository? loans,
    TransactionSourceSmsRepository? messages,
  })  : _loans = loans ?? LoanDebtRepository(),
        _messages = messages ?? TransactionSourceSmsRepository();

  final TransactionProvider provider;
  final bool preview;
  final DateTime Function() now;
  final WrappedSwitch? config;
  final AssetBundle? mapBundle;
  final FlutterSecureStorage storage;
  final Duration optionalReadLimit;
  final LoanDebtRepository _loans;
  final TransactionSourceSmsRepository _messages;
  final _profiles = ProfileRepository();
  static final _questions = Expando<({int profile, _PaymentQuestion? ask})>();

  // Home owns the initial load. Starting one here could repair stored groups.
  Future<void> _ready() async {
    if (!provider.isLoading) return;
    final loaded = Completer<void>();
    void check() {
      if (!provider.isLoading && !loaded.isCompleted) loaded.complete();
    }

    provider.addListener(check);
    try {
      await loaded.future.timeout(const Duration(seconds: 15));
    } finally {
      provider.removeListener(check);
    }
  }

  @override
  Future<WrappedYear?> load(int year) async {
    final season = WrappedSeason(today: now(), preview: preview);
    if (!season.canOpen(year)) return null;
    if (provider.dataVersion == 0 && !provider.isLoading) return null;
    final profile = await _profiles.getActiveProfileId();
    if (profile == null) return null;
    final settings = config ?? await WrappedSwitch.load(season);
    if (!settings.on) return null;
    // A saved correction may still be refreshing Money when we start reading.
    for (var attempt = 0; attempt < 3; attempt++) {
      await _ready();
      if (provider.isLoading) continue;
      if (provider.dataVersion == 0) return null;
      if (!provider.hasCompleteTotals) {
        throw StateError('Could not refresh the payment totals.');
      }
      final version = provider.dataVersion;
      bool changed() =>
          !provider.hasCompleteTotals || version != provider.dataVersion;
      final loans = await _optional(
          () => (_loans.getEntries(), _loans.getRepayments()).wait);
      if (profile != await _profiles.getActiveProfileId()) return null;
      if (changed()) continue;
      final builder = WrappedYearBuilder(
        year: year,
        today: season.today,
        netExpenseAmountForTransaction: provider.netExpenseAmountForTransaction,
        incomeAmountForTransaction: provider.incomeAmountForTransaction,
        isSelfTransfer: provider.isSelfTransfer,
        resolvePrimaryCounterparty: provider.resolvePrimaryCounterparty,
        holderNames: provider.accounts
            .where((a) => a.profileId == profile)
            .map((a) => a.accountHolderName),
        bankNames: [
          ...provider.bankNamesById.values,
          ...provider.bankShortNamesById.values
        ],
        categories: provider.categories,
        loans: loans?.$1 ?? const [],
        repayments: loans?.$2 ?? const [],
        isExcludedFromTotals: provider.isExcludedFromTotals,
        accountNumber: (tx) =>
            provider.accountSummaryForTransaction(tx)?.accountNumber,
        bankShortNames: provider.bankShortNamesById,
        trackPlaces: !settings.hiddenScenes.contains('places'),
      );
      // Provider methods need the UI isolate. Give input and frames a turn
      // after a small fraction of a 16 ms frame, even during a large import.
      final slice = Stopwatch()..start();
      for (final tx in provider.allTransactions) {
        if (tx.profileId == profile) builder.add(tx);
        if (slice.elapsedMicroseconds < 3000) continue;
        await Future<void>.delayed(Duration.zero);
        if (changed()) break;
        slice.reset();
      }
      if (profile != await _profiles.getActiveProfileId()) return null;
      if (changed()) continue;
      final first = builder.firstDate;
      if (first == null) return null;
      final places = builder.trackPlaces
          ? _optional(
              () => readWrappedPlaces(profile, builder, bundle: mapBundle))
          : null;
      final bills = settings.hiddenScenes.contains('shared')
          ? null
          : _optional(
              () => readWrappedBills(first, season.today, storage: storage));
      for (final _ in builder.preparePeople()) {
        if (slice.elapsedMicroseconds < 3000) continue;
        await Future<void>.delayed(Duration.zero);
        if (changed()) break;
        slice.reset();
      }
      if (changed()) continue;
      final names = await _checkNames(builder, settings, changed);
      final result = settings.apply(builder.finish(
        excludeNames: names.excluded,
        checkedNames: names.checked,
        hideStayed: loans == null,
        places: await places ?? const [],
        bills: await bills ?? const [],
      )!);
      if (profile != await _profiles.getActiveProfileId()) return null;
      if (changed()) continue;
      if (result == null) return null;
      final best = builder.biggestPayment;
      _PaymentQuestion? ask;
      if (best != null &&
          best.reference.trim().isNotEmpty &&
          !provider.isSelfTransfer(best)) {
        ask = _PaymentQuestion(
          best,
          date: result.days[result.biggestDay!].date,
          birr: provider.netExpenseAmountForTransaction(best),
          to: provider.resolvePrimaryCounterparty(best),
        );
      }
      _questions[result] = (profile: profile, ask: ask);
      return result;
    }
    throw StateError('Payments are still changing. Reopen Wrapped.');
  }

  // A missing table or locked keychain must only cost its own scene.
  Future<T?> _optional<T>(Future<T> Function() read) async {
    try {
      return await read().timeout(optionalReadLimit);
    } catch (_) {
      return null;
    }
  }

  Future<({Set<String> excluded, Set<String> checked})> _checkNames(
      WrappedYearBuilder builder,
      WrappedSwitch settings,
      bool Function() changed) async {
    final excluded = <String>{};
    final checked = <String>{};
    final slice = Stopwatch()..start();
    for (var round = 0; round < 3; round++) {
      final candidates = builder.namesToCheck(excluded, settings.hiddenScenes)
        ..removeAll(checked);
      // Share the first batch with the clock. At most one reference per day.
      final openings = round == 0 && !settings.hiddenScenes.contains('hour')
          ? builder.openingReferences
          : const <String>[];
      if (candidates.isEmpty && openings.isEmpty) break;

      final owners = <String, String>{};
      for (final key in candidates) {
        for (final ref in builder.referencesFor(key)) {
          if (ref.isEmpty) {
            excluded.add(key);
            break;
          }
          owners[ref] = key;
          if (slice.elapsedMicroseconds < 3000) continue;
          await Future<void>.delayed(Duration.zero);
          if (changed()) return (excluded: excluded, checked: checked);
          slice.reset();
        }
      }
      final messages = await _optional(() => _messages
          .getForTransactionReferences(owners.keys.followedBy(openings)));
      if (messages == null || changed()) break;
      for (final sms in messages) {
        if (round == 0) builder.readOpening(sms);
        final key = owners[sms.transactionReference];
        if (key != null &&
            !excluded.contains(key) &&
            isWrappedMerchantPayment(sms.body)) {
          excluded.add(key);
        }
        if (slice.elapsedMicroseconds < 3000) continue;
        await Future<void>.delayed(Duration.zero);
        if (changed()) return (excluded: excluded, checked: checked);
        slice.reset();
      }
      // A successful lookup can return only a subset of the receipts.
      // A failed batch breaks above and never clears a new candidate.
      checked.addAll(candidates.difference(excluded));
      if (!candidates.any(excluded.contains)) break;
    }
    return (excluded: excluded, checked: checked);
  }

  String _key(int profile, String reference) =>
      'wrapped.$profile.answer.$reference';

  @override
  Future<WrappedQuestion?> question(WrappedYear year) async {
    final snapshot = _questions[year];
    if (snapshot == null) return null;
    final prefs = await SharedPreferences.getInstance();
    final profile = await _profiles.getActiveProfileId();
    if (profile == null || profile != snapshot.profile) {
      throw StateError('The profile changed. Reopen Wrapped.');
    }
    final ask = snapshot.ask;
    if (ask == null || prefs.containsKey(_key(profile, ask.reference))) {
      return null;
    }
    return ask;
  }

  @override
  Future<void> answer(WrappedQuestion question,
      {required bool wasSpending}) async {
    await _ready();
    final profile = await _profiles.getActiveProfileId();
    // A reparse can move or remove a payment before the provider reloads.
    final tx = await TransactionRepository()
        .getTransactionByReference(question.reference);
    if (profile == null ||
        tx == null ||
        tx.profileId != profile ||
        question is! _PaymentQuestion ||
        !question.matches(tx) ||
        provider.isSelfTransfer(tx) ||
        provider.netExpenseAmountForTransaction(tx) != question.birr) {
      throw StateError('The payment changed. Reopen Wrapped.');
    }
    if (!wasSpending) {
      int? selfId() => provider.categories
          .where((c) => c.flow == 'expense' && isSelfCategoryFilter(c))
          .firstOrNull
          ?.id;
      if (selfId() == null) {
        await provider.createCategory(
          name: 'Self',
          essential: false,
          flow: 'expense',
          colorKey: 'gray',
        );
      }
      final id = selfId();
      if (id == null || profile != await _profiles.getActiveProfileId()) {
        throw StateError('Could not file this payment as Self.');
      }
      final wasRepayment =
          provider.categoriesForTransaction(tx).any(isRepaymentCategory);
      final updated = await provider.updateCategoriesForTransaction(
        tx,
        categoryIds: [id],
        primaryCategoryId: id,
      );
      if (wasRepayment) {
        await _loans.deleteRepaymentForTransaction(updated.reference);
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(profile, question.reference), wasSpending);
  }
}

// Self replaces the entire category selection, including any exact splits.
class _PaymentQuestion extends WrappedQuestion {
  _PaymentQuestion(this.payment,
      {required super.date, required super.birr, super.to})
      : super(reference: payment.reference);

  final Transaction payment;

  bool matches(Transaction tx) =>
      tx.profileId == payment.profileId &&
      tx.type == payment.type &&
      tx.time == payment.time &&
      tx.bankId == payment.bankId &&
      tx.accountNumber == payment.accountNumber &&
      tx.ownerAccountNumber == payment.ownerAccountNumber &&
      tx.amount == payment.amount &&
      tx.receiver == payment.receiver &&
      tx.creditor == payment.creditor &&
      listEquals(tx.selectedCategoryIds, payment.selectedCategoryIds) &&
      listEquals(tx.categorySplits, payment.categorySplits);
}
