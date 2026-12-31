import 'dart:async';
import 'dart:ui';

import 'package:another_telephony/telephony.dart';
import 'package:flutter/foundation.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/utils/pattern_parser.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/failed_parse.dart';
import 'package:totals/models/transaction_source_sms.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/category_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:flutter/widgets.dart';
import 'package:totals/services/failed_parse_review_service.dart';
import 'package:totals/services/fallback_sms_parser.dart';
import 'package:totals/services/notification_service.dart';
import 'package:totals/services/notification_settings_service.dart';
import 'package:totals/services/self_transfer_notification_resolver.dart';
import 'package:totals/services/budget_alert_service.dart';
import 'package:totals/services/background_refresh_signal_service.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/services/widget_service.dart';
import 'package:totals/repositories/profile_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/repositories/joined_sms_repository.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/services/sms_payment_importer.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/sms_transaction_source.dart';
import 'package:totals/utils/sms_message_classifier.dart';
import 'package:totals/utils/transaction_duplicate_detector.dart';
import 'package:totals/services/account_ownership_service.dart';
import 'package:totals/services/transaction_location_capture_service.dart';
import 'package:totals/utils/account_identity.dart';

enum ParseStatus {
  success,
  noBank,
  noPattern,
  duplicate,
  unregisteredBank,
}

class ParseResult {
  final ParseStatus status;
  final Transaction? transaction;
  final String? reason;

  /// The saved payment that the message was joined to, as the second SMS
  /// about it. The status is [ParseStatus.duplicate] then: nothing new came in.
  final Transaction? joinedTo;

  const ParseResult({
    required this.status,
    this.transaction,
    this.reason,
    this.joinedTo,
  });

  /// Whether the message is dealt with, so there's nothing left to report.
  bool get isResolved => status == ParseStatus.success || joinedTo != null;
}

class TodaySmsSyncResult {
  final int processed;
  final int added;
  final int duplicates;
  final int noPattern;
  final int skipped;
  final int errors;
  final bool permissionDenied;

  const TodaySmsSyncResult({
    this.processed = 0,
    this.added = 0,
    this.duplicates = 0,
    this.noPattern = 0,
    this.skipped = 0,
    this.errors = 0,
    this.permissionDenied = false,
  });

  bool get hasBankMessages => processed > 0;
}

// Top-level function for background execution
@pragma('vm:entry-point')
onBackgroundMessage(SmsMessage message) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    if (CustomPatternConstants.enabled !=
        await CustomPatternConstants.load(reload: true)) {
      SmsService.invalidateBankCache();
    }

    // Never print an SMS, who sent it or what was read from it, here or
    // anywhere: the phone's log can be read by others, also in a release.
    final String? address = message.address;
    final String? body = message.body;
    if (body == null) return;

    if (await SmsService.isRelevantMessage(
      address,
      allowRemoteBankFetch: false,
    )) {
      final receivedAt = message.date == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(message.date!);
      final transaction = await SmsService.processMessage(body, address!,
          notifyUser: true,
          messageDate: receivedAt,
          sourceMessageId: message.id,
          sourceSubscriptionId: message.subscriptionId,
          allowRemoteBankFetch: false,
          allowRemotePatternFetch: false);
      if (transaction != null) {
        BackgroundRefreshSignalService.notifyDataChanged();
      }
    }
  } catch (e, stack) {
    print("debug: BG: CRITICAL ERROR: ${e.runtimeType}");
    print(stack);
  }
}

class SmsService {
  final Telephony _telephony = Telephony.instance;
  static final BankConfigService _bankConfigService = BankConfigService();
  static final SelfTransferNotificationResolver
      _selfTransferNotificationResolver = SelfTransferNotificationResolver();
  static Future<void> _transactionNotificationTurn = Future<void>.value();
  static List<Bank>? _cachedBanks;
  static bool _cachedBanksLoadedWithRemoteFetch = false;
  static DateTime? _cachedBanksLoadedAt;

  /// Goes up each time the cached banks are dropped.
  static int _bankCacheGeneration = 0;
  static IgnoredSmsKinds? _ignoredKinds;
  static DateTime? _ignoredKindsLoadedAt;
  static const Duration _bankCacheMissRefresh = Duration(minutes: 1);
  static const String _atmCashCutoffPrefPrefix =
      'atm_cash_transfer_cutoff_iso_profile_';
  static const String _lastSmsCatchupPrefPrefix =
      'sms_last_catchup_epoch_ms_profile_';
  static const int _dashenBankId = 4;
  static const int _canonicalInboxLookupAttempts = 3;
  static const Duration _canonicalInboxLookupDelay =
      Duration(milliseconds: 750);
  static const Duration _canonicalInboxLookupWindow = Duration(minutes: 2);
  static const Duration _canonicalInboxLookupFutureSlack =
      Duration(seconds: 15);

  // Callback for foreground-only UI updates.
  ValueChanged<Transaction>? onTransactionSaved;

  void _registerIncomingSmsListener() {
    _telephony.listenIncomingSms(
      onNewMessage: _handleForegroundMessage,
      onBackgroundMessage: onBackgroundMessage,
    );
  }

  Future<void> init() async {
    final permissionStatus = await Permission.sms.status;
    if (permissionStatus.isGranted) {
      _registerIncomingSmsListener();
      unawaited(() async {
        try {
          await AccountOwnershipService.instance.runPendingMigration();
        } catch (error) {
          debugPrint(
            'debug: Pending account ownership migration failed: '
            '${error.runtimeType}',
          );
        }
      }());
    } else {
      print("debug: SMS Permission denied");
    }
  }

  void _handleForegroundMessage(SmsMessage message) async {
    if (message.body == null) return;

    try {
      if (await SmsService.isRelevantMessage(message.address)) {
        final receivedAt = message.date == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(message.date!);
        final tx = await SmsService.processMessage(
            message.body!, message.address!,
            notifyUser: true,
            messageDate: receivedAt,
            sourceMessageId: message.id,
            sourceSubscriptionId: message.subscriptionId);
        if (tx != null && onTransactionSaved != null) {
          onTransactionSaved!(tx);
        }
      }
    } catch (e) {
      print("debug: Error processing foreground message: ${e.runtimeType}");
    }
  }

  Future<TodaySmsSyncResult> syncTodayBankSms() async {
    final permissionStatus = await Permission.sms.status;
    if (!permissionStatus.isGranted) {
      return const TodaySmsSyncResult(permissionDenied: true);
    }

    _registerIncomingSmsListener();
    await _getAtmCashTransferCutoff();

    final scanEndedAt = DateTime.now();
    final result = await _syncBankSmsRange(
      start: _startOfDay(scanEndedAt),
      includeStart: true,
      end: scanEndedAt,
      includeEnd: true,
    );
    if (!result.permissionDenied && result.errors == 0) {
      await _setLastSmsCatchupAt(scanEndedAt);
    }
    return result;
  }

