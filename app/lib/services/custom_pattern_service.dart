import 'dart:convert';

import 'package:another_telephony/telephony.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/constants/cash_constants.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:totals/data/all_banks_from_assets.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/ignored_sms_kind.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';
import 'package:totals/repositories/ignored_sms_kind_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_detection_service.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/bank_sender_matcher.dart';
import 'package:totals/utils/ignored_sms_kinds.dart';
import 'package:totals/utils/sms_hint_cues.dart';
import 'package:totals/utils/sms_message_grouper.dart';
import 'package:totals/utils/sms_template_builder.dart';

/// An SMS from the inbox.
class InboxSms {
  const InboxSms({required this.address, required this.body, this.date});

  final String address;
  final String body;
  final DateTime? date;
}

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
  });

  final String key;

  /// The bank the sender maps to, or null for a sender Totals doesn't know.
  final Bank? bank;

  /// The sender address seen most often.
  final String address;

  /// Most recent first.
  final List<InboxSms> messages;
  final int transactionLikeCount;

  /// Patterns (built-in and taught) for [bank].
  final int patternCount;

  bool get isKnownBank => bank != null;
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
    this.maxMessagesPerSource = 1500,
  });

  final List<InboxSms> inbox;
  final List<Bank> banks;

  /// Patterns (built-in and taught) per bank id.
  final Map<int, int> patternCounts;

  /// Kinds of messages the user said aren't payments.
  final List<IgnoredSmsKind> ignored;
  final int maxMessagesPerSource;
}

