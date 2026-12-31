import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/models/joined_sms.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/failed_parse_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/repositories/transaction_repository.dart';
import 'package:totals/repositories/transaction_source_sms_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_detection_service.dart';
import 'package:totals/services/older_answers.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/paired_sms.dart';
import 'package:totals/utils/sms_transaction_source.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_message_classifier.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

export 'package:totals/services/sms_inbox.dart' show InboxSms;

/// Whether [address] is somebody's own phone number, nine digits or more. A
/// bank writes from a name or a short number.
bool isPrivatePhoneNumber(String address) =>
    RegExp(r'^\+?\d{9,}$').hasMatch(address.replaceAll(RegExp(r'[\s()-]'), ''));

/// Whether [address] is a number, long or short, and not a name.
bool isNumberSender(String address) =>
    !RegExp(r'\p{L}', unicode: true).hasMatch(address);

/// Messages from one bank, or from one sender Totals doesn't know, to teach
/// patterns from.
class TeachSource {
  const TeachSource({
    required this.key,
    required this.bank,
    required this.address,
    required this.messages,
    required this.transactionLikeCount,
    required this.patternCount,
    bool? isLikelyBank,
  }) : isLikelyBank = isLikelyBank ?? bank != null;

  final String key;

  /// The bank the sender maps to, or null for a sender Totals doesn't know.
  final Bank? bank;

  /// Whether this is probably a bank: Totals knows it, it is named like one,
  /// or its payment messages show an account number with hidden digits. The
  /// others are shops, services and people, but a bank can be among them.
  ///
  /// Also when it never wrote about a payment: banks and "telebirr" send
  /// adverts and greetings to everyone.
  final bool isLikelyBank;

  /// The sender address seen most often.
  final String address;

  /// Most recent first. Fewer are kept when it isn't a likely bank.
  final List<InboxSms> messages;

  /// How many of its messages look like payments. Can be none.
  final int transactionLikeCount;

  /// Patterns (built-in and taught) for [bank].
  final int patternCount;

  bool get isKnownBank => bank != null;
  bool get isPrivateNumber => isPrivatePhoneNumber(address);
}

/// A bank with messages in the inbox that Totals can't read yet.
class TeachableBank {
  const TeachableBank({
    required this.bank,
    required this.address,
    required this.transactionCount,
    required this.guessed,
    this.source,
  });

  final Bank bank;

  /// The sender its messages come from.
  final String address;

  /// How many of its messages look like payments.
  final int transactionCount;

  /// Whether [bank] was worked out from the sender's name, for a sender
  /// Totals doesn't know yet.
  final bool guessed;

  /// Its messages, when the inbox was read this session. Otherwise
  /// [CustomPatternService.sourceFor] reads them when they're needed.
  final TeachSource? source;
}

/// What [buildTeachSources] sorts: the inbox, newest first, and what Totals
/// knows about banks.
class TeachSourcesInput {
  const TeachSourcesInput({
    required this.inbox,
    required this.banks,
    required this.patternCounts,
    required this.ignored,
    this.catalog = const <Bank>[],
    this.maxMessagesPerSource = 1500,
    this.maxMessagesPerOtherSource = 300,
  });

  final List<InboxSms> inbox;

  /// The banks whose senders Totals knows.
  final List<Bank> banks;

  /// Every bank Totals has heard of, to tell a bank by its name.
  final List<Bank> catalog;

  /// Patterns (built-in and taught) per bank id.
  final Map<int, int> patternCounts;

  /// Kinds of messages the user said aren't payments.
  final List<IgnoredSmsKind> ignored;
  final int maxMessagesPerSource;

  /// The limit for senders that aren't likely banks.
  final int maxMessagesPerOtherSource;
}

/// Sorts the inbox into banks and other senders: likely banks first, private
/// phone numbers last, and within those the most payment messages first.
///
/// Every sender is there, also one without a message that looks like a
/// payment, since a bank can write in a way Totals doesn't recognize. Only a
/// private phone number needs one. Each keeps its newest messages, up to the
/// limit, but counts all of them.
///
/// Top-level, so it can run off the main thread: an inbox has thousands of
/// messages and each one is checked.
List<TeachSource> buildTeachSources(TeachSourcesInput input) {
  final ignored = IgnoredSmsKinds(input.ignored);
  final bankByAddress = <String, Bank?>{};
  final builders = <String, _SourceBuilder>{};
  for (final sms in input.inbox) {
    if (SmsMessageClassifier.isVerification(sms.body)) continue;
    final normalized = normalizeBankSenderToken(sms.address);
    if (normalized.isEmpty) continue;
    final bank = bankByAddress.putIfAbsent(
      sms.address,
      () => _bankOfSender(sms.address, input.banks),
    );
    if (bank?.id == CashConstants.bankId) continue;
    final key = bank == null ? 'sender:$normalized' : 'bank:${bank.id}';
    builders
        .putIfAbsent(key, () => _SourceBuilder(key, bank))
        .add(sms, ignored, input.maxMessagesPerSource);
  }

  final sources = <TeachSource>[];
  for (final builder in builders.values) {
    final source = builder.build(input);
    if (!source.isLikelyBank &&
        source.isPrivateNumber &&
        source.transactionLikeCount == 0) {
      continue;
    }
    sources.add(source);
  }
  int place(TeachSource source) {
    if (source.isLikelyBank) return 0;
    return source.isPrivateNumber ? 2 : 1;
  }

  sources.sort((a, b) {
    final byPlace = place(a).compareTo(place(b));
    if (byPlace != 0) return byPlace;
    final byTransactions =
        b.transactionLikeCount.compareTo(a.transactionLikeCount);
    if (byTransactions != 0) return byTransactions;
    return b.messages.length.compareTo(a.messages.length);
  });
  return sources;
}

/// The bank Totals knows [address] as. Not for a private phone number that
/// has a bank's short number in it by chance: every number with 127 in it
/// would be Telebirr.
Bank? _bankOfSender(String address, List<Bank> banks) {
  final bank = findBestBankForSenderAddress(address, banks);
  if (bank == null || !isPrivatePhoneNumber(address)) return bank;
  final sender = normalizeBankSenderToken(address);
  return bank.codes.any((code) => normalizeBankSenderToken(code) == sender)
      ? bank
      : null;
}

/// What a save did.
class SavedPattern {
  const SavedPattern({
    required this.pattern,
    this.replaced = const <CustomSmsPattern>[],
  });

  /// The pattern just taught.
  final CustomSmsPattern pattern;

  /// The older ones it took the place of. They're gone.
  final List<CustomSmsPattern> replaced;
}

/// One message to ask the questions about, with what the question page needs
/// around it.
class TeachQuestion {
  const TeachQuestion({
    required this.source,
    required this.bank,
    required this.example,
    required this.siblings,
    required this.unreadElsewhere,
  });

  final TeachSource source;
  final Bank bank;
  final InboxSms example;

  /// The other messages of its type.
  final List<InboxSms> siblings;

  /// Messages of the bank's other types that nothing reads yet.
  final List<InboxSms> unreadElsewhere;
}

/// What the Add Account form starts with after teaching. Empty when the
/// messages don't tell.
class AccountPrefill {
  const AccountPrefill({
    this.accountNumber = '',
    this.holderName = '',
    this.greetedName,
    this.isTaught = false,
    this.showsNumber = false,
    this.hasAccount = false,
  });

  /// As the SMS shows it, often with stars: `1000****5678`. Never the number
  /// of an account that is there already.
  final String accountNumber;
  final String holderName;

  /// What the bank calls the user in that SMS, when payments go by that name:
  /// an account of someone called something else doesn't get them.
  final String? greetedName;

  /// Whether the user taught Totals this bank.
  final bool isTaught;

  /// Whether the messages show an account number, new or not.
  final bool showsNumber;

  /// Whether the bank has an account already.
  final bool hasAccount;
}

/// One kind of message from a source, e.g. every "debited" message.
class TeachGroup {
  const TeachGroup({
    required this.messages,
    required this.looksLikeTransaction,
  });