  Future<TodaySmsSyncResult> syncMissedBankSmsSinceLastCatchup() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const TodaySmsSyncResult();
    }

    final permissionStatus = await Permission.sms.status;
    if (!permissionStatus.isGranted) {
      return const TodaySmsSyncResult(permissionDenied: true);
    }

    await _getAtmCashTransferCutoff();

    final scanEndedAt = DateTime.now();
    final startOfDay = _startOfDay(scanEndedAt);
    final lastCatchupAt = await _getLastSmsCatchupAt();
    final hasCursor = lastCatchupAt != null &&
        lastCatchupAt.isAfter(startOfDay) &&
        !lastCatchupAt.isAfter(scanEndedAt);

    final result = await _syncBankSmsRange(
      start: hasCursor ? lastCatchupAt : startOfDay,
      includeStart: !hasCursor,
      end: scanEndedAt,
      includeEnd: true,
    );

    if (!result.permissionDenied && result.errors == 0) {
      await _setLastSmsCatchupAt(scanEndedAt);
    }

    return result;
  }

  Future<TodaySmsSyncResult> _syncBankSmsRange({
    required DateTime start,
    required bool includeStart,
    required DateTime end,
    required bool includeEnd,
  }) async {
    final lowerBound = start.millisecondsSinceEpoch.toString();
    final upperBound = end.millisecondsSinceEpoch.toString();

    final startFilter = includeStart
        ? SmsFilter.where(SmsColumn.DATE).greaterThanOrEqualTo(lowerBound)
        : SmsFilter.where(SmsColumn.DATE).greaterThan(lowerBound);
    final filter = includeEnd
        ? startFilter.and(SmsColumn.DATE).lessThanOrEqualTo(upperBound)
        : startFilter.and(SmsColumn.DATE).lessThan(upperBound);

    final messages = await _telephony.getInboxSms(
      columns: const [
        SmsColumn.ID,
        SmsColumn.ADDRESS,
        SmsColumn.BODY,
        SmsColumn.DATE,
        SmsColumn.SUBSCRIPTION_ID,
      ],
      filter: filter,
      sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
    );

    return _processInboxMessages(messages);
  }

  Future<TodaySmsSyncResult> _processInboxMessages(
    List<SmsMessage> messages,
  ) async {
    int processed = 0;
    int added = 0;
    int duplicates = 0;
    int noPattern = 0;
    int skipped = 0;
    int errors = 0;

    // Oldest first, the way they would have arrived: the second SMS about a
    // payment finds the first one, and the newest balance is stored last.
    for (final message in messages.reversed) {
      final body = message.body;
      final address = message.address;
      if (body == null || address == null) {
        skipped++;
        continue;
      }

      final bank = await getRelevantBank(address);
      if (bank == null) {
        skipped++;
        continue;
      }

      processed++;
      final messageDate = message.date != null
          ? DateTime.fromMillisecondsSinceEpoch(message.date!)
          : null;

      try {
        final result = await _processMessageInternal(
          body,
          address,
          messageDate: messageDate,
          sourceMessageId: message.id,
          sourceSubscriptionId: message.subscriptionId,
          notifyUser: false,
          recordFailure: false,
        );
        switch (result.status) {
          case ParseStatus.success:
            added++;
            break;
          case ParseStatus.duplicate:
            duplicates++;
            break;
          case ParseStatus.noPattern:
            noPattern++;
            break;
          case ParseStatus.noBank:
          case ParseStatus.unregisteredBank:
            skipped++;
            break;
        }
      } catch (e) {
        errors++;
        print("debug: Error processing SMS: ${e.runtimeType}");
      }
    }

    return TodaySmsSyncResult(
      processed: processed,
      added: added,
      duplicates: duplicates,
      noPattern: noPattern,
      skipped: skipped,
      errors: errors,
    );
  }

  /// Checks if the message address matches any of our known bank codes.
  static Future<bool> isRelevantMessage(
    String? address, {
    bool allowRemoteBankFetch = true,
  }) async {
    if (address == null) return false;
    final bank = await getRelevantBank(
      address,
      allowRemoteFetch: allowRemoteBankFetch,
    );
    return bank != null;
  }

  /// Identifies the bank associated with the sender address.
  static Future<Bank?> getRelevantBank(
    String? address, {
    bool allowRemoteFetch = true,
  }) async {
    final (bank, _) = await _relevantBankAmong(
      address,
      allowRemoteFetch: allowRemoteFetch,
    );
    return bank;
  }

  /// The bank [address] belongs to, with the list of banks it was looked up
  /// in. A caller that goes on working with the banks uses this list: the
  /// cached one is dropped whenever a bank or sender is taught, which can
  /// happen while a message is on its way through.
  static Future<(Bank?, List<Bank>)> _relevantBankAmong(
    String? address, {
    bool allowRemoteFetch = true,
  }) async {
    if (address == null) return (null, const <Bank>[]);

    // Fetch banks from database (with static caching)
    var banks = _cachedBanks;
    if (banks == null ||
        (allowRemoteFetch && !_cachedBanksLoadedWithRemoteFetch)) {
      banks = await _loadBanksIntoCache(allowRemoteFetch: allowRemoteFetch);
    }

    final bank = findBestBankForSenderAddress(address, banks);
    if (bank != null) return (bank, banks);

    // The background SMS isolate keeps its cache, so a sender taught in the
    // app after it loaded would stay unknown. Re-read the banks on a miss, at
    // most once a minute.
    final loadedAt = _cachedBanksLoadedAt;
    if (loadedAt != null &&
        DateTime.now().difference(loadedAt) < _bankCacheMissRefresh) {
      return (null, banks);
    }
    banks = await _loadBanksIntoCache(allowRemoteFetch: false);
    return (findBestBankForSenderAddress(address, banks), banks);
  }

  /// Reads the banks, and keeps them at hand unless the cache was dropped
  /// while they were being read: something was taught meanwhile, and this
  /// list may be from before it.
  static Future<List<Bank>> _loadBanksIntoCache({
    required bool allowRemoteFetch,
  }) async {
    final generation = _bankCacheGeneration;
    final banks =
        await _bankConfigService.getBanks(allowRemoteFetch: allowRemoteFetch);
    if (generation == _bankCacheGeneration) {
      _cachedBanks = banks;
      if (allowRemoteFetch) _cachedBanksLoadedWithRemoteFetch = true;
      _cachedBanksLoadedAt = DateTime.now();
    }
    return banks;
  }

  static double sanitizeAmount(String? raw) {
    if (raw == null) return 0.0;

    String cleaned = raw.trim();

    // Remove all characters except digits and decimal points
    cleaned = cleaned.replaceAll(RegExp(r'[^0-9.]'), '');

    // If multiple dots exist, keep only the first valid decimal
    int firstDot = cleaned.indexOf('.');
    if (firstDot != -1) {
      // Remove all dots after the first one
      cleaned = cleaned.substring(0, firstDot + 1) +
          cleaned.substring(firstDot + 1).replaceAll('.', '');
    }

    // If the string ends with a dot, add a zero → "12." → "12.0"
    if (cleaned.endsWith('.')) {
      cleaned = cleaned + '0';
    }

    // If empty after cleaning, return 0
    if (cleaned.isEmpty) return 0.0;

    // Safe parse
    return double.tryParse(cleaned) ?? 0.0;
  }

  static Future<void> _recordFailedParse({
    required String address,
    required String body,
    required String reason,
    DateTime? timestamp,
    int? bankId,
  }) async {
    if (bankId != null && !(await _hasRegisteredAccountForBank(bankId))) return;

    await FailedParseRepository().add(
      FailedParse(
        address: address,
        body: body,
        reason: reason,
        timestamp: (timestamp ?? DateTime.now()).toIso8601String(),
      ),
    );
  }

  /// Drops the cached bank list so a bank or sender added while teaching a
  /// pattern is recognized without restarting the app.
  static void invalidateBankCache() {
    _cachedBanks = null;
    _cachedBanksLoadedWithRemoteFetch = false;
    _cachedBanksLoadedAt = null;
    _bankCacheGeneration++;
  }

  /// Drops the cached kinds of messages the user said aren't payments.
  static void invalidateIgnoredKinds() {
    _ignoredKinds = null;
    _ignoredKindsLoadedAt = null;
  }

  /// What the user said isn't a payment. Re-read at most once a minute, for
  /// the background SMS isolate.
  static Future<IgnoredSmsKinds> _knownIgnoredKinds() async {
    final loadedAt = _ignoredKindsLoadedAt;
    if (_ignoredKinds == null ||
        loadedAt == null ||
        DateTime.now().difference(loadedAt) >= _bankCacheMissRefresh) {
      try {
        _ignoredKinds = IgnoredSmsKinds(await IgnoredSmsKindRepository().getAll());
      } catch (e) {
        debugPrint(
          'debug: Error loading ignored message kinds: ${e.runtimeType}',
        );
        _ignoredKinds = IgnoredSmsKinds.none;
      }
      _ignoredKindsLoadedAt = DateTime.now();
    }
    return _ignoredKinds!;
  }

  /// Whether the user said messages like this one aren't payments.
  static Future<bool> _isIgnoredKind(
    Bank bank,
    String address,
    String body,
  ) async =>
      (await _knownIgnoredKinds()).match(
        scope: IgnoredSmsKinds.scopeFor(address, bank),
        address: address,
        body: body,
      ) !=
      null;

  /// The same for a message that the user's own answers read as [details], by
  /// the rule of the imports: see [IgnoredSmsKinds.keepsOut].
  static Future<bool> _isPutAway(
    Bank bank,
    String address,
    String body,
    Map<String, dynamic> details,
  ) async {
    final kinds = await _knownIgnoredKinds();
    if (kinds.isEmpty && !SmsMessageClassifier.isVerification(body)) {
      return false;
    }
    final regex = details[PatternParser.patternDetail];
    final taught = await CustomSmsPatternRepository().getPatterns(
      bankId: bank.id,
    );
    return kinds.keepsOut(
      taught: taught.where((pattern) => pattern.regex == regex).firstOrNull,
      address: address,
      body: body,
    );
  }

  /// For teaching a bank: whether a message looks like money moving, by its
  /// wording or, in any language, by its shape.
  static bool looksLikeTransactionMessage(String messageBody) {
    if (SmsMessageClassifier.isVerification(messageBody)) return false;
    return _hasPaymentWording(messageBody) ||
        _looksLikePaymentByShape(messageBody);
  }

  /// Whether a message no pattern read is worth reporting as a payment
  /// Totals couldn't read.
  ///
  /// A bank with built-in patterns needs a payment word, as it always has:
  /// its balance replies, rate updates and reminders have amounts and
  /// account numbers too, and nobody asked to hear about those. A bank read
  /// only by what the user taught may write in any language, so there the
  /// shape counts as well; "It's not a payment" silences a kind for good.
  @visibleForTesting
  static bool looksLikeUnreadPayment(
    String messageBody, {
    required bool bankHasBuiltInPatterns,
  }) {
    if (SmsMessageClassifier.isVerification(messageBody)) return false;
    if (_hasPaymentWording(messageBody)) return true;
    return !bankHasBuiltInPatterns && _looksLikePaymentByShape(messageBody);
  }

  /// Whether "Was this a transaction?" comes up for a message of [bankId] that
  /// nothing reads. Not for the two notices that Telebirr sends besides the
  /// SMS about the payment.
  static bool asksAbout(
    String messageBody, {
    required int bankId,
    required bool bankHasBuiltInPatterns,
  }) {
    final isNotice = bankId == 6 &&
        (SmsMessageClassifier.isTelebirrAtmAuthorization(messageBody) ||
            SmsMessageClassifier.isTelebirrAirtimeReceipt(messageBody));
    return !isNotice &&
        looksLikeUnreadPayment(
          messageBody,
          bankHasBuiltInPatterns: bankHasBuiltInPatterns,
        );
  }

  /// A payment word ("debited", "received") together with an amount.
  static bool _hasPaymentWording(String messageBody) {
    final normalized =
        messageBody.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return false;

    final hasTransactionKeyword = _transactionKeyword.hasMatch(normalized);
    final hasSupportingKeyword = _supportingKeyword.hasMatch(normalized);
    final hasMonetaryAmount = RegExp(
      r'(?:etb|birr|br)\s*\d|\d[\d,]*(?:\.\d{1,2})?\s*(?:etb|birr|br)',
      caseSensitive: false,
    ).hasMatch(messageBody);
    // "credited with 5000": no currency word, but the number sits where the
    // amount goes.
    final saysAmount = _amountAfterPaymentWord.hasMatch(normalized);

    // Failures ("insufficient balance for the requested transaction") and
    // codes have the words but no amount.
    return hasTransactionKeyword &&
        (hasSupportingKeyword || hasMonetaryAmount || saysAmount) &&
        (saysAmount || _moneyAmount.hasMatch(messageBody));
  }

  static final RegExp _transactionKeyword = _wordStartPattern(const [
    'debited', 'credited', 'deposit', 'withdraw', 'withdrawal', 'transfer', //
    'transferred', 'payment', 'paid', 'purchase', 'received', 'sent', 'spent',
    'cash out', 'cashout', 'atm', 'trx', 'txn', 'transaction',
  ]);
  static final RegExp _supportingKeyword = _wordStartPattern(const [
    'balance', 'amount', 'amt', 'available balance', 'ref', 'reference', //
    'account', 'ac', 'a/c', 'card', 'merchant', 'pos', 'wallet', 'etb',
    'birr', 'br',
  ]);

  /// Any of [words] where a word starts, so "sent" counts in "you sent" but
  /// not in "consent", and "br" in "Br 500" but not in "telebirr".
  static RegExp _wordStartPattern(List<String> words) =>
      RegExp('(?<![a-z])(?:${words.map(RegExp.escape).join('|')})');

  // An amount with cents, but not a date like 27.10.2026; a period that ends
  // the sentence is fine, and so is the one in "Br.500.00".
  static const String _centsAmount =
      r'(?<!\d)(?<!\d[.,])\d[\d,]*\.\d{2}(?!\d|\.\d)';
  static final RegExp _decimalAmount = RegExp(_centsAmount);
  // "Br" after a number only as a whole word: "500 Br", not "5 branches". The
  // same goes for a currency before a period, a colon or a sign ("Br.500",
  // "ETB: 500", "ETB -500"): "telebirr. 24 hours" isn't an amount. A period
  // with a space after it can end the sentence ("... in ETB. 10 winners every
  // week"), so there it takes a short form and three digits: "ETB. 500".
  static final RegExp _moneyAmount = RegExp(
    '$_centsAmount'
    r'|(?:etb|birr|br|ብር)\s*\d[\d,]*(?:\.\d+)?'
    r'|(?<![a-z\u1200-\u137f])(?:etb|birr|br|ብር)'
    r'(?:[.:][-+]?|:\s+[-+]?|\s*[-+])\d'
    r'|(?<![a-z])(?:etb|br)\.\s+\d[\d,]*\d\d(?![\d%/:])'
    r'|\d[\d,]*(?:\.\d+)?\s*(?:etb|birr|br\b|ብር)',
    caseSensitive: false,
  );
  // A plain number where the amount goes, for messages with no currency
  // word, or one with a period ("received ETB. 50 from"): right after a
  // payment word ("credited with 5000", "payment of 2,500", "Amount: 5000"),
  // and followed by the end of the sentence or a word like "to" or "from".
  // So not a count of something else ("received 150 Min", "sent 2 messages"),
  // a time or a date, and not a phone or account number (more than seven
  // digits in a row). Read on lowercase text with single spaces.
  static final RegExp _amountAfterPaymentWord = RegExp(
    r'(?<![a-z])(?:'
    r'(?:debited|credited|received|sent|paid|withdrawn|withdrew|deposited'
    r'|transferred|transfered|spent)'
    r'(?: (?:with|by|of|an|a|the|amount|sum|total)){0,4} '
    r'|(?:payment|deposit|withdrawal|transfer|purchase|transaction) of '
    r'|(?:amount|amt)(?: of| ?[:=-])? ?'
    r')(?:(?:etb|birr|br)\. ?)?'
    r'(?:\d{1,3}(?:,\d{3})+|\d{1,7})(?:\.\d+)?(?![\d.,]?\d)'
    r'(?: ?$| ?[.,;!)\]]| (?:to|from|on|at|by|for|in|into|via|and|with|using'
    r'|through|as|has|have|is|was|ref|reference|txn|trx|transaction|your'
    r'|available|current|balance|bal|successfully|dated|date)(?![a-z]))',
  );
  static final RegExp _maskedAccountNumber =
      RegExp(r'\d+[*xX]{2,}\d+|[*xX]{3,}\d{3,}');
  static final RegExp _transactionCode =
      RegExp(r'\b(?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{8,}\b');

  /// Payment messages in any language, by their shape: two amounts with
  /// cents (the amount and a balance or fee), or an amount with a hidden
  /// account number or a transaction code. Round amounts alone don't count:
  /// promotions are full of them ("ከ100 ብር ጀምሮ ... እስከ 10,000 ብር").
  static bool _looksLikePaymentByShape(String messageBody) {
    if (_decimalAmount.allMatches(messageBody).length >= 2) return true;
    if (!_moneyAmount.hasMatch(messageBody)) return false;
    return _maskedAccountNumber.hasMatch(messageBody) ||
        _transactionCode.hasMatch(messageBody);
  }

  /// Whether "Was this a transaction?" can be asked: it's switched on, and
  /// the phone lets Totals show notifications.
  static Future<bool> _canAskAboutUnread() async {
    final enabled = await NotificationSettingsService.instance
        .isFailedParseReviewNotificationsEnabled();
    return enabled && !await NotificationService.instance.areBlocked();
  }

  static Future<bool> _hasRegisteredAccountForBank(int bankId) async {
    final accounts = await AccountRepository().getAccounts();
    return accounts.any((account) => account.bank == bankId);
  }

  static String _normalizeSmsComparisonText(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static Set<String> _smsComparisonTokens(String value) {
    return _normalizeSmsComparisonText(value)
        .split(RegExp(r'\s+'))
        .where((token) => token.length >= 2)
        .toSet();
  }

  static bool _bodiesLookRelated(String originalBody, String inboxBody) {
    final original = _normalizeSmsComparisonText(originalBody);
    final inbox = _normalizeSmsComparisonText(inboxBody);
    if (original.isEmpty || inbox.isEmpty) return false;
    if (original == inbox) return originalBody.trim() != inboxBody.trim();
    if (inbox.contains(original) || original.contains(inbox)) return true;

    final originalTokens = _smsComparisonTokens(originalBody);
    final inboxTokens = _smsComparisonTokens(inboxBody);
    if (originalTokens.isEmpty || inboxTokens.isEmpty) return false;

    var overlap = 0;
    for (final token in originalTokens) {
      if (inboxTokens.contains(token)) overlap++;
    }

    final smallerSetSize = originalTokens.length < inboxTokens.length
        ? originalTokens.length
        : inboxTokens.length;
    return overlap / smallerSetSize >= 0.7;
  }

  static int _canonicalInboxCandidateScore({
    required SmsMessage message,
    required String originalSenderAddress,
    required String originalBody,
    required DateTime anchor,
    required Bank bank,
    required List<Bank> banks,
  }) {
    final body = message.body;
    final address = message.address;
    if (body == null || address == null) return -1;
    if (!_bodiesLookRelated(originalBody, body)) return -1;

    final normalizedOriginalSender =
        normalizeBankSenderToken(originalSenderAddress);
    final normalizedCandidateSender = normalizeBankSenderToken(address);
    final sameSender = normalizedCandidateSender == normalizedOriginalSender;
    final sameBank = sameSender ||
        senderAddressMatchesBank(
          bank,
          address,
          allBanks: banks,
        );
    if (!sameBank) return -1;

    final messageTime = message.date == null
        ? anchor
        : DateTime.fromMillisecondsSinceEpoch(message.date!);
    final distanceMs = messageTime.difference(anchor).inMilliseconds.abs();
    if (distanceMs > _canonicalInboxLookupWindow.inMilliseconds) return -1;

    var score = 0;
    if (sameSender) score += 40;
    if (looksLikeTransactionMessage(body)) score += 20;
    if (body.length > originalBody.length) score += 10;
    score += 20 -
        ((distanceMs / _canonicalInboxLookupWindow.inMilliseconds) * 20)
            .round();
    return score;
  }

  static Future<SmsMessage?> _findCanonicalInboxCopy({
    required String originalBody,
    required String senderAddress,
    required DateTime? messageDate,
    required Bank bank,
    required List<Bank> banks,
  }) async {
    final anchor = messageDate ?? DateTime.now();
    final lowerBound = anchor
        .subtract(_canonicalInboxLookupWindow)
        .millisecondsSinceEpoch
        .toString();
    final upperBound = DateTime.now()
        .add(_canonicalInboxLookupFutureSlack)
        .millisecondsSinceEpoch
        .toString();
    final filter = SmsFilter.where(SmsColumn.DATE)
        .greaterThanOrEqualTo(lowerBound)
        .and(SmsColumn.DATE)
        .lessThanOrEqualTo(upperBound);

    final messages = await Telephony.instance.getInboxSms(
      columns: const [
        SmsColumn.ID,
        SmsColumn.ADDRESS,
        SmsColumn.BODY,
        SmsColumn.DATE,
        SmsColumn.SUBSCRIPTION_ID,
      ],
      filter: filter,
      sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
    );

    SmsMessage? best;
    var bestScore = -1;
    for (final message in messages) {
      final score = _canonicalInboxCandidateScore(
        message: message,
        originalSenderAddress: senderAddress,
        originalBody: originalBody,
        anchor: anchor,
        bank: bank,
        banks: banks,
      );
      if (score > bestScore) {
        best = message;
        bestScore = score;
      }
    }

    return best;
  }

  static Future<ParseResult?> _retryCanonicalInboxCopy({
    required String originalBody,
    required String senderAddress,
    required DateTime? messageDate,
    required Bank bank,
    required bool skipDashenExpenseDuplicates,
    required bool skipAutoCategorization,
    required bool allowRemoteBankFetch,
    required bool allowRemotePatternFetch,
  }) async {
    debugPrint(
      "debug: Looking for canonical inbox copy before failed parse review",
    );
    final banks = await _bankConfigService.getBanks(
      allowRemoteFetch: allowRemoteBankFetch,
    );

    for (var attempt = 0; attempt < _canonicalInboxLookupAttempts; attempt++) {
      await Future<void>.delayed(_canonicalInboxLookupDelay);
      final inboxMessage = await _findCanonicalInboxCopy(
        originalBody: originalBody,
        senderAddress: senderAddress,
        messageDate: messageDate,
        bank: bank,
        banks: banks,
      );
      if (inboxMessage?.body == null || inboxMessage?.address == null) {
        continue;
      }

      debugPrint("debug: Retrying parse with canonical inbox SMS copy");
      final inboxDate = inboxMessage!.date == null
          ? messageDate
          : DateTime.fromMillisecondsSinceEpoch(inboxMessage.date!);
      final result = await _processMessageInternal(
        inboxMessage.body!,
        inboxMessage.address!,
        messageDate: inboxDate,
        sourceMessageId: inboxMessage.id,
        sourceSubscriptionId: inboxMessage.subscriptionId,
        notifyUser: false,
        skipDashenExpenseDuplicates: skipDashenExpenseDuplicates,
        skipAutoCategorization: skipAutoCategorization,
        allowRemoteBankFetch: allowRemoteBankFetch,
        allowRemotePatternFetch: allowRemotePatternFetch,
        recordFailure: false,
      );
      if (result.status == ParseStatus.success ||
          result.status == ParseStatus.duplicate) {
        return result;
      }
    }

    return null;
  }

  static Bank? _bankById(List<Bank> banks, int bankId) {
    for (final bank in banks) {
      if (bank.id == bankId) return bank;
    }
    return null;
  }

  /// Stores the balances again after a saved payment changed: it got its
  /// balance, or it went to another account and took it along.
  static Future<void> _storeBalancesAfterChange(
    Transaction before,
    Transaction now, {
    required Bank bank,
    required List<Account> accounts,
  }) async {
    final owners = <String?>{
      for (final version in <Transaction>[before, now])
        resolveTransactionOwnership(
          transaction: version,
          bank: bank,
          accounts: accounts,
        )?.accountNumber,
    };
    if (owners.length == 1 && before.currentBalance == now.currentBalance) {
      return;
    }
    await AccountOwnershipService.instance.refreshStoredBalances(
      bankId: bank.id,
      before: <Transaction>[before],
    );
  }

  static final RegExp _atmWord = RegExp(r'(?<![a-z])atms?(?![a-z])');

  static bool _isAtmWithdrawal(
    Map<String, dynamic> details,
    String messageBody,
  ) {
    final type = (details['type'] ?? '').toString().toUpperCase();
    if (type != 'DEBIT') return false;

    final normalizedBody = messageBody.toLowerCase();
    final description = details['patternDescription'] as String? ?? '';
    // A built-in pattern has a title, but a taught one is described by the
    // words of its message, and "atm" is in "ATM card fee" and in "Fatma".
    if (description.startsWith(CustomSmsPattern.descriptionPrefix)) {
      return _atmWord.hasMatch(normalizedBody) &&
          normalizedBody.contains('withdraw');
    }
    if (description.toLowerCase().contains('atm')) {
      return true;
    }

    return normalizedBody.contains('atm') &&
        normalizedBody.contains('withdraw');
  }

  static Future<void> _ensureCashAccount() async {
    final accountRepo = AccountRepository();
    final accounts = await accountRepo.getAccounts();
    final hasCash = accounts.any((a) => a.bank == CashConstants.bankId);
    if (hasCash) return;

    final cashAccount = Account(
      accountNumber: CashConstants.defaultAccountNumber,
      bank: CashConstants.bankId,
      balance: 0.0,
      accountHolderName: CashConstants.defaultAccountHolderName,
      includeInTotals: false,
    );
    await accountRepo.saveAccount(cashAccount);
  }

  static Future<void> _createCashTransactionForAtmWithdrawal(
    Transaction withdrawal,
    List<Transaction> existingTransactions,
  ) async {
    final bankId = withdrawal.bankId;
    if (bankId == null || bankId == CashConstants.bankId) return;

    if (await _isWithdrawalBeforeCashCutoff(withdrawal)) return;

    final cashReference = CashConstants.buildAtmReference(withdrawal.reference);
    if (existingTransactions.any((t) => t.reference == cashReference)) {
      return;
    }

    await _ensureCashAccount();
    final currentCashBalance =
        await _currentCashWalletBalance(existingTransactions);

    final cashTransaction = Transaction(
      amount: withdrawal.amount,
      reference: cashReference,
      creditor: 'ATM withdrawal',
      time: withdrawal.time ?? DateTime.now().toIso8601String(),
      bankId: CashConstants.bankId,
      type: 'CREDIT',
      currentBalance:
          (currentCashBalance + withdrawal.amount).toStringAsFixed(2),
      transactionLink: withdrawal.reference,
      accountNumber: CashConstants.defaultAccountNumber,
      ownerAccountNumber: CashConstants.defaultAccountNumber,
    );

    await TransactionRepository().saveTransaction(cashTransaction);
  }

  static Future<double> _currentCashWalletBalance(
    List<Transaction> existingTransactions,
  ) async {
    final accountRepo = AccountRepository();
    final accounts = await accountRepo.getAccounts();
    final accountBase = accounts
        .where((a) => a.bank == CashConstants.bankId)
        .fold<double>(0.0, (sum, account) => sum + account.balance);

    final txDelta = existingTransactions
        .where((t) => t.bankId == CashConstants.bankId)
        .fold<double>(0.0, (sum, transaction) {
      if (transaction.type == 'DEBIT') return sum - transaction.amount;
      if (transaction.type == 'CREDIT') return sum + transaction.amount;
      return sum;
    });

    return accountBase + txDelta;
  }

  static Future<bool> _isWithdrawalBeforeCashCutoff(
      Transaction withdrawal) async {
    final withdrawalTime = DateTime.tryParse(withdrawal.time ?? '');
    if (withdrawalTime == null) return false;
    final cutoff = await _getAtmCashTransferCutoff();
    return withdrawalTime.isBefore(cutoff);
  }

  static Future<DateTime> _getAtmCashTransferCutoff() async {
    final profileRepo = ProfileRepository();
    final activeProfileId = await profileRepo.getActiveProfileId();
    final key = activeProfileId != null
        ? '$_atmCashCutoffPrefPrefix$activeProfileId'
        : '${_atmCashCutoffPrefPrefix}default';

    final prefs = await SharedPreferences.getInstance();
    final existingIso = prefs.getString(key);
    if (existingIso != null) {
      final parsed = DateTime.tryParse(existingIso);
      if (parsed != null) return parsed;
    }

    final cutoff = (await profileRepo.getActiveProfile())?.createdAt ??
        (await profileRepo.getDefaultProfile())?.createdAt ??
        DateTime.now();

    await prefs.setString(key, cutoff.toIso8601String());
    await _cleanupHistoricalAtmCashTransactions(cutoff);
    return cutoff;
  }

  static DateTime _startOfDay(DateTime date) {
    return DateTime(date.year, date.month, date.day);
  }

  static Future<DateTime?> _getLastSmsCatchupAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getInt(await _lastSmsCatchupPrefKey());
    if (raw == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(raw);
  }

  static Future<void> _setLastSmsCatchupAt(DateTime time) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      await _lastSmsCatchupPrefKey(),
      time.millisecondsSinceEpoch,
    );
  }

  static Future<String> _lastSmsCatchupPrefKey() async {
    final profileRepo = ProfileRepository();
    final activeProfileId = await profileRepo.getActiveProfileId();
    return activeProfileId != null
        ? '$_lastSmsCatchupPrefPrefix$activeProfileId'
        : '${_lastSmsCatchupPrefPrefix}default';
  }

  static Future<void> _cleanupHistoricalAtmCashTransactions(
      DateTime cutoff) async {
    final txRepo = TransactionRepository();
    final transactions = await txRepo.getTransactions();
    final staleReferences = transactions
        .where((transaction) {
          if (transaction.bankId != CashConstants.bankId) return false;
          if (!transaction.reference
              .startsWith(CashConstants.atmReferencePrefix)) {
            return false;
          }
          final txTime = DateTime.tryParse(transaction.time ?? '');
          if (txTime == null) return false;
          return txTime.isBefore(cutoff);
        })
        .map((transaction) => transaction.reference)
        .toList(growable: false);

    if (staleReferences.isEmpty) return;

    await txRepo.deleteTransactionsByReferences(staleReferences);
    print(
        "debug: Removed ${staleReferences.length} historical ATM cash transfer(s) before cutoff");
  }

  static bool _isDashenExactDuplicate(
    Map<String, dynamic> details,
    List<Transaction> existingTransactions,
  ) {
    final bankId = details['bankId'];
    final type = (details['type'] ?? '').toString().toUpperCase();
    final amount = details['amount'];
    if (bankId != _dashenBankId || amount is! num) {
      return false;
    }

    return hasExactAmountAndBalanceDuplicate(
      bankId: bankId,
      type: type,
      amount: amount.toDouble(),
      currentBalance: details['currentBalance']?.toString(),
      accountNumber: details['accountNumber']?.toString(),
      existingTransactions: existingTransactions,
    );
  }

  /// The payment that was saved from this very SMS.
  static Transaction? _findSmsSourceDuplicate(
    SmsReading reading,
    String body,
    List<Transaction> existingTransactions,
  ) {
    final own = reading.payment;
    if (own.sourceType != SmsTransactionSource.smsType) return null;
    final messageId = own.sourceMessageId?.trim() ?? '';
    final fingerprint = own.sourceFingerprint?.trim() ?? '';

    final sameWords = <Transaction>[];
    for (final transaction in existingTransactions) {
      if (transaction.sourceType != SmsTransactionSource.smsType) continue;
      final saved = transaction.sourceFingerprint?.trim() ?? '';
      final isSameText = fingerprint.isNotEmpty && saved == fingerprint;
      // Another phone gives the same id to another SMS.
      if (messageId.isNotEmpty &&
          transaction.sourceMessageId == messageId &&
          transaction.bankId == own.bankId &&
          (isSameText ||
              (saved.isEmpty &&
                  SmsTransactionSource.containsAmount(
                      body, transaction.amount)))) {
        return transaction;
      }
      if (isSameText) sameWords.add(transaction);
    }
    // A plain message about the rent has the same words every month.
    return closestInTime(reading, sameWords) ??
        (reading.canRepeat ? null : sameWords.firstOrNull);
  }

  static Future<void> _captureTransactionSourceSms({
    required String transactionReference,
    required String body,
    required String senderAddress,
    required DateTime? receivedAt,
    required int? messageId,
    bool onlyIfMissing = false,
  }) async {
    final reference = transactionReference.trim();
    if (reference.isEmpty || body.trim().isEmpty) return;
    final repository = TransactionSourceSmsRepository();
    try {
      if (onlyIfMissing &&
          await repository.getForTransaction(reference) != null) {
        return;
      }
      await repository.upsert(
        TransactionSourceSms(
          transactionReference: reference,
          body: body,
          senderAddress: senderAddress.trim(),
          receivedAt: receivedAt,
          messageId: messageId?.toString(),
        ),
      );
    } catch (error) {
      debugPrint(
        'debug: Could not retain a source SMS: ${error.runtimeType}',
      );
    }
  }

  static Future<void> _saveTurn = Future<void>.value();

  /// Runs [action] once all earlier ones are done. A bank's two SMS about one
  /// payment can arrive in the same moment, and the second has to find what
  /// the first one saved.
  static Future<T> _oneAtATime<T>(Future<T> Function() action) async {
    final previousTurn = _saveTurn;
    final currentTurn = Completer<void>();
    _saveTurn = currentTurn.future;
    try {
      await previousTurn;
      return await action();
    } finally {
      currentTurn.complete();
    }
  }

  /// The payment that came from this very SMS, when the text differs only by
  /// its spaces: a long one can lose a space when its parts are joined on
  /// arrival, and the copy in the inbox still has it.
  static Future<Transaction?> _findCopyWithLostSpace(
    SmsReading reading,
    List<Transaction> existingTransactions,
  ) async {
    final time = reading.time;
    if (time == null || reading.textKey == null) return null;
    final payment = reading.payment;
    final candidates = <String, Transaction>{
      for (final transaction in existingTransactions)
        if (_isSmsPaymentLike(payment, transaction) &&
            isSameSmsTime(DateTime.tryParse(transaction.time ?? ''), time))
          transaction.reference: transaction,
    };
    final texts = await TransactionSourceSmsRepository()
        .getForTransactionReferences(candidates.keys);
    for (final text in texts) {
      if (smsTextKey(text.body) == reading.textKey) {
        return candidates[text.transactionReference];
      }
    }
    return null;
  }

  static bool _isSmsPaymentLike(Transaction payment, Transaction saved) {
    return saved.sourceType == SmsTransactionSource.smsType &&
        saved.bankId == payment.bankId &&
        saved.type == payment.type &&
        saved.amountMinor == payment.amountMinor;
  }

  /// Gives a saved [payment] whose message was read once more to its account,
  /// see [_accountAfterReadingAgain].
  static Future<void> _assignAfterReadingAgain(
    Transaction payment,
    SmsReading reading, {
    required Account owner,
    required Bank bank,
    required List<Account> accounts,
  }) async {
    final number = await _accountAfterReadingAgain(
      payment,
      reading,
      owner: owner,
      bank: bank,
      accounts: accounts,
    );
    final changed = await TransactionRepository().updateTransactionOwnership(
      reference: payment.reference,
      ownerAccountNumber: number,
      ownerAssignmentSource: Transaction.automaticOwnerAssignment,
      sourceSubscriptionId: reading.payment.sourceSubscriptionId,
      sourceMessageId: reading.payment.sourceMessageId,
    );
    if (!changed) return;
    await _storeBalancesAfterChange(
      payment,
      payment.copyWith(ownerAccountNumber: number),
      bank: bank,
      accounts: accounts,
    );
  }

  /// The account of a saved [payment] whose message was read once more, now
  /// that it would go to [owner].
  ///
  /// It only moves when the message names its account. The default account is
  /// just a guess, and of two messages about one payment the other one may be
  /// the one that knows.
  static Future<String> _accountAfterReadingAgain(
    Transaction payment,
    SmsReading reading, {
    required Account owner,
    required Bank bank,
    required List<Account> accounts,
  }) async {
    final current = payment.ownerAccountNumber;
    final isRegistered = accounts.any(
      (account) =>
          account.bank == bank.id &&
          registeredAccountNumbersMatch(bank, current, account.accountNumber),
    );
    if (current == null || !isRegistered) return owner.accountNumber;
    if (!reading.namesAccount) return current;
    final joined =
        await JoinedSmsRepository().joinedReferences(<Transaction>[payment]);
    return joined.isEmpty ? owner.accountNumber : current;
  }

  /// Joins a message to the saved payment that it is the second SMS about:
  /// the payment gets what it lacks, and the message is remembered. Returns
  /// null when the message is a payment of its own.
  static Future<ParseResult?> _joinToSavedPayment(
    SmsReading reading, {
    required List<Transaction> existingTransactions,
    required Bank bank,
    required List<Account> accounts,
    required List<SmsPattern> patterns,
    required bool isAtmWithdrawal,
    required bool skipAutoCategorization,
    required void Function(Transaction payment) onPaymentChanged,
  }) async {
    final repository = JoinedSmsRepository();
    final rows = await repository.find(reading);
    if (!CustomPatternConstants.enabled) {
      // A second SMS already accounted for must not reappear as a payment.
      return rows.isEmpty
          ? null
          : const ParseResult(
              status: ParseStatus.duplicate, reason: 'Previously joined SMS');
    }

    Transaction? payment;
    SmsReading? own;
    if (rows.isNotEmpty) {
      // Its payment can be there without what this message says: it was
      // deleted, and came back from the inbox.
      payment = existingTransactions
          .where((transaction) =>
              rows.any((row) => belongsToJoinedSms(transaction, row)))
          .firstOrNull;
      if (payment == null) {
        return const ParseResult(
          status: ParseStatus.duplicate,
          reason: "Second SMS about a payment",
        );
      }
    } else {
      final match = await _findPairedPayment(
        reading,
        existingTransactions: existingTransactions,
        repository: repository,
        bank: bank,
        accounts: accounts,
        patterns: patterns,
      );
      if (match == null) return null;
      payment = match.payment;
      own = match.own;
    }

    final joined = withSecondSms(payment, reading, bank: bank, own: own);
    final reference = payment.reference;
    if (!sameSmsPayment(payment, joined) ||
        !rows.any((row) => row.transactionReference == reference)) {
      await repository.join(
        joined,
        joinedSmsFor(reading, joined),
        skipAutoCategorization: skipAutoCategorization,
      );
      await _storeBalancesAfterChange(
        payment,
        joined,
        bank: bank,
        accounts: accounts,
      );
      if (isAtmWithdrawal) {
        try {
          await _createCashTransactionForAtmWithdrawal(
            joined,
            existingTransactions,
          );
        } catch (e) {
          print("debug: Error creating cash transfer: ${e.runtimeType}");
        }
      }
      onPaymentChanged(joined);
    }
    return ParseResult(
      status: ParseStatus.duplicate,
      reason: "Second SMS about a payment",
      joinedTo: joined,
    );
  }

  static Future<SavedSmsPayment?> _findPairedPayment(
    SmsReading reading, {
    required List<Transaction> existingTransactions,
    required JoinedSmsRepository repository,
    required Bank bank,
    required List<Account> accounts,
    required List<SmsPattern> patterns,
  }) async {
    // Another bank's payment can have the same number: that's another payment.
    final sameNumber =
        await repository.paymentWithNumber(reading, existingTransactions);
    final candidates = sameNumber != null
        ? <Transaction>[sameNumber]
        : possiblePartners(existingTransactions, <SmsReading>[reading]);
    if (candidates.isEmpty) return null;

    // Neither may have a partner already, this message included.
    if (sameNumber == null && await repository.hadSecondSms(reading)) {
      return null;
    }
    final joined = await repository.joinedReferences(candidates);
    final payments = await repository.withOwnMessages(
      candidates.where((candidate) => !joined.contains(candidate.reference)),
      bank: bank,
      accounts: accounts,
      patterns: patterns,
    );
    return findPairedPayment(reading, payments, bank: bank);
  }

  static Future<void> _showTransactionNotificationUnlessSelfTransfer(
    Transaction transaction,
  ) async {
    final previousTurn = _transactionNotificationTurn;
    final currentTurn = Completer<void>();
    _transactionNotificationTurn = currentTurn.future;
    try {
      await previousTurn;
      await _showTransactionNotificationUnlessSelfTransferNow(transaction);
    } finally {
      currentTurn.complete();
    }
  }

  static Future<void> _showTransactionNotificationUnlessSelfTransferNow(
    Transaction transaction,
  ) async {
    try {
      final transactions =
          await TransactionRepository().notificationCandidates(transaction);
      final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
      final accounts = await AccountRepository().getAccounts();
      final categories = await CategoryRepository().getCategories();
      final suppressedTransactions =
          _selfTransferNotificationResolver.transactionsToSuppress(
        transaction: transaction,
        transactions: transactions,
        banks: banks,
        accounts: accounts,
        categories: categories,
      );

      if (suppressedTransactions.isNotEmpty) {
        final dismissedReferences = <String>{};
        for (final suppressedTransaction in suppressedTransactions) {
          if (!dismissedReferences.add(suppressedTransaction.reference)) {
            continue;
          }
          await NotificationService.instance.dismissTransactionNotification(
            suppressedTransaction,
            removeFromHistory: true,
          );
        }
        debugPrint(
          'debug: Transaction notification skipped — self transfer detected',
        );
        return;
      }
    } catch (error) {
      debugPrint(
        'debug: Could not check self-transfer notification: '
        '${error.runtimeType}',
      );
    }

    await NotificationService.instance.showTransactionNotification(
      transaction: transaction,
      bankId: transaction.bankId,
    );
  }

  // Static processing logic so it can be used by background handler too.
  static Future<Transaction?> processMessage(
    String messageBody,
    String senderAddress, {
    DateTime? messageDate,
    bool notifyUser = false,
    bool skipDashenExpenseDuplicates = true,
    bool skipAutoCategorization = false,
    bool allowRemoteBankFetch = true,
    bool allowRemotePatternFetch = false,
    int? sourceMessageId,
    int? sourceSubscriptionId,
  }) async {
    var effectiveBody = messageBody;
    var effectiveSender = senderAddress;
    var effectiveDate = messageDate;
    var effectiveMessageId = sourceMessageId;
    var effectiveSubscriptionId = sourceSubscriptionId;

    if (effectiveMessageId == null || effectiveSubscriptionId == null) {
      try {
        final bank = await getRelevantBank(
          senderAddress,
          allowRemoteFetch: allowRemoteBankFetch,
        );
        if (bank?.simBased == true) {
          final banks = await _bankConfigService.getBanks(
            allowRemoteFetch: allowRemoteBankFetch,
          );
          for (var attempt = 0;
              attempt < _canonicalInboxLookupAttempts;
              attempt++) {
            if (attempt > 0) {
              await Future<void>.delayed(_canonicalInboxLookupDelay);
            }
            final inboxMessage = await _findCanonicalInboxCopy(
              originalBody: messageBody,
              senderAddress: senderAddress,
              messageDate: messageDate,
              bank: bank!,
              banks: banks,
            );
            if (inboxMessage?.body == null || inboxMessage?.address == null) {
              continue;
            }
            effectiveBody = inboxMessage!.body!;
            effectiveSender = inboxMessage.address!;
            effectiveDate = inboxMessage.date == null
                ? messageDate
                : DateTime.fromMillisecondsSinceEpoch(inboxMessage.date!);
            effectiveMessageId = inboxMessage.id;
            effectiveSubscriptionId = inboxMessage.subscriptionId;
            break;
          }
        }
      } catch (error) {
        debugPrint(
          'debug: Could not enrich incoming SMS ownership: '
          '${error.runtimeType}',
        );
      }
    }

    final result = await _processMessageInternal(
      effectiveBody,
      effectiveSender,
      messageDate: effectiveDate,
      sourceMessageId: effectiveMessageId,
      sourceSubscriptionId: effectiveSubscriptionId,
      notifyUser: notifyUser,
      skipDashenExpenseDuplicates: skipDashenExpenseDuplicates,
      skipAutoCategorization: skipAutoCategorization,
      allowRemoteBankFetch: allowRemoteBankFetch,
      allowRemotePatternFetch: allowRemotePatternFetch,
      recordFailure: true,
    );
    final transaction = result.transaction;
    if (transaction != null) {
      await TransactionLocationCaptureService.instance
          .captureForTransaction(transaction);
    }
    return transaction;
  }

  static Future<ParseResult> retryFailedParse(
    String messageBody,
    String senderAddress, {
    DateTime? messageDate,
    bool skipDashenExpenseDuplicates = true,
    bool skipAutoCategorization = false,
    int? sourceMessageId,
    int? sourceSubscriptionId,
  }) async {
    return _processMessageInternal(
      messageBody,
      senderAddress,
      messageDate: messageDate,
      sourceMessageId: sourceMessageId,
      sourceSubscriptionId: sourceSubscriptionId,
      notifyUser: false,
      skipDashenExpenseDuplicates: skipDashenExpenseDuplicates,
      skipAutoCategorization: skipAutoCategorization,
      recordFailure: false,
    );
  }

  static Future<ParseResult> _processMessageInternal(
    String messageBody,
    String senderAddress, {
    DateTime? messageDate,
    bool notifyUser = false,
    bool skipDashenExpenseDuplicates = true,
    bool skipAutoCategorization = false,
    bool allowRemoteBankFetch = true,
    bool allowRemotePatternFetch = false,
    bool recordFailure = true,
    int? sourceMessageId,
    int? sourceSubscriptionId,
  }) async {
    final enabledBefore = CustomPatternConstants.enabled;
    if (enabledBefore != await CustomPatternConstants.load()) {
      invalidateBankCache();
    }
    // This message keeps the list of banks it was matched against: the
    // cached one can be dropped before the parser gets to it.
    final (bank, banks) = await _relevantBankAmong(
      senderAddress,
      allowRemoteFetch: allowRemoteBankFetch,
    );
    if (bank == null) {
      return const ParseResult(
        status: ParseStatus.noBank,
        reason: "No matching bank",
      );
    }

    if (bank.id == 6 &&
        SmsMessageClassifier.isTelebirrAtmAuthorization(messageBody)) {
      return const ParseResult(
        status: ParseStatus.duplicate,
        reason: 'Ignored Telebirr ATM authorization notice',
      );
    }
    if (bank.id == 6 &&
        SmsMessageClassifier.isTelebirrAirtimeReceipt(messageBody)) {
      return const ParseResult(
        status: ParseStatus.duplicate,
        reason: 'Ignored Telebirr airtime receipt acknowledgement',
      );
    }

    // Check if the user has a registered account for this bank
    final registeredAccounts = await AccountRepository().getAccounts();
    final hasRegisteredAccount =
        registeredAccounts.any((a) => a.bank == bank.id);
    if (!hasRegisteredAccount) {
      return const ParseResult(
        status: ParseStatus.unregisteredBank,
        reason: "No registered account for this bank",
      );
    }

    // 1. Load Patterns
    final SmsConfigService configService = SmsConfigService();
    final patterns = await configService.getPatterns(
        allowRemoteFetch: allowRemotePatternFetch);
    final relevantPatterns =
        patterns.where((p) => p.bankId == bank.id).toList();
    // 2. Parse
    final cleanedMessageBody = configService.cleanSmsText(messageBody);
    var details = await PatternParser.extractTransactionDetails(
      cleanedMessageBody,
      senderAddress,
      messageDate,
      relevantPatterns,
      banks: banks,
    );

    if (details == null && FallbackSmsParser.isEnabled) {
      details = await FallbackSmsParser.extractTransactionDetails(
        messageBody: cleanedMessageBody,
        senderAddress: senderAddress,
        messageDate: messageDate,
        bank: bank,
      );
    }

    if (details == null) {
      if (notifyUser && recordFailure) {
        try {
          final canonicalResult = await _retryCanonicalInboxCopy(
            originalBody: messageBody,
            senderAddress: senderAddress,
            messageDate: messageDate,
            bank: bank,
            skipDashenExpenseDuplicates: skipDashenExpenseDuplicates,
            skipAutoCategorization: skipAutoCategorization,
            allowRemoteBankFetch: allowRemoteBankFetch,
            allowRemotePatternFetch: allowRemotePatternFetch,
          );
          if (canonicalResult != null) {
            if (canonicalResult.status == ParseStatus.success &&
                canonicalResult.transaction != null) {
              await _showTransactionNotificationUnlessSelfTransfer(
                canonicalResult.transaction!,
              );
            }
            return canonicalResult;
          }
        } catch (e) {
          debugPrint(
            "debug: Canonical inbox retry failed: ${e.runtimeType}",
          );
        }
      }
      final bankHasBuiltInPatterns = relevantPatterns.any(
        (pattern) => !pattern.description
            .startsWith(CustomSmsPattern.descriptionPrefix),
      );
      // Not for kinds the user said aren't payments.
      if (recordFailure &&
          looksLikeUnreadPayment(
            messageBody,
            bankHasBuiltInPatterns: bankHasBuiltInPatterns,
          ) &&
          !await _isIgnoredKind(bank, senderAddress, messageBody)) {
        if (notifyUser &&
            CustomPatternConstants.enabled &&
            await _canAskAboutUnread()) {
          final reviewId =
              await FailedParseReviewService.instance.storeCandidate(
            bank: bank,
            address: senderAddress,
            body: messageBody,
            messageDate: messageDate,
          );
          final shown = await NotificationService.instance
              .showFailedParseReviewNotification(
            reviewId: reviewId,
            bankName: bank.shortName,
            messageBody: messageBody,
          );
          if (!shown) {
            await FailedParseReviewService.instance.discardCandidate(reviewId);
            await _recordFailedParse(
              address: senderAddress,
              body: messageBody,
              reason: FailedParse.noMatchingPatternReason,
              timestamp: messageDate,
              bankId: bank.id,
            );
          }
        } else {
          // Nobody can be asked: the question is switched off, or Android
          // doesn't show it. The list is then the only place that tells.
          await _recordFailedParse(
            address: senderAddress,
            body: messageBody,
            reason: FailedParse.noMatchingPatternReason,
            timestamp: messageDate,
            bankId: bank.id,
          );
        }
      }
      return const ParseResult(
        status: ParseStatus.noPattern,
        reason: FailedParse.noMatchingPatternReason,
      );
    }

    if (CustomPatternConstants.enabled &&
        await _isPutAway(bank, senderAddress, messageBody, details)) {
      return const ParseResult(
        status: ParseStatus.noPattern,
        reason: 'Not a payment',
      );
    }

    // Use message date if provided, otherwise use extracted time or current time
    if (messageDate != null && details['time'] == null) {
      details['time'] = messageDate.toIso8601String();
    } else if (messageDate != null && details['time'] != null) {
      // If pattern extracted a time but we have message date, prefer message date for historical accuracy
      details['time'] = messageDate.toIso8601String();
    }

    final parsedBankId = (details['bankId'] as num?)?.toInt() ?? bank.id;
    final ownershipBank = parsedBankId == bank.id
        ? bank
        : _bankById(
            await _bankConfigService.getBanks(
              allowRemoteFetch: allowRemoteBankFetch,
            ),
            parsedBankId,
          );
    Account? resolvedOwner;
    if (ownershipBank != null) {
      final bankAccounts = registeredAccounts
          .where((account) => account.bank == parsedBankId)
          .toList(growable: false);
      final greetingName = accountHolderNameFromGreeting(
        messageBody,
        bankAccounts,
      );
      resolvedOwner = resolveSmsOwnership(
        bank: ownershipBank,
        accounts: bankAccounts,
        messageBody: messageBody,
        parsedAccountNumber: details['accountNumber']?.toString(),
        sourceSubscriptionId: sourceSubscriptionId,
      );
      if (resolvedOwner != null) {
        details['ownerAccountNumber'] = resolvedOwner.accountNumber;
        details['ownerAssignmentSource'] = Transaction.automaticOwnerAssignment;
        if (sourceSubscriptionId != null && sourceSubscriptionId >= 0) {
          details['sourceSubscriptionId'] = sourceSubscriptionId;
          // Learn a SIM binding only from explicit owner context. Parsed wallet
          // numbers can describe the transfer counterparty.
          if (greetingName != null) {
            await AccountRepository().bindSmsSubscription(
              accountNumber: resolvedOwner.accountNumber,
              bank: parsedBankId,
              subscriptionId: sourceSubscriptionId,
            );
          }
        }
      }
    }
    final smsSource = SmsTransactionSource.fromParts(
      bankId: parsedBankId,
      messageId: sourceMessageId,
      senderAddress: senderAddress,
      body: messageBody,
      dateMillis: messageDate?.millisecondsSinceEpoch,
    );
    details.addAll(smsSource.toJson());
    details['reference'] = smsSource.scopeReference(
      bankId: parsedBankId,
      reference: details['reference']?.toString(),
      transactionType: details['type']?.toString(),
    );

    final paymentBank = ownershipBank ?? bank;
    final reading = SmsReading.fromDetails(
      details,
      body: messageBody,
      bank: paymentBank,
      accounts: registeredAccounts,
    );
    Transaction? changedTx;
    final result = await _oneAtATime(
      () => _saveOrJoin(
        reading,
        details: details!,
        messageBody: messageBody,
        senderAddress: senderAddress,
        messageDate: messageDate,
        sourceMessageId: sourceMessageId,
        bank: paymentBank,
        accounts: registeredAccounts,
        owner: resolvedOwner,
        patterns: relevantPatterns,
        skipDashenExpenseDuplicates: skipDashenExpenseDuplicates,
        skipAutoCategorization: skipAutoCategorization,
        recordFailure: recordFailure,
        onPaymentChanged: (payment) => changedTx = payment,
      ),
    );

    final savedTx = result.transaction;
    if (savedTx != null && notifyUser) {
      await _showTransactionNotificationUnlessSelfTransfer(savedTx);
    }
    final touchedTx = savedTx ?? changedTx;
    if (touchedTx == null) return result;

    if (touchedTx.type == 'DEBIT') {
      try {
        await BudgetAlertService().checkAndNotifyBudgetAlerts();
      } catch (e) {
        print(
          "debug: Error checking budget alerts after SMS transaction: "
          "${e.runtimeType}",
        );
      }
    }

    try {
      await WidgetService.refreshWidget();
    } catch (e) {
      print(
        "debug: Error refreshing widget after SMS transaction: "
        "${e.runtimeType}",
      );
    }
    // A new payment is announced by whoever asked for it. One that only got
    // more from its second SMS has nobody else to say so.
    if (savedTx == null) BackgroundRefreshSignalService.notifyDataChanged();

    return result;
  }

  /// Saves what a message says as a payment, unless Totals has that payment
  /// already.
  static Future<ParseResult> _saveOrJoin(
    SmsReading reading, {
    required Map<String, dynamic> details,
    required String messageBody,
    required String senderAddress,
    required DateTime? messageDate,
    required int? sourceMessageId,
    required Bank bank,
    required List<Account> accounts,
    required Account? owner,
    required List<SmsPattern> patterns,
    required bool skipDashenExpenseDuplicates,
    required bool skipAutoCategorization,
    required bool recordFailure,
    required void Function(Transaction payment) onPaymentChanged,
  }) async {
    // 3. Check duplicate transaction
    TransactionRepository txRepo = TransactionRepository();
    if (!recordFailure &&
        await SmsPaymentImporter.leftOutOnReplay(
          bank,
          SmsPayment(
              reading: reading,
              sms: InboxSms(
                id: sourceMessageId,
                address: senderAddress,
                body: messageBody,
                date: messageDate,
              )),
        )) {
      return const ParseResult(
          status: ParseStatus.duplicate, reason: 'Left out by user');
    }
    final isAtmWithdrawal = _isAtmWithdrawal(details, messageBody);
    final existingTx =
        await txRepo.smsCandidates(reading, atm: isAtmWithdrawal);

    final smsSourceDuplicate =
        _findSmsSourceDuplicate(reading, messageBody, existingTx) ??
            await _findCopyWithLostSpace(reading, existingTx);
    if (smsSourceDuplicate != null) {
      if (owner != null) {
        await _assignAfterReadingAgain(
          smsSourceDuplicate,
          reading,
          owner: owner,
          bank: bank,
          accounts: accounts,
        );
      }
      await _captureTransactionSourceSms(
        transactionReference: smsSourceDuplicate.reference,
        body: messageBody,
        senderAddress: senderAddress,
        receivedAt: messageDate,
        messageId: sourceMessageId,
      );
      return const ParseResult(
        status: ParseStatus.duplicate,
        reason: "Duplicate SMS source",
      );
    }

    final joined = await _joinToSavedPayment(
      reading,
      existingTransactions: existingTx,
      bank: bank,
      accounts: accounts,
      patterns: patterns,
      isAtmWithdrawal: isAtmWithdrawal,
      skipAutoCategorization: skipAutoCategorization,
      onPaymentChanged: onPaymentChanged,
    );
    if (joined != null) return joined;

    final newTx = paymentOfItsOwn(
      reading,
      (reference) =>
          existingTx.where((t) => t.reference == reference).firstOrNull,
    );
    final newRef = newTx.reference;
    // The number can also be one that only a second SMS showed.
    final existing =
        existingTx.where((t) => t.reference == newRef).firstOrNull ??
            await JoinedSmsRepository().paymentWithNumber(reading, existingTx);
    if (existing != null) {
      // A shared bank reference is not ownership evidence. Telebirr debit and
      // credit legs are scoped above; any remaining exact collision is the
      // same logical row and must never overwrite another SMS owner's fields.
      // Another bank's payment with the same number is not this one.
      final isSameBank = existing.bankId == bank.id;
      if (owner != null && isSameBank) {
        await _assignAfterReadingAgain(
          existing,
          reading,
          owner: owner,
          bank: bank,
          accounts: accounts,
        );
      }
      // Another SMS with the same number doesn't take the place of the
      // payment's own.
      if (isSameBank) {
        await _captureTransactionSourceSms(
          transactionReference: existing.reference,
          body: messageBody,
          senderAddress: senderAddress,
          receivedAt: messageDate,
          messageId: sourceMessageId,
          onlyIfMissing: true,
        );
      }
      if (isAtmWithdrawal && isSameBank) {
        try {
          await _createCashTransactionForAtmWithdrawal(existing, existingTx);
        } catch (e) {
          print("debug: Error reconciling cash transfer: ${e.runtimeType}");
        }
      }
      if (recordFailure) {
        await _recordFailedParse(
          address: senderAddress,
          body: messageBody,
          reason: "Duplicate transaction $newRef",
          timestamp: messageDate,
          bankId: bank.id,
        );
      }
      return ParseResult(
        status: ParseStatus.duplicate,
        reason: "Duplicate transaction $newRef",
      );
    }

    if (skipDashenExpenseDuplicates &&
        _isDashenExactDuplicate(details, existingTx)) {
      if (recordFailure) {
        await _recordFailedParse(
          address: senderAddress,
          body: messageBody,
          reason: "Duplicate Dashen transaction by amount and balance",
          timestamp: messageDate,
          bankId: bank.id,
        );
      }
      return const ParseResult(
        status: ParseStatus.duplicate,
        reason: "Duplicate Dashen transaction by amount and balance",
      );
    }

    // The account the payment shows on. When the bank greets its holder by
    // another name than the one in Totals, only the number says which it is.
    final account = owner ??
        resolveTransactionOwnership(
          transaction: newTx,
          bank: bank,
          accounts: accounts,
        );
    final savedTx = await txRepo.saveTransaction(
      newTx,
      skipAutoCategorization: skipAutoCategorization,
      bank: bank,
      accounts: accounts,
      balanceAccount: account,
      sourceSms: TransactionSourceSms(
        transactionReference: newTx.reference,
        body: messageBody,
        senderAddress: senderAddress.trim(),
        receivedAt: messageDate,
        messageId: sourceMessageId?.toString(),
      ),
    );
    if (savedTx == null) {
      return const ParseResult(
        status: ParseStatus.duplicate,
        reason: 'Saved in the meantime',
      );
    }

    if (isAtmWithdrawal) {
      try {
        await _createCashTransactionForAtmWithdrawal(savedTx, existingTx);
      } catch (e) {
        print("debug: Error creating cash transfer: ${e.runtimeType}");
      }
    }

    return ParseResult(
      status: ParseStatus.success,
      transaction: savedTx,
    );
  }
}