/// Sorts the inbox into banks and senders Totals doesn't know. An unknown
/// sender only counts when at least one of its messages looks like a
/// payment. Each keeps its newest messages, up to the limit, but counts all
/// of them.
///
/// Top-level, so it can run off the main thread: an inbox has thousands of
/// messages and each one is checked.
List<TeachSource> buildTeachSources(TeachSourcesInput input) {
  final ignored = IgnoredSmsKinds(input.ignored);
  final bankByAddress = <String, Bank?>{};
  final builders = <String, _SourceBuilder>{};
  for (final sms in input.inbox) {
    final normalized = normalizeBankSenderToken(sms.address);
    if (normalized.isEmpty) continue;
    final bank = bankByAddress.putIfAbsent(
      sms.address,
      () => findBestBankForSenderAddress(sms.address, input.banks),
    );
    if (bank?.id == CashConstants.bankId) continue;
    final key = bank == null ? 'sender:$normalized' : 'bank:${bank.id}';
    builders
        .putIfAbsent(key, () => _SourceBuilder(key, bank))
        .add(sms, ignored, input.maxMessagesPerSource);
  }

  final sources = <TeachSource>[];
  for (final builder in builders.values) {
    final source = builder.build(input.patternCounts[builder.bank?.id] ?? 0);
    if (!source.isKnownBank && source.transactionLikeCount == 0) continue;
    sources.add(source);
  }
  sources.sort((a, b) {
    final byTransactions =
        b.transactionLikeCount.compareTo(a.transactionLikeCount);
    if (byTransactions != 0) return byTransactions;
    return b.messages.length.compareTo(a.messages.length);
  });
  return sources;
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
  /// inbox that started before isn't kept.
  int _sourcesGeneration = 0;

  /// Every message in the inbox, newest first. Not kept: the sources hold
  /// what's needed of it.
  Future<List<InboxSms>> _readInbox() async {
    final messages = await Telephony.instance.getInboxSms(
      columns: const [SmsColumn.ADDRESS, SmsColumn.BODY, SmsColumn.DATE],
      sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
    );
    final inbox = <InboxSms>[];
    for (final message in messages) {
      final address = message.address?.trim();
      final body = message.body;
      if (address == null || address.isEmpty) continue;
      if (body == null || body.trim().isEmpty) continue;
      inbox.add(
        InboxSms(
          address: address,
          body: body,
          date: message.date == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(message.date!),
        ),
      );
    }
    return inbox;
  }

  /// Banks and unknown senders in the inbox. Unknown senders only show up
  /// when at least one of their messages looks like a transaction.
  Future<List<TeachSource>> loadSources({bool force = false}) {
    final cached = _sources;
    final loadedAt = _sourcesLoadedAt;
    if (!force &&
        cached != null &&
        loadedAt != null &&
        DateTime.now().difference(loadedAt) < _sourcesMaxAge) {
      return Future.value(cached);
    }
    // One read of the inbox at a time, whoever asks.
    return _loadingSources ??=
        _scanSources().whenComplete(() => _loadingSources = null);
  }

  Future<List<TeachSource>> _scanSources() async {
    final generation = _sourcesGeneration;
    final input = TeachSourcesInput(
      inbox: await _readInbox(),
      banks: await _bankConfigService.getBanks(allowRemoteFetch: false),
      patternCounts: await _patternCountsByBank(),
      ignored: (await ignoredKinds()).kinds,
      maxMessagesPerSource: _maxMessagesPerSource,
    );
    // Thousands of messages, each one checked: off the main thread, so the
    // screen that asked keeps moving.
    final sources = input.inbox.length > _inlineInboxLimit
        ? await compute(buildTeachSources, input)
        : buildTeachSources(input);
    if (generation == _sourcesGeneration) {
      _sources = sources;
      _sourcesLoadedAt = DateTime.now();
    }
    return sources;
  }

  /// Banks the inbox has transaction messages from that Totals can't read
  /// yet and that have no account: known banks without patterns, and senders
  /// whose name clearly matches a bank in the catalog.
  ///
  /// The list is remembered for a day, so the inbox is only read when
  /// nothing recent is known or when [force]d. Remembered banks come
  /// without their messages: see [sourceFor].
  Future<List<TeachableBank>> detectTeachableBanks({bool force = false}) async {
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
            (teachable.guessed ||
                (patternCounts[teachable.bank.id] ?? 0) == 0))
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
        bank = strongGuessBank(source.address, catalog);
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
      debugPrint('debug: Error reading the banks to teach: $error');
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
      debugPrint('debug: Error saving the banks to teach: $error');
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
      debugPrint('debug: Error clearing the banks to teach: $error');
    }
  }

  /// A catalog bank whose name or sender code is the sender's name, or is
  /// clearly part of it (`SiinqeeBank` for Siinqee).
  static Bank? strongGuessBank(String address, List<Bank> catalog) {
    final sender = normalizeBankSenderToken(address);
    if (sender.length < 3) return null;
    Bank? best;
    var bestLength = 0;
    for (final bank in catalog) {
      for (final token in [bank.shortName, bank.name, ...bank.codes]) {
        final normalized = normalizeBankSenderToken(token);
        if (normalized.length < 3 || normalized.length <= bestLength) continue;
        final strong = normalized == sender ||
            (normalized.length >= 4 && sender.contains(normalized));
        if (strong) {
          best = bank;
          bestLength = normalized.length;
        }
      }
    }
    return best;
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

  /// Money in (true) or out (false) from the wording, or null when unclear.
  static bool? guessCredit(String body) {
    final phrase = directionPhrase(body);
    if (phrase != null) {
      return phrase.group(0)!.toLowerCase().startsWith('to');
    }
    final text = body.toLowerCase();
    final credit = RegExp(
      r'\b(credited|received|deposited|refund(ed)?|reversed)\b',
    ).hasMatch(text);
    final debit = RegExp(
      r'\b(debited|sent|paid|transferred|transfered|withdrawn|withdrawal|purchased?)\b',
    ).hasMatch(text);
    if (credit == debit) return null;
    return credit;
  }

  /// The name the bank greets the user with most often, for the Add Account
  /// sheet.
  static String? suggestHolderName(TeachSource source) {
    final counts = <String, int>{};
    final labels = <String, String>{};
    for (final sms in source.messages.take(300)) {
      final label = suggestedAccountHolderNameFromSms(sms.body)?.trim();
      final key = canonicalAccountHolderName(label);
      if (label == null || label.isEmpty || key == null) continue;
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
    final bank = findBestBankForSenderAddress(address, banks);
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

    final amount = _parseAmount(group('amount'));
    if (amount == null) return null;
    final serviceCharge = _parseAmount(group('serviceCharge'));
    final extraFee = _parseAmount(group('extraFee'));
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
      vat: _parseAmount(group('vat')),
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

  /// A catalog bank whose name or sender code shows up in [address].
  static Bank? guessBank(String address, List<Bank> catalog) {
    final sender = normalizeBankSenderToken(address);
    if (sender.isEmpty) return null;
    Bank? best;
    var bestLength = 0;
    for (final bank in catalog) {
      for (final token in [bank.shortName, ...bank.codes]) {
        final normalized = normalizeBankSenderToken(token);
        if (normalized.length < 3 || normalized.length <= bestLength) continue;
        if (sender.contains(normalized) || normalized.contains(sender)) {
          best = bank;
          bestLength = normalized.length;
        }
      }
    }
    return best;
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

  /// Saves a pattern taught from [exampleBody]. When the sender isn't mapped
  /// to [bank] yet, the sender is added to it first.
  Future<CustomSmsPattern> savePattern({
    required TeachSource source,
    required Bank bank,
    required SmsTemplateBuildResult result,
    required bool isCredit,
    required String exampleBody,
  }) async {
    final account = result.values[SmsTemplateField.account];
    if (!source.isKnownBank || source.bank?.id != bank.id) {
      final visibleDigits = account == null
          ? null
          : RegExp(r'(\d+)$').firstMatch(account)?.group(1)?.length;
      final masked = account != null && RegExp(r'[*xX#]').hasMatch(account);
      await _repository.upsertBank(
        Bank(
          id: bank.id,
          name: bank.name,
          shortName: bank.shortName,
          codes: [source.address],
          image: bank.image,
          maskPattern: masked ? visibleDigits : bank.maskPattern,
          uniformMasking: account == null ? bank.uniformMasking : masked,
          simBased: bank.simBased ?? false,
          colors: bank.colors,
        ),
      );
    }

    final pattern = CustomSmsPattern(
      bankId: bank.id,
      senderId: source.address,
      regex: result.regex,
      type: isCredit ? 'CREDIT' : 'DEBIT',
      skeleton: result.skeleton,
      hasAccount: account != null,
      exampleBody: exampleBody,
      createdAt: DateTime.now(),
    );
    final id = await _repository.insertPattern(pattern);
    await _afterChange();
    return CustomSmsPattern.fromRow(pattern.toRow()..['id'] = id);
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

  /// Deletes a pattern, and a bank the user added once nothing uses it.
  Future<void> deletePattern(CustomSmsPattern pattern) async {
    final id = pattern.id;
    if (id == null) return;
    await _repository.deletePattern(id);

    final remaining = await _repository.getPatterns(bankId: pattern.bankId);
    if (remaining.isEmpty) {
      final hasAccount = (await AccountRepository().getAccounts())
          .any((account) => account.bank == pattern.bankId);
      if (!hasAccount) {
        await _repository.deleteBank(pattern.bankId);
      }
    }
    await _afterChange();
  }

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
    try {
      return IgnoredSmsKinds(await _ignoredRepository.getAll());
    } catch (error) {
      debugPrint('debug: Error loading ignored message kinds: $error');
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
      exampleBody: example.body.trim(),
      createdAt: DateTime.now(),
    );
    final id = await _ignoredRepository.insert(kind);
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
    if (known != null) return (known, false);
    final kind = IgnoredSmsKind(
      scope: scope,
      sender: normalizeBankSenderToken(address),
      exampleBody: body.trim(),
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
  /// backup: forget everything worked out from how it was.
  Future<void> refreshAfterRestore() async {
    SmsService.invalidateIgnoredKinds();
    await _afterChange();
    // Screens look banks up by id from this list.
    await _bankConfigService.getBanks(allowRemoteFetch: false);
  }

  Future<void> _afterIgnoredChange() async {
    SmsService.invalidateIgnoredKinds();
    await _forgetSources();
  }

  Future<void> _afterChange() async {
    await _forgetSources();
    SmsService.invalidateBankCache();
    await BankDetectionService().clearCache();
  }

  static double? _parseAmount(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(',', '').trim();
    return double.tryParse(cleaned);
  }
}

class _SourceBuilder {
  _SourceBuilder(this.key, this.bank);

  final String key;
  final Bank? bank;
  final List<InboxSms> messages = <InboxSms>[];
  final Map<String, int> _addressCounts = <String, int>{};
  int _transactionLike = 0;

  void add(InboxSms sms, IgnoredSmsKinds ignored, int maxMessages) {
    // Newest first, so the first ones in are the ones to keep.
    if (messages.length < maxMessages) messages.add(sms);
    _addressCounts[sms.address] = (_addressCounts[sms.address] ?? 0) + 1;
    // Kinds the user said aren't payments don't count.
    if (SmsService.looksLikeTransactionMessage(sms.body) &&
        ignored.match(scope: key, address: sms.address, body: sms.body) ==
            null) {
      _transactionLike++;
    }
  }

  TeachSource build(int patternCount) {
    final address =
        _addressCounts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    return TeachSource(
      key: key,
      bank: bank,
      address: address,
      messages: List<InboxSms>.unmodifiable(messages),
      transactionLikeCount: _transactionLike,
      patternCount: patternCount,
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
        final amount = match.namedGroup('amount')?.replaceAll(',', '').trim();
        return amount != null && double.tryParse(amount) != null;
      }),
  ];
}