  /// Most recent first.
  final List<InboxSms> messages;
  final bool looksLikeTransaction;

  InboxSms get example => messages.first;
}

/// What a pattern read from one message.
class PatternMatchPreview {
  const PatternMatchPreview({
    required this.message,
    required this.amount,
    this.balance,
    this.account,
    this.counterparty,
    this.reference,
    this.fee,
    this.vat,
  });

  final InboxSms message;
  final double amount;
  final String? balance;
  final String? account;
  final String? counterparty;
  final String? reference;

  /// Service charge plus any other fee, as the parser stores it.
  final double? fee;
  final double? vat;
}

/// Reads the inbox for the teach flow and saves what the user teaches.
class CustomPatternService {
  CustomPatternService._();

  static final CustomPatternService instance = CustomPatternService._();

  static const Duration _sourcesMaxAge = Duration(minutes: 5);
  static const int _maxMessagesPerSource = 1500;

  /// Below this many messages, sorting the inbox is quick enough to do in
  /// place.
  static const int _inlineInboxLimit = 300;

  /// The Money tab's list of banks to teach is kept this long, like the
  /// list of banks Totals can read, so opening the tab doesn't read the
  /// whole inbox each time.
  static const Duration _teachableMaxAge = Duration(hours: 24);
  static const String _teachableCacheKey = 'teachable_banks_cache';

  final CustomSmsPatternRepository _repository = CustomSmsPatternRepository();
  final IgnoredSmsKindRepository _ignoredRepository =
      IgnoredSmsKindRepository();
  final SmsConfigService _smsConfigService = SmsConfigService();
  final BankConfigService _bankConfigService = BankConfigService();

  List<TeachSource>? _sources;
  DateTime? _sourcesLoadedAt;
  Future<List<TeachSource>>? _loadingSources;

  /// Goes up when what was taught or dismissed changes, so a read of the
  /// inbox that started before is sorted again.
  int _sourcesGeneration = 0;

  final ValueNotifier<int> _changes = ValueNotifier<int>(0);

  /// Tells when something was taught, removed, put away as not a payment, or
  /// asked about again: a list of what is left to teach is out of date.
  Listenable get changes => _changes;

  /// Whether [loadSources] answers from memory.
  bool get hasSources {
    final loadedAt = _sourcesLoadedAt;
    return _sources != null &&
        loadedAt != null &&
        DateTime.now().difference(loadedAt) < _sourcesMaxAge;
  }

  /// Banks and other senders in the inbox, see [buildTeachSources].
  Future<List<TeachSource>> loadSources({bool force = false}) {
    if (!CustomPatternConstants.enabled) return Future.value(const []);
    final cached = _sources;
    if (!force && cached != null && hasSources) return Future.value(cached);
    // One read of the inbox at a time, whoever asks.
    return _loadingSources ??=
        _scanSources().whenComplete(() => _loadingSources = null);
  }

  Future<List<TeachSource>> _scanSources() async {
    // Not kept: the sources hold what's needed of it.
    if (!await CustomPatternConstants.load()) return const [];
    final inbox = await SmsInbox.instance.all();
    while (true) {
      final generation = _sourcesGeneration;
      final sources = await _sortBySender(inbox);
      // Whoever asked after that change gets this read too.
      if (generation != _sourcesGeneration) continue;
      if (!CustomPatternConstants.enabled) return const [];
      _sources = sources;
      _sourcesLoadedAt = DateTime.now();
      return sources;
    }
  }

  /// [sources] sorted again by what Totals knows now. Quicker than reading
  /// the phone's inbox once more, so a list can follow what was just taught
  /// at once. [loadSources] has the last word: these are only the newest
  /// messages of each.
  Future<List<TeachSource>> sortAgain(List<TeachSource> sources) =>
      _sortBySender([
        for (final source in sources) ...source.messages,
      ]..sort((a, b) => (b.dateMillis ?? 0).compareTo(a.dateMillis ?? 0)));

  Future<List<TeachSource>> _sortBySender(List<InboxSms> inbox) async {
    final input = TeachSourcesInput(
      inbox: inbox,
      banks: await _bankConfigService.getBanks(allowRemoteFetch: false),
      catalog: await catalogBanks(),
      patternCounts: await _patternCountsByBank(),
      ignored: (await ignoredKinds()).kinds,
      maxMessagesPerSource: _maxMessagesPerSource,
    );
    // Thousands of messages, each one checked: off the main thread, so the
    // screen that asked keeps moving.
    return inbox.length > _inlineInboxLimit
        ? await compute(buildTeachSources, input)
        : buildTeachSources(input);
  }

  /// Banks the inbox has transaction messages from that Totals can't read
  /// yet and that have no account: known banks without patterns, and senders
  /// whose name is the name of a bank in the catalog.
  ///
  /// The list is remembered for a day, so the inbox is only read when
  /// nothing recent is known or when [force]d. Remembered banks come
  /// without their messages: see [sourceFor].
  Future<List<TeachableBank>> detectTeachableBanks({bool force = false}) async {
    if (!await CustomPatternConstants.load()) return const [];
    var found = force ? null : await _rememberedTeachable();
    if (found == null) {
      final sources = await loadSources(force: force);
      found = teachableFrom(sources, await catalogBanks());
      await _rememberTeachable(found);
    }

    // What changed since: an account was added, or the bank got patterns.
    final registered = {
      for (final account in await AccountRepository().getAccounts())
        account.bank,
    };
    final patternCounts = await _patternCountsByBank();
    return [
      for (final teachable in found)
        if (!registered.contains(teachable.bank.id) &&
            (teachable.guessed || (patternCounts[teachable.bank.id] ?? 0) == 0))
          teachable,
    ];
  }

  /// The banks among [sources] that could be taught, whether or not they
  /// have an account.
  @visibleForTesting
  static List<TeachableBank> teachableFrom(
    List<TeachSource> sources,
    List<Bank> catalog,
  ) {
    final seen = <int>{};
    final teachable = <TeachableBank>[];
    for (final source in sources) {
      if (source.transactionLikeCount == 0) continue;
      var bank = source.bank;
      final guessed = bank == null;
      if (bank != null) {
        if (source.patternCount > 0) continue;
      } else {
        if (source.transactionLikeCount < 2) continue;
        // Its card shows the bank's name and logo and doesn't ask, so a
        // name with a bank's name in it isn't enough.
        bank = namedBank(source.address, catalog);
        if (bank == null) continue;
      }
      if (!seen.add(bank.id)) continue;
      teachable.add(
        TeachableBank(
          bank: bank,
          address: source.address,
          transactionCount: source.transactionLikeCount,
          guessed: guessed,
          source: source,
        ),
      );
    }
    return teachable;
  }

  /// The messages of [teachable], reading the inbox when they aren't at
  /// hand. Null when they're no longer there.
  Future<TeachSource?> sourceFor(TeachableBank teachable) async {
    final known = teachable.source;
    if (known != null) return known;
    final key = teachable.guessed
        ? 'sender:${normalizeBankSenderToken(teachable.address)}'
        : 'bank:${teachable.bank.id}';
    for (final source in await loadSources()) {
      if (source.key == key) return source;
    }
    return null;
  }

  /// The banks to teach found by the last read of the inbox: this session's
  /// when it's recent, else the list kept on the phone. Null when neither
  /// is recent enough.
  Future<List<TeachableBank>?> _rememberedTeachable() async {
    final sources = _sources;
    final loadedAt = _sourcesLoadedAt;
    if (sources != null &&
        loadedAt != null &&
        DateTime.now().difference(loadedAt) < _teachableMaxAge) {
      return teachableFrom(sources, await catalogBanks());
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_teachableCacheKey);
      if (raw == null) return null;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final savedAt = DateTime.tryParse(decoded['at'] as String? ?? '');
      if (savedAt == null) return null;
      final age = DateTime.now().difference(savedAt);
      if (age.isNegative || age >= _teachableMaxAge) return null;

      final catalog = {
        for (final bank in await catalogBanks()) bank.id: bank,
      };
      return [
        for (final item
            in (decoded['banks'] as List).cast<Map<String, dynamic>>())
          if (catalog[item['bankId']] case final bank?)
            TeachableBank(
              bank: bank,
              address: item['address'] as String,
              transactionCount: item['count'] as int,
              guessed: item['guessed'] as bool,
            ),
      ];
    } catch (error) {
      debugPrint(
        'debug: Error reading the banks to teach: ${error.runtimeType}',
      );
      return null;
    }
  }

  Future<void> _rememberTeachable(List<TeachableBank> found) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _teachableCacheKey,
        jsonEncode({
          'at': DateTime.now().toIso8601String(),
          'banks': [
            for (final teachable in found)
              {
                'bankId': teachable.bank.id,
                'address': teachable.address,
                'count': teachable.transactionCount,
                'guessed': teachable.guessed,
              },
          ],
        }),
      );
    } catch (error) {
      debugPrint(
        'debug: Error saving the banks to teach: ${error.runtimeType}',
      );
    }
  }

  /// What was read from the inbox no longer holds: something was taught,
  /// removed or dismissed.
  Future<void> _forgetSources() async {
    _sources = null;
    _sourcesLoadedAt = null;
    _sourcesGeneration++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_teachableCacheKey);
    } catch (error) {
      debugPrint(
        'debug: Error clearing the banks to teach: ${error.runtimeType}',
      );
    }
  }

  /// The bank whose name, short name or code is the sender's name: `SIINQEE`,
  /// `Tsehay Bank`, `WegagenBank`. Whether "Bank" is written along with it
  /// makes no difference. Null for a name that only has a bank's name in it,
  /// like `Zemen Gebeya`: that can be anybody.
  static Bank? namedBank(String address, List<Bank> catalog) {
    String bare(String name) =>
        normalizeBankSenderToken(name).replaceFirst(RegExp(r'bank$'), '');
    final sender = bare(address);
    if (sender.isEmpty) return null;
    for (final bank in catalog) {
      for (final name in [bank.name, bank.shortName, ...bank.codes]) {
        if (bare(name) == sender) return bank;
      }
    }
    return null;
  }

  /// A bank the sender's name points to because the bank's whole name or
  /// code is in it, for a list to put first. Three letters only count as a
  /// word of their own (`BOA Bank`): "aba" is in "ABAY BANK" too, and that
  /// isn't Amhara Bank. So does a number.
  static Bank? suggestedBank(String address, List<Bank> catalog) {
    final sender = normalizeBankSenderToken(address);
    final words = {
      for (final word in address
          .replaceAllMapped(
            RegExp(r'([a-z])([A-Z])'),
            (match) => '${match[1]} ${match[2]}',
          )
          .split(RegExp(r'[^A-Za-z0-9]+')))
        word.toLowerCase(),
    };
    Bank? best;
    var bestLength = 0;
    for (final bank in catalog) {
      for (final name in [bank.name, bank.shortName, ...bank.codes]) {
        final token = normalizeBankSenderToken(name);
        if (token.length < 3 || token.length <= bestLength) continue;
        final isWord = token.length == 3 || int.tryParse(token) != null;
        if (isWord ? words.contains(token) : sender.contains(token)) {
          best = bank;
          bestLength = token.length;
        }
      }
    }
    return best;
  }

  /// The bank the newest payment [messages] of a sender name: "Thank you for
  /// using Dashen Super App". For a list to put first, when the sender's name
  /// says nothing.
  ///
  /// A bank names itself in nearly every message, and another bank only where
  /// the money went there. When two are named as often, it's the one named
  /// last: a bank signs at the end. And of two in the same words the longer
  /// one: "Oromia" ends where "Cooperative Bank of Oromia" does.
  static Bank? bankNamedIn(Iterable<InboxSms> messages, List<Bank> catalog) {
    final texts = [
      for (final sms in messages
          .where((sms) => SmsService.looksLikeTransactionMessage(sms.body))
          .take(30))
        sms.body,
    ];
    if (texts.isEmpty) return null;
    Bank? best;
    var bestCount = 0;
    var bestPlace = 0;
    var bestLength = 0;
    for (final bank in catalog) {
      final names = {
        for (final name in [bank.name, bank.shortName, ...bank.codes])
          if (RegExp(r'\p{L}.*\p{L}.*\p{L}', unicode: true).hasMatch(name))
            RegExp.escape(name.trim()).replaceAll(RegExp(r'\s+'), r'\s*'),
      };
      if (names.isEmpty) continue;
      final named = RegExp(
        // "Addis" is a bank, but "Addis Ababa" is where the others are.
        '(?<![\\p{L}\\d])(?:${names.join('|')})(?![\\p{L}\\d]|\\s+ababa)',
        caseSensitive: false,
        unicode: true,
      );
      var count = 0;
      var place = 0;
      var length = 0;
      for (final text in texts) {
        final last = named.allMatches(text).lastOrNull;
        if (last == null) continue;
        count++;
        place += last.end;
        length += last.end - last.start;
      }
      final isBetter = count != bestCount
          ? count > bestCount
          : place != bestPlace
              ? place > bestPlace
              : length > bestLength;
      if (isBetter) {
        best = bank;
        bestCount = count;
        bestPlace = place;
        bestLength = length;
      }
    }
    return bestCount * 5 >= texts.length * 4 ? best : null;
  }

  static final RegExp _towardYou = RegExp(
    r'\bto\s+your\s+(?:\w+\s+)?(?:account|wallet|a/c)\b',
    caseSensitive: false,
  );
  static final RegExp _awayFromYou = RegExp(
    r'\bfrom\s+your\s+(?:\w+\s+)?(?:account|wallet|a/c)\b',
    caseSensitive: false,
  );

  /// "to your account" or "from your account", when [body] has just one of
  /// them: it tells money in from money out whatever the verb ("ABEBE has
  /// transferred ETB 500.00 to your account").
  static RegExpMatch? directionPhrase(String body) {
    final toward = _towardYou.firstMatch(body);
    final away = _awayFromYou.firstMatch(body);
    if ((toward == null) == (away == null)) return null;
    return toward ?? away;
  }

  static final RegExp _creditWord = RegExp(
    r'\b(credited|received|deposited|refund(ed)?|reversed)\b',
    caseSensitive: false,
  );
  static final RegExp _debitWord = RegExp(
    r'\b(debited|sent|paid|transferred|transfered|withdrawn|withdrawal|purchased?)\b',
    caseSensitive: false,
  );

  /// The words of [body] that tell money in from money out: a
  /// [directionPhrase], or a verb when only one way has one. Null when
  /// nothing tells.
  static ({bool isCredit, RegExpMatch words})? directionWords(String body) {
    if (directionPhrase(body) case final phrase?) {
      final isCredit = phrase.group(0)!.toLowerCase().startsWith('to');
      return (isCredit: isCredit, words: phrase);
    }
    final credit = _creditWord.firstMatch(body);
    final debit = _debitWord.firstMatch(body);
    if ((credit == null) == (debit == null)) return null;
    return (isCredit: credit != null, words: (credit ?? debit)!);
  }

  /// Money in (true) or out (false) from the wording, or null when unclear.
  static bool? guessCredit(String body) => directionWords(body)?.isCredit;

  /// The name the bank greets the user with most often, for the Add Account
  /// sheet.
  static String? suggestHolderName(TeachSource source) {
    final counts = <String, int>{};
    final labels = <String, String>{};
    for (final sms in source.messages.take(300)) {
      final label = greetedName(sms.body);
      final key = canonicalAccountHolderName(label);
      if (label == null || key == null) continue;
      counts[key] = (counts[key] ?? 0) + 1;
      labels.putIfAbsent(key, () => label);
    }
    if (counts.isEmpty) return null;
    final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return labels[best.key];
  }

  /// The source a message from [address] belongs to. Falls back to a source
  /// holding just [body] when the message is no longer in the inbox.
  Future<TeachSource> sourceForMessage({
    required String address,
    required String body,
    DateTime? date,
  }) async {
    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    final bank = _bankOfSender(address, banks);
    final key = bank == null
        ? 'sender:${normalizeBankSenderToken(address)}'
        : 'bank:${bank.id}';

    List<TeachSource> sources;
    try {
      sources = await loadSources();
    } catch (_) {
      sources = const <TeachSource>[];
    }
    for (final source in sources) {
      if (source.key == key) return source;
    }

    final patternCounts = await _patternCountsByBank();
    return TeachSource(
      key: key,
      bank: bank,
      address: address,
      messages: [InboxSms(address: address, body: body, date: date)],
      transactionLikeCount: 1,
      patternCount: patternCounts[bank?.id] ?? 0,
    );
  }

  /// What it takes to ask the questions about one message of [bankId] again,
  /// e.g. the one a wrong payment came from. Null when Totals doesn't know
  /// the bank any more.
  Future<TeachQuestion?> questionAbout({
    required int bankId,
    required String address,
    required String body,
    DateTime? date,
  }) async {
    if (!CustomPatternConstants.enabled) return null;
    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    final bank = banks.where((bank) => bank.id == bankId).firstOrNull;
    if (bank == null) return null;
    final source = await sourceForMessage(
      address: address,
      body: body,
      date: date,
    );
    final groups = await groupMessages(source.messages);
    // The copy in the inbox has every space; this one can have lost some.
    bool isOwn(InboxSms sms) => SmsTransactionSource.isSameText(sms.body, body);
    final type = groups.where((group) => group.messages.any(isOwn)).firstOrNull;
    final ignored = await ignoredKinds();
    bool isPayment(InboxSms sms) =>
        ignored.match(
          scope: source.key,
          address: sms.address,
          body: sms.body,
        ) ==
        null;

    // Codes and adverts too: answers that read one of those would be wrong.
    final elsewhere = [
      for (final group in groups)
        if (group != type)
          for (final sms in group.messages)
            if (isPayment(sms)) sms,
    ];
    final read = await readable(
      await regexesForBank(bankId),
      [for (final sms in elsewhere) sms.body],
    );
    return TeachQuestion(
      source: source,
      bank: bank,
      example: type?.messages.firstWhere(isOwn) ??
          InboxSms(address: address, body: body.trim(), date: date),
      siblings: [
        for (final sms in type?.messages ?? const <InboxSms>[])
          if (!isOwn(sms) && isPayment(sms)) sms,
      ],
      unreadElsewhere: [
        for (var i = 0; i < elsewhere.length; i++)
          if (!read[i]) elsewhere[i],
      ],
    );
  }

  /// Whether a payment of [bankId] with the SMS [body] was read with the
  /// user's own answers: ones they gave last, or older ones those replaced.
  /// Not when Totals' own patterns read it. They are tried first, so no
  /// answer changes what they say.
  Future<bool> isReadByOwnAnswers({
    required int bankId,
    required String body,
  }) async {
    Future<bool> reads(Iterable<String> regexes) async =>
        (await readable([...regexes], [body])).single;
    if (await reads(await builtInRegexesForBank(bankId))) return false;
    final taught = await _repository.getPatterns(bankId: bankId);
    if (await reads(taught.map((pattern) => pattern.regex))) return true;
    final older = await OlderAnswers.of(bankId);
    return reads(older.map((pattern) => pattern.regex));
  }

  /// Whether the user has taught anything of [bankId], also when it's gone.
  Future<bool> hasOwnAnswers(int bankId) async =>
      (await _repository.getPatterns(bankId: bankId)).isNotEmpty ||
      (await OlderAnswers.of(bankId)).isNotEmpty;

  /// The second SMS about a payment as it is on the phone: Totals only
  /// remembers which one it was. Null when it isn't there any more.
  ///
  /// Its sender may not be the bank's by now, when what was taught from it is
  /// deleted. Then all messages are looked through.
  Future<InboxSms?> findOnPhone(JoinedSms joined) async {
    if (!CustomPatternConstants.enabled) return null;
    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    final bank = banks.where((bank) => bank.id == joined.bankId).firstOrNull;
    if (bank == null) return null;
    final at = joined.receivedAt;
    final messages = await SmsInbox.instance.ofBank(
      bank,
      allBanks: banks,
      // When it arrived can be later than what the phone wrote down.
      since: at?.subtract(const Duration(days: 2)),
    );
    Duration apart(InboxSms sms) => at == null || sms.date == null
        ? Duration.zero
        : sms.date!.difference(at).abs();
    InboxSms? among(List<InboxSms> messages) {
      // The bank can send the same words again.
      final same = [
        for (final sms in messages)
          if (isSameSmsTime(sms.date, at) &&
              smsTextKey(sms.body) == joined.textKey)
            sms,
      ]..sort((a, b) => apart(a).compareTo(apart(b)));
      return same.firstOrNull;
    }

    return among(messages) ?? among(await SmsInbox.instance.all());
  }

  /// Which of [addresses] are senders of [bankId], by the banks as they are
  /// now: one can have come or gone since a page was opened.
  Future<Set<String>> sendersOf(int bankId, Iterable<String> addresses) async {
    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    return {
      for (final address in addresses.toSet())
        if (_bankOfSender(address, banks)?.id == bankId) address,
    };
  }

  /// The user says [example] of [bankId] isn't a payment, though their answers
  /// read it: messages like it aren't added or asked about again. Payments that
  /// are there already stay.
  ///
  /// The answers go when they were given about such a message. Others only read
  /// it too, and go on reading the real payments they are about.
  Future<void> stopReading({
    required int bankId,
    required TeachSource source,
    required InboxSms example,
  }) async {
    int away(InboxSms sms) =>
        ((sms.dateMillis ?? 0) - (example.dateMillis ?? 0)).abs();
    final others = [...source.messages]
      ..sort((a, b) => away(a).compareTo(away(b)));
    for (final pattern in await _repository.getPatterns(bankId: bankId)) {
      if (IgnoredSmsKinds.isAbout(
        pattern,
        example.body,
        others: others.map((sms) => sms.body),
      )) {
        await deletePattern(pattern);
      }
    }
    await ignoreKind(source: source, example: example);
  }

  /// Sorts [messages] into kinds, transaction-like kinds first.
  Future<List<TeachGroup>> groupMessages(List<InboxSms> messages) async {
    final limited = messages.take(_maxMessagesPerSource).toList();
    final bodies = [for (final sms in limited) sms.body];
    final indexGroups = bodies.length > 150
        ? await compute(groupSmsBodies, bodies)
        : groupSmsBodies(bodies);

    final groups = [
      for (final indices in indexGroups)
        TeachGroup(
          messages: [for (final index in indices) limited[index]],
          looksLikeTransaction: SmsService.looksLikeTransactionMessage(
              limited[indices.first].body),
        ),
    ];
    // Stable: keeps the largest-first order within each half.
    final transactions = groups.where((g) => g.looksLikeTransaction);
    final others = groups.where((g) => !g.looksLikeTransaction);
    return [...transactions, ...others];
  }

  /// Regexes of every pattern (built-in and taught) for [bankId], in the
  /// order the parser tries them.
  Future<List<String>> regexesForBank(int bankId) async {
    final patterns =
        await _smsConfigService.getPatterns(allowRemoteFetch: false);
    return [
      for (final pattern in patterns)
        if (pattern.bankId == bankId) pattern.regex,
    ];
  }

  /// [regexesForBank], but only of the patterns that come with Totals. They
  /// are tried first, so teaching a message one of them reads changes
  /// nothing.
  Future<List<String>> builtInRegexesForBank(int bankId) async {
    final patterns =
        await _smsConfigService.getPatterns(allowRemoteFetch: false);
    return [
      for (final pattern in patterns)
        if (pattern.bankId == bankId &&
            !pattern.description.startsWith(CustomSmsPattern.descriptionPrefix))
          pattern.regex,
    ];
  }

  /// Which of [bodies] at least one of [regexes] reads.
  Future<List<bool>> readable(List<String> regexes, List<String> bodies) {
    if (regexes.isEmpty || bodies.isEmpty) {
      return Future.value(List<bool>.filled(bodies.length, false));
    }
    final input = _ReadableInput(regexes, bodies);
    return bodies.length * regexes.length > 2000
        ? compute(_readableBodies, input)
        : Future.value(_readableBodies(input));
  }

  /// What [regex] reads from [sms], the way `PatternParser` would, or null.
  static PatternMatchPreview? preview(RegExp regex, InboxSms sms) {
    final match = regex.firstMatch(sms.body.trim());
    if (match == null) return null;
    String? group(String name) {
      if (!match.groupNames.contains(name)) return null;
      final value = match.namedGroup(name)?.trim();
      return value == null || value.isEmpty ? null : value;
    }

    final amount = _readAmount(group('amount'));
    if (amount == null) return null;
    final serviceCharge = _readAmount(group('serviceCharge'));
    final extraFee = _readAmount(group('extraFee'));
    final fee = serviceCharge == null && extraFee == null
        ? null
        : (serviceCharge ?? 0) + (extraFee ?? 0);
    return PatternMatchPreview(
      message: sms,
      amount: amount,
      balance: group('balance'),
      account: group('account'),
      counterparty: group('receiver') ?? group('sender'),
      reference: group('reference'),
      fee: fee,
      vat: _readAmount(group('vat')),
    );
  }

  Future<List<Bank>> catalogBanks() async {
    final byId = <int, Bank>{
      for (final bank in AllBanksFromAssets.getAllBanks()) bank.id: bank,
    };
    for (final bank
        in await _bankConfigService.getBanks(allowRemoteFetch: false)) {
      byId.putIfAbsent(bank.id, () => bank);
    }
    byId.remove(CashConstants.bankId);
    final banks = byId.values.toList()
      ..sort(
        (a, b) =>
            a.shortName.toLowerCase().compareTo(b.shortName.toLowerCase()),
      );
    return banks;
  }

  Future<Bank> newCustomBank({
    required String name,
    required String address,
  }) async {
    final trimmed = name.trim().isEmpty ? address : name.trim();
    return Bank(
      id: await _repository.nextCustomBankId(),
      name: trimmed,
      shortName: trimmed.length > 14 ? trimmed.substring(0, 14) : trimmed,
      codes: [address],
      image: CustomPatternConstants.customBankImage,
      simBased: false,
    );
  }

  /// Saves a pattern taught from [exampleBody], one of the [typeMessages] on
  /// screen. When the sender isn't mapped to [bank] yet, it is added to it.
  ///
  /// The new answers win: an older pattern that reads this message is
  /// replaced or tried after the new one, see [_placeOlder].
  Future<SavedPattern> savePattern({
    required TeachSource source,
    required Bank bank,
    required SmsTemplateBuildResult result,
    required bool isCredit,
    required String exampleBody,
    List<InboxSms> typeMessages = const <InboxSms>[],
  }) {
    // One at a time: a save has to find what the one before it put there.
    final saving = _lastSave.then(
      (_) => _savePattern(
        source,
        bank,
        result,
        isCredit,
        exampleBody,
        typeMessages,
      ),
    );
    _lastSave = saving.then<void>((_) {}, onError: (_) {});
    return saving;
  }

  Future<void> _lastSave = Future<void>.value();

  Future<SavedPattern> _savePattern(
    TeachSource source,
    Bank bank,
    SmsTemplateBuildResult result,
    bool isCredit,
    String exampleBody,
    List<InboxSms> typeMessages,
  ) async {
    if (!await CustomPatternConstants.load()) {
      throw StateError('Teaching paused');
    }
    final account = result.values[SmsTemplateField.account];
    // A bank can write from more than one name.
    final sender = [...typeMessages, ...source.messages]
            .where(
                (sms) => SmsTransactionSource.isSameText(sms.body, exampleBody))
            .firstOrNull
            ?.address ??
        source.address;
    // Also when the page was opened for one of the bank's own senders: "Stop"
    // can have taken it off the bank since.
    final addresses = {
      source.address,
      sender,
      for (final sms in source.messages) sms.address,
    };
    final linked = await sendersOf(bank.id, addresses);
    final isNewSender = source.bank?.id != bank.id;
    Bank? bankWithSender;
    if (!linked.contains(sender) || isNewSender) {
      final visibleDigits = account == null
          ? null
          : RegExp(r'(\d+)$').firstMatch(account)?.group(1)?.length;
      final masked = account != null && RegExp(r'[*xX#]').hasMatch(account);
      bankWithSender = Bank(
        id: bank.id,
        name: bank.name,
        shortName: bank.shortName,
        // Every way the sender writes its name, the usual one first.
        codes: isNewSender
            ? addresses.toList()
            : addresses.difference(linked).toList(),
        image: bank.image,
        maskPattern: masked ? visibleDigits : bank.maskPattern,
        uniformMasking: account == null ? bank.uniformMasking : masked,
        simBased: bank.simBased ?? false,
        colors: bank.colors,
      );
    }

    CustomSmsPattern taughtAt(DateTime at) => CustomSmsPattern(
          bankId: bank.id,
          senderId: sender,
          regex: result.regex,
          type: isCredit ? 'CREDIT' : 'DEBIT',
          skeleton: result.skeleton,
          hasAccount: account != null,
          exampleBody: exampleBody,
          createdAt: at,
        );
    final older = await _placeOlder(
      taughtAt(DateTime.now()),
      source,
      bank,
      typeMessages,
    );
    // Corrected answers count from the first ones on: what the user stopped
    // since then stays away.
    final pattern = taughtAt(older.since ?? DateTime.now());
    await _rememberOldPayments(
      pattern,
      replaced: older.replaced,
      newSender: isNewSender ? normalizeBankSenderToken(source.address) : null,
    );
    final saved = await _repository.saveTaughtPattern(
      pattern,
      bank: bankWithSender,
      replaced: older.replaced,
      behind: older.behind,
    );
    for (final kind in (await ignoredKinds()).takenBackBy(saved)) {
      await forgetIgnoredKind(kind);
    }
    await _afterChange();
    return SavedPattern(pattern: saved, replaced: older.replaced);
  }

  /// Old payments of what is being taught are still to come in, which is up
  /// to `TaughtHistoryService`. Written down before the save itself, so that
  /// closing the app at any moment loses nothing.
  Future<void> _rememberOldPayments(
    CustomSmsPattern pattern, {
    required List<CustomSmsPattern> replaced,
    required String? newSender,
  }) async {
    try {
      // What is taught is shared by all profiles on the phone. Those of
      // another one come in when that one is in use.
      final accounts = await AccountRepository().numbersAt(pattern.bankId);
      if (accounts.isEmpty) return;
      await OlderAnswers.keep(replaced);
      for (final profileId in {for (final own in accounts) own.profileId}) {
        await UnfinishedImports.addTaught(
          pattern.bankId,
          saved: [pattern],
          newSender: newSender,
          profileId: profileId,
        );
      }
    } catch (error) {
      // What is taught gets saved, and that's what counts.
      debugPrint('debug: Old payments not noted: ${error.runtimeType}');
    }
  }

  /// What becomes of the bank's older patterns that read the message
  /// [pattern] was just taught from. The first pattern that reads a message
  /// wins, so left where they are they would go on reading it the old way.
  ///
  /// - One that was taught from this same type and says something else about
  ///   the message was wrong: it goes.
  /// - One whose messages the new pattern reads too, every one of them, has
  ///   nothing left to do: it goes.
  /// - Any other has messages of its own. It stays, behind the new one, see
  ///   [_behind].
  ///
  /// Patterns that don't read the message go on reading what they read. Simply
  /// trying the newest first, or dropping all that read the message, would
  /// break payments that are read right.
  ///
  /// Also says since when Totals has answers from this type that read the
  /// message, or null when these are the first.
  Future<
      ({
        List<CustomSmsPattern> replaced,
        List<CustomSmsPattern> behind,
        DateTime? since,
      })> _placeOlder(
    CustomSmsPattern pattern,
    TeachSource source,
    Bank bank,
    List<InboxSms> typeMessages,
  ) async {
    String squeezed(String body) => body.replaceAll(RegExp(r'\s+'), '');
    final type = {for (final sms in typeMessages) squeezed(sms.body)};
    final replaced = <CustomSmsPattern>[];
    final kept = <CustomSmsPattern>[];
    final readers = <CustomSmsPattern>{};
    var bodies = const <String>{};
    DateTime? since;
    final now = _partsRead(pattern, pattern.exampleBody);
    for (final older in await _repository.getPatterns(bankId: bank.id)) {
      final before = _partsRead(older, pattern.exampleBody);
      if (before == null || now == null) {
        kept.add(older);
        continue;
      }
      final isSameType = type.contains(squeezed(older.exampleBody));
      if (isSameType && (since?.isAfter(older.createdAt) ?? true)) {
        since = older.createdAt;
      }
      if (isSameType && _contradicts(before, now)) {
        replaced.add(older);
        continue;
      }
      if (bodies.isEmpty) bodies = await _bodiesOf(source, bank);
      if (await _readsAllOf(older, pattern, {...bodies, older.exampleBody})) {
        replaced.add(older);
      } else {
        kept.add(older);
        readers.add(older);
      }
    }
    return (
      replaced: replaced,
      behind: await _behind(pattern, kept, readers, bodies),
      since: since,
    );
  }

  /// Which of the older patterns that are [kept] come after the new one: the
  /// first of the [readers] of its message, and all that came after that one.
  /// Moved by itself, it would lose messages to those.
  ///
  /// Except a pattern that would lose messages of its own to the new one. The
  /// new answers aren't about its type, so it stays in front.
  Future<List<CustomSmsPattern>> _behind(
    CustomSmsPattern pattern,
    List<CustomSmsPattern> kept,
    Set<CustomSmsPattern> readers,
    Set<String> bodies,
  ) async {
    final after = kept.skipWhile((older) => !readers.contains(older)).toList();
    if (after.every(readers.contains)) return after;
    final inFront = <CustomSmsPattern>{};
    // What the new one reads goes to the first of these that reads it now.
    var left = await _readBy(pattern, bodies);
    for (final older in kept) {
      final its = (await _readBy(older, left)).toSet();
      if (its.isNotEmpty && !readers.contains(older)) inFront.add(older);
      left = left.where((body) => !its.contains(body)).toList();
    }
    return [
      for (final older in after)
        if (!inFront.contains(older)) older,
    ];
  }

  /// Which of [bodies] a pattern reads.
  Future<List<String>> _readBy(
    CustomSmsPattern pattern,
    Iterable<String> bodies,
  ) async {
    final all = bodies.toList();
    final read = await readable([pattern.regex], all);
    return [
      for (var i = 0; i < all.length; i++)
        if (read[i]) all[i],
    ];
  }

  /// Whether [newer] reads every message in [bodies] that [older] reads.
  Future<bool> _readsAllOf(
    CustomSmsPattern older,
    CustomSmsPattern newer,
    Set<String> bodies,
  ) async {
    final its = await _readBy(older, bodies);
    return (await readable([newer.regex], its)).every((isRead) => isRead);
  }

  /// The bank's messages. [source] has them, except when its sender is new
  /// to the bank: then the bank's other senders have messages as well.
  Future<Set<String>> _bodiesOf(TeachSource source, Bank bank) async {
    final bodies = {for (final sms in source.messages) sms.body};
    if (source.bank?.id == bank.id) return bodies;
    try {
      final others = await SmsInbox.instance.ofBank(
        bank,
        allBanks: await _bankConfigService.getBanks(allowRemoteFetch: false),
      );
      bodies.addAll([for (final sms in others) sms.body]);
    } catch (_) {
      // Each older pattern's own message is looked at in any case.
    }
    return bodies;
  }

  /// What [pattern] reads in [body], part by part, in a form that can be
  /// compared. Null when it doesn't read it.
  static Map<String, Object>? _partsRead(
    CustomSmsPattern pattern,
    String body,
  ) {
    const amounts = {'amount', 'balance', 'serviceCharge', 'extraFee', 'vat'};
    final RegExpMatch? match;
    try {
      match = SmsTemplateBuilder.compile(pattern.regex).firstMatch(body.trim());
    } on FormatException {
      return null;
    }
    if (match == null) return null;
    final parts = <String, Object>{'type': pattern.type};
    for (final group in match.groupNames) {
      final value = match.namedGroup(group)?.trim() ?? '';
      if (value.isEmpty) continue;
      if (amounts.contains(group)) {
        if (_readAmount(value) case final amount?) parts[group] = amount;
      } else if (group == 'sender' || group == 'receiver') {
        parts['name'] = value.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      } else {
        parts[group] = value.toLowerCase();
      }
    }
    return parts.containsKey('amount') ? parts : null;
  }

  /// Whether [before] says something [now] doesn't: another amount, the
  /// other direction, a name where there is none. A part it only left out
  /// doesn't make it wrong.
  static bool _contradicts(
    Map<String, Object> before,
    Map<String, Object> now,
  ) =>
      before.entries.any((part) => now[part.key] != part.value);

  /// The account number and the holder's name for the Add Account form, both
  /// from the same SMS: the newest one the bank was taught from that shows a
  /// number the user has no account for yet. When it greets nobody by name,
  /// the name of the user's other accounts.
  Future<AccountPrefill> accountPrefill(int bankId) async {
    if (!CustomPatternConstants.enabled) return const AccountPrefill();
    final patterns = [...await _repository.getPatterns(bankId: bankId)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final bank = BankConfigService.bankOrPlaceholder(bankId);
    final own = [
      for (final account in await AccountRepository().getAccounts())
        if (account.bank == bankId) account.accountNumber,
    ];
    // Another profile's account isn't new either: added here, it would be
    // gone there.
    final added = [
      ...own,
      for (final account in await AccountRepository().numbersAt(bankId))
        account.number,
    ];

    final regexes = {
      for (final pattern in patterns)
        pattern: SmsTemplateBuilder.compile(pattern.regex),
    };
    var showsNumber = false;
    (String, String)? newNumber(CustomSmsPattern pattern, String body) {
      final number = preview(
            regexes[pattern]!,
            InboxSms(address: pattern.senderId, body: body),
          )?.account ??
          '';
      if (number.isEmpty) return null;
      showsNumber = true;
      final isAdded =
          added.any((account) => isSameAccount(bank, account, number));
      return isAdded ? null : (number, body);
    }

    (String, String)? found;
    for (final pattern in patterns) {
      found = newNumber(pattern, pattern.exampleBody);
      if (found != null) break;
    }
    if (found == null && own.isNotEmpty) {
      // The user's second account at the bank: its payments are in Totals.
      for (final body in await _ofOtherAccounts(bank, own, patterns)) {
        for (final pattern in patterns) {
          found ??= newNumber(pattern, body);
        }
        if (found != null) break;
      }
    }
    final body =
        found?.$2 ?? (patterns.isEmpty ? '' : patterns.first.exampleBody);
    var name = greetedName(body);
    // "Dear Telebirr, …" greets nobody either.
    if (name != null && namedBank(name, [bank]) != null) name = null;
    return AccountPrefill(
      accountNumber: found?.$1 ?? '',
      holderName: name ?? await _usualHolderName(),
      greetedName:
          name != null && hasUnmatchedSpecificAccountGreeting(body, const [])
              ? name
              : null,
      isTaught: patterns.isNotEmpty,
      showsNumber: showsNumber,
      hasAccount: own.isNotEmpty,
    );
  }

  /// The account number that was tapped in the message [pattern] was taught
  /// from, as that message shows it.
  static String? _taughtAccountNumber(CustomSmsPattern pattern) => preview(
        SmsTemplateBuilder.compile(pattern.regex),
        InboxSms(address: pattern.senderId, body: pattern.exampleBody),
      )?.account;

  /// The numbers of the user's accounts at [bankId], in any profile.
  Future<List<String>> accountNumbers(int bankId) async {
    try {
      return [
        for (final account in await AccountRepository().numbersAt(bankId))
          account.number,
      ];
    } catch (_) {
      return const <String>[];
    }
  }

  /// The account numbers the user has tapped in messages of [bankId] so far.
  Future<Set<String>> taughtAccountNumbers(int bankId) async {
    try {
      final patterns = await _repository.getPatterns(bankId: bankId);
      return patterns.map(_taughtAccountNumber).nonNulls.toSet();
    } catch (_) {
      return const <String>{};
    }
  }

  /// The SMS of the bank's newest payments whose number fits none of the
  /// user's [own] accounts.
  Future<List<String>> _ofOtherAccounts(
    Bank bank,
    List<String> own,
    List<CustomSmsPattern> patterns,
  ) async {
    if (patterns.isEmpty) return const [];
    final references = [
      for (final payment in await TransactionRepository().getTransactions())
        if (payment.bankId == bank.id &&
            (payment.accountNumber?.trim().isNotEmpty ?? false) &&
            !own.any((account) =>
                accountNumbersMatch(bank, account, payment.accountNumber)))
          payment.reference,
    ].take(50).toList();
    final bodies = {
      for (final message in await TransactionSourceSmsRepository()
          .getForTransactionReferences(references))
        message.transactionReference: message.body,
    };
    return [
      for (final reference in references)
        if (bodies[reference] case final body?) body,
    ];
  }

  static final RegExp _greeting = RegExp(
    r'^\s*(?:dear|hi|hello|ውድ)\s+([^\r\n]+)',
    caseSensitive: false,
  );
  static final RegExp _title =
      RegExp(r'^(?:mr|mrs|ms|miss|dr)\b\.?\s*', caseSensitive: false);

  /// Words that aren't part of a name, but of the sentence right after it.
  static final RegExp _afterName = RegExp(
    r'\d|^(?:you|your|we|this|the|etb|birr)$',
    caseSensitive: false,
  );

  /// "Dear Customer", and also "Dear Telebirr user" and "Dear Awash Bank
  /// Customer".
  static final RegExp _nobodyByName = RegExp(
    r'\b(?:customer|user|client|member|subscriber|holder|merchant|agent)s?\b'
    r'|\b(?:sir|madam|bank)\b'
    r'|ደንበኛ',
    caseSensitive: false,
  );

  /// The name a message greets: "Abebe" in "Dear Abebe, you have…" and
  /// "አበበ" in "ውድ አበበ፣". Null for "Dear Customer" and without a greeting.
  static String? greetedName(String body) {
    final rest = _greeting.firstMatch(body)?.group(1);
    if (rest == null) return null;

    // Up to the comma or the end of the line. Some banks go straight on
    // ("Dear Abebe your Account 1000…"): then the capitals show how far the
    // name goes, and without them it's only sure of its first word.
    final greeting = rest
        .replaceFirst(_title, '')
        .split(RegExp('[,;:!.፣፤፥፦።]'))
        .first
        .trim()
        .split(RegExp(r'\s+'));
    final words =
        greeting.takeWhile((word) => !_afterName.hasMatch(word)).toList();
    if (words.isEmpty || _nobodyByName.hasMatch(words.join(' '))) return null;
    final hasCapital = RegExp('^[A-Z]').hasMatch(words.first);
    final name = words
        .takeWhile((word) => !(hasCapital && RegExp('^[a-z]').hasMatch(word)))
        .toList();
    final isWhole =
        name.length <= 4 && (hasCapital || name.length == greeting.length);
    final greeted = isWhole ? name.join(' ') : name.first;
    return greeted.length < 2 ? null : greeted;
  }

  /// The name on most of the user's accounts, or an empty one.
  Future<String> _usualHolderName() async {
    final names = <String, List<String>>{};
    for (final account in await AccountRepository().getAccounts()) {
      if (account.bank == CashConstants.bankId) continue;
      final name = account.accountHolderName.trim();
      final key = canonicalAccountHolderName(name);
      if (key != null) names.putIfAbsent(key, () => []).add(name);
    }
    if (names.isEmpty) return '';
    return names.values.reduce((a, b) => b.length > a.length ? b : a).first;
  }

  Future<List<CustomSmsPattern>> customPatterns() => _repository.getPatterns();

  /// What the user taught for [bankId] so far, so "Show me" can point at the
  /// same parts of the bank's other kinds of messages.
  Future<SmsHintCues> hintCues(int bankId) async {
    try {
      final patterns = await _repository.getPatterns(bankId: bankId);
      return SmsHintCues.learn([
        for (final pattern in patterns)
          TaughtExample(
            body: pattern.exampleBody,
            regex: pattern.regex,
            isCredit: pattern.isCredit,
          ),
      ]);
    } catch (_) {
      return SmsHintCues.none;
    }
  }

  Future<List<Bank>> customBanks() => _repository.getBanks();

  /// Deletes a pattern, and what was only there for it: a bank the user added
  /// once nothing uses it, and the sender's place at a bank.
  Future<void> deletePattern(CustomSmsPattern pattern) async {
    final id = pattern.id;
    if (id == null) return;
    // In any profile: what was taught is shared by all of them.
    final hasAccount =
        (await AccountRepository().numbersAt(pattern.bankId)).isNotEmpty;
    // The payments it read stay, for a later round to put right.
    if (hasAccount) await OlderAnswers.keep([pattern]);
    await _repository.deletePattern(id);

    final left = await _repository.getPatterns(bankId: pattern.bankId);
    if (left.isEmpty && !hasAccount) {
      await _repository.deleteBank(pattern.bankId);
    } else if (await _sendersInUse(pattern.bankId, left) case final inUse?) {
      await _repository.freeSenders(pattern.bankId, inUse: inUse);
    }
    await _afterChange();
  }

  /// The senders that are still [bankId]'s after something taught there was
  /// deleted: what is [left] is about them or reads one of their messages, or
  /// one of Totals' own patterns does and it shows the number of the user's
  /// account. Any other one may have been put at the wrong bank.
  ///
  /// Null when the phone doesn't give its messages: then nobody is let go.
  Future<Set<String>?> _sendersInUse(
    int bankId,
    List<CustomSmsPattern> left,
  ) async {
    final inUse = {for (final pattern in left) pattern.senderId};
    final added = await _repository.getBank(bankId);
    if (added == null || added.codes.isEmpty) return inUse;
    final banks = await _bankConfigService.getBanks(allowRemoteFetch: false);
    final bank = banks.where((bank) => bank.id == bankId).firstOrNull;
    if (bank == null) return inUse;
    final List<InboxSms> messages;
    try {
      messages = [
        for (final sms in await SmsInbox.instance.ofBank(bank, allBanks: banks))
          // The senders that Totals knows by itself aren't in question, and
          // they can have thousands of messages.
          if (senderAddressMatchesBank(added, sms.address)) sms,
      ];
    } catch (error) {
      debugPrint('debug: Senders not looked at: ${error.runtimeType}');
      return null;
    }

    final isRead = await readable(
      [for (final pattern in left) pattern.regex],
      [for (final sms in messages) sms.body],
    );
    for (final (index, sms) in messages.indexed) {
      if (isRead[index]) inUse.add(sms.address);
    }
    final own = [
      for (final regex in await builtInRegexesForBank(bankId))
        SmsTemplateBuilder.compile(regex),
    ];
    final numbers = [
      for (final account in await AccountRepository().numbersAt(bankId))
        account.number,
    ];
    for (final sms in messages) {
      if (inUse.contains(sms.address)) continue;
      final account =
          own.map((regex) => preview(regex, sms)).nonNulls.firstOrNull?.account;
      if (numbers.any((number) => isSameAccount(bank, number, account))) {
        inUse.add(sms.address);
      }
    }
    return inUse;
  }

  /// In the active profile.
  Future<bool> hasAccountForBank(int bankId) async {
    final accounts = await AccountRepository().getAccounts();
    return accounts.any((account) => account.bank == bankId);
  }

  Future<Map<int, int>> _patternCountsByBank() async {
    final counts = <int, int>{};
    final patterns =
        await _smsConfigService.getPatterns(allowRemoteFetch: false);
    for (final pattern in patterns) {
      counts[pattern.bankId] = (counts[pattern.bankId] ?? 0) + 1;
    }
    return counts;
  }

  /// The kinds of messages the user said aren't payments. Read each time:
  /// a "No" on a notification is saved from another isolate when the app
  /// isn't open, and nothing here would hear of it.
  Future<IgnoredSmsKinds> ignoredKinds() async {
    if (!CustomPatternConstants.enabled) return IgnoredSmsKinds.none;
    try {
      return IgnoredSmsKinds(await _ignoredRepository.getAll());
    } catch (error) {
      debugPrint(
        'debug: Error loading ignored message kinds: ${error.runtimeType}',
      );
      return IgnoredSmsKinds.none;
    }
  }

  /// Remembers that messages like [example] from [source] aren't payments:
  /// they aren't offered for teaching again, and Totals stops reporting it
  /// can't read them.
  Future<IgnoredSmsKind> ignoreKind({
    required TeachSource source,
    required InboxSms example,
  }) async {
    final kind = IgnoredSmsKind(
      scope: source.key,
      sender: normalizeBankSenderToken(example.address),
      exampleBody: example.body,
      createdAt: DateTime.now(),
    );
    final id = await _ignoredRepository.insert(kind);
    await FailedParseRepository().forgetMessage(example.address, example.body);
    await _afterIgnoredChange();
    return kind.withId(id);
  }

  /// [ignoreKind] for an answer given outside the teach flow: "No" on the
  /// "Was this a transaction?" notification about a message from [address],
  /// a sender of the bank [bankId].
  ///
  /// Returns the kind, and whether it's new. When one that's already
  /// remembered covers the message, that one is returned and left as it is.
  Future<(IgnoredSmsKind, bool)> ignoreMessage({
    required int bankId,
    required String address,
    required String body,
  }) async {
    final scope = IgnoredSmsKinds.bankScope(bankId);
    final known = (await ignoredKinds()).match(
      scope: scope,
      address: address,
      body: body,
    );
    await FailedParseRepository().forgetMessage(address, body);
    if (known != null) return (known, false);
    final kind = IgnoredSmsKind(
      scope: scope,
      sender: normalizeBankSenderToken(address),
      exampleBody: body,
      createdAt: DateTime.now(),
    );
    final id = await _ignoredRepository.insert(kind);
    await _afterIgnoredChange();
    return (kind.withId(id), true);
  }

  /// Asks about messages like [kind] again.
  Future<void> forgetIgnoredKind(IgnoredSmsKind kind) async {
    final id = kind.id;
    if (id == null) return;
    await forgetIgnoredKindById(id);
  }

  /// [forgetIgnoredKind] for a kind known by its id only.
  Future<void> forgetIgnoredKindById(int id) async {
    await _ignoredRepository.delete(id);
    await _afterIgnoredChange();
  }

  /// What's taught changed behind the service's back, by restoring a
  /// backup or by clearing it: forget everything worked out from how it was.
  Future<void> refreshAfterRestore() async {
    SmsService.invalidateIgnoredKinds();
    await _afterChange();
    if ((await _repository.getPatterns()).isEmpty) {
      // Both hold parts of messages, and nothing is left they could serve.
      await UnfinishedImports.forgetTaught();
      await OlderAnswers.forgetAll();
    }
    // Screens look banks up by id from this list.
    await _bankConfigService.getBanks(allowRemoteFetch: false);
  }

  Future<void> _afterIgnoredChange() async {
    SmsService.invalidateIgnoredKinds();
    await _forgetSources();
    _changes.value++;
  }

  Future<void> _afterChange() async {
    await _forgetSources();
    SmsService.invalidateBankCache();
    await BankDetectionService().clearCache();
    _changes.value++;
  }
}

/// An amount as a pattern cuts it out of a message, read the way
/// `PatternParser` does it: some of Totals' own patterns take the full stop
/// after the amount along.
double? _readAmount(String? raw) {
  final digits = raw?.replaceAll(',', '').trim() ?? '';
  var end = digits.length;
  while (end > 0 && !'0123456789'.contains(digits[end - 1])) {
    end--;
  }
  return double.tryParse(digits.substring(0, end));
}

class _SourceBuilder {
  _SourceBuilder(this.key, this.bank);

  /// An account number with a part of it hidden: `1000****5678`, `****5157`,
  /// `1*7160006`. Not a code to dial, like `*847*1000#`.
  static final RegExp _hiddenNumber = RegExp(
    r'\d[*xX#•]{2,}\d'
    r'|\d{2}[*xX#•]{3,}(?!\w)'
    r'|(?<![\w*#•])[*xX#•]{2,}\d{2,}'
    r'|(?<![\d*#])\d+\*\d{4,}(?![\d*#])',
  );

  final String key;
  final Bank? bank;
  final List<InboxSms> messages = <InboxSms>[];
  final Map<String, int> _addressCounts = <String, int>{};
  int _total = 0;
  int _transactionLike = 0;
  int _hiddenNumbers = 0;

  void add(InboxSms sms, IgnoredSmsKinds ignored, int maxMessages) {
    // Newest first, so the first ones in are the ones to keep.
    if (messages.length < maxMessages) messages.add(sms);
    _total++;
    _addressCounts[sms.address] = (_addressCounts[sms.address] ?? 0) + 1;
    if (!SmsService.looksLikeTransactionMessage(sms.body)) return;
    // Put away by a slip, a bank is still the first one to look for.
    if (bank == null && _hiddenNumber.hasMatch(sms.body)) _hiddenNumbers++;
    // Kinds the user said aren't payments don't count.
    if (ignored.match(scope: key, address: sms.address, body: sms.body) ==
        null) {
      _transactionLike++;
    }
  }

  /// Just one among many messages is no account number: an auction site hides
  /// the winner's phone number the same way.
  bool get _showsAccounts =>
      _hiddenNumbers > 1 || _hiddenNumbers * 10 >= _total;

  TeachSource build(TeachSourcesInput input) {
    final address =
        _addressCounts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final isLikelyBank = bank != null ||
        (!isPrivatePhoneNumber(address) &&
            (_showsAccounts ||
                normalizeBankSenderToken(address).contains('bank') ||
                CustomPatternService.suggestedBank(address, input.catalog) !=
                    null));
    return TeachSource(
      key: key,
      bank: bank,
      address: address,
      messages: List<InboxSms>.unmodifiable(
        isLikelyBank
            ? messages
            : messages.take(input.maxMessagesPerOtherSource),
      ),
      transactionLikeCount: _transactionLike,
      patternCount: input.patternCounts[bank?.id] ?? 0,
      isLikelyBank: isLikelyBank,
    );
  }
}

class _ReadableInput {
  const _ReadableInput(this.regexes, this.bodies);

  final List<String> regexes;
  final List<String> bodies;
}

List<bool> _readableBodies(_ReadableInput input) {
  final compiled = <RegExp>[];
  for (final source in input.regexes) {
    try {
      compiled.add(SmsTemplateBuilder.compile(source));
    } catch (_) {
      // A broken pattern reads nothing, as in PatternParser.
    }
  }
  return [
    for (final body in input.bodies)
      compiled.any((regex) {
        final match = regex.firstMatch(body.trim());
        if (match == null) return false;
        if (!match.groupNames.contains('amount')) return false;
        return _readAmount(match.namedGroup('amount')) != null;
      }),
  ];
}
