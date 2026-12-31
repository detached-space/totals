import 'dart:convert';
import 'package:another_telephony/telephony.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/models/account.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/account_repository.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/fallback_sms_parser.dart';
import 'package:totals/services/sms_config_service.dart';
import 'package:totals/utils/account_identity.dart';
import 'package:totals/utils/bank_sender_matcher.dart';

/// Represents a bank detected from SMS messages
class DetectedBank {
  final Bank bank;
  final String senderAddress;
  final int messageCount;
  final DateTime? lastMessageDate;
  final List<String> accountHolderSuggestions;
  final bool holderSuggestionsScanned;

  DetectedBank({
    required this.bank,
    required this.senderAddress,
    required this.messageCount,
    this.lastMessageDate,
    this.accountHolderSuggestions = const <String>[],
    this.holderSuggestionsScanned = true,
  });

  String? get suggestedAccountHolderName =>
      accountHolderSuggestions.isEmpty ? null : accountHolderSuggestions.first;

  /// Convert to JSON for caching
  Map<String, dynamic> toJson() {
    return {
      'bankId': bank.id,
      'senderAddress': senderAddress,
      'messageCount': messageCount,
      'lastMessageDate': lastMessageDate?.toIso8601String(),
      'accountHolderSuggestions': accountHolderSuggestions,
      'holderSuggestionsScanned': holderSuggestionsScanned,
    };
  }

  /// Create from JSON cache
  static Future<DetectedBank?> fromJson(
      Map<String, dynamic> json, List<Bank> banks) async {
    try {
      final bankId = json['bankId'] as int;
      final bank = banks.firstWhere(
        (b) => b.id == bankId,
        orElse: () => throw Exception('Bank not found'),
      );

      return DetectedBank(
        bank: bank,
        senderAddress: json['senderAddress'] as String,
        messageCount: json['messageCount'] as int,
        lastMessageDate: json['lastMessageDate'] != null
            ? DateTime.parse(json['lastMessageDate'] as String)
            : null,
        accountHolderSuggestions:
            (json['accountHolderSuggestions'] as List<dynamic>? ?? const [])
                .map((value) => value.toString().trim())
                .where((value) => value.isNotEmpty)
                .toList(growable: false),
        holderSuggestionsScanned: json['holderSuggestionsScanned'] == true,
      );
    } catch (e) {
      print("debug: Error parsing DetectedBank from JSON: ${e.runtimeType}");
      return null;
    }
  }
}

/// Service to detect banks from user's SMS inbox
class BankDetectionService {
  static const String _cacheKey = 'detected_banks_cache';
  static const String _cacheTimestampKey = 'detected_banks_cache_timestamp';
  static const Duration _cacheMaxAge = Duration(hours: 24);

  final Telephony _telephony = Telephony.instance;
  final AccountRepository _accountRepo = AccountRepository();
  final BankConfigService _bankConfigService = BankConfigService();
  final SmsConfigService _smsConfigService = SmsConfigService();
  List<Bank>? _cachedBanks;

  bool _hasDetectedBanksCache(List<DetectedBank>? banks) {
    return banks != null &&
        banks.every((bank) => bank.holderSuggestionsScanned);
  }

  Future<bool> _isCacheFresh() async {
    final prefs = await SharedPreferences.getInstance();
    final timestamp = prefs.getString(_cacheTimestampKey);
    final cachedAt = timestamp == null ? null : DateTime.tryParse(timestamp);
    if (cachedAt == null) return false;

    final age = DateTime.now().difference(cachedAt);
    return !age.isNegative && age <= _cacheMaxAge;
  }

  Future<Set<int>> _getSupportedBankIds() async {
    try {
      final patterns =
          await _smsConfigService.getPatterns(allowRemoteFetch: false);
      return {
        ...patterns.map((pattern) => pattern.bankId),
        ...await FallbackSmsParser.supportedBankIds(),
      };
    } catch (e) {
      print("debug: Error loading supported bank IDs: ${e.runtimeType}");
      return FallbackSmsParser.supportedBankIds();
    }
  }

  /// Scans the SMS inbox and returns banks that the user has messages from
  /// but hasn't registered an account for yet.
  /// Uses recent cached results for faster loading. Scans SMS when the cache is
  /// missing, older than 24 hours, or forceRefresh is true.
  Future<List<DetectedBank>> detectUnregisteredBanks({
    bool forceRefresh = false,
  }) async {
    try {
      // Get registered accounts first (needed for filtering)
      List<Account> registeredAccounts = await _accountRepo.getAccounts();
      Set<int> registeredBankIds =
          registeredAccounts.map((a) => a.bank).toSet();
      final supportedBankIds = await _getSupportedBankIds();

      // Try to get cached data first (unless force refresh)
      if (!forceRefresh && await _isCacheFresh()) {
        final cachedBanks = await _getCachedBanks();
        if (_hasDetectedBanksCache(cachedBanks)) {
          // Filter out already registered banks from cache
          final filtered = cachedBanks!
              .where((db) =>
                  !registeredBankIds.contains(db.bank.id) &&
                  supportedBankIds.contains(db.bank.id))
              .toList();

          return filtered;
        }

        print("debug: Detected banks cache is empty, scanning SMS inbox");
      }

      // No cache or force refresh - scan SMS
      return await _scanAndCacheBanks(
        registeredBankIds,
        supportedBankIds: supportedBankIds,
      );
    } catch (e) {
      print("debug: Error detecting banks from SMS: ${e.runtimeType}");
      // Try to return cached data on error
      final cachedBanks = await _getCachedBanks();
      if (cachedBanks != null) {
        List<Account> registeredAccounts = await _accountRepo.getAccounts();
        Set<int> registeredBankIds =
            registeredAccounts.map((a) => a.bank).toSet();
        final supportedBankIds = await _getSupportedBankIds();
        return cachedBanks
            .where((db) =>
                !registeredBankIds.contains(db.bank.id) &&
                supportedBankIds.contains(db.bank.id))
            .toList();
      }
      return [];
    }
  }

  /// Get cached detected banks if available
  Future<List<DetectedBank>?> _getCachedBanks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cacheJson = prefs.getString(_cacheKey);
      if (cacheJson == null) return null;

      final List<dynamic> decoded = json.decode(cacheJson);

      // Fetch banks from database for deserialization
      if (_cachedBanks == null) {
        _cachedBanks = await _bankConfigService.getBanks();
      }

      // Ensure we have banks before deserializing
      if (_cachedBanks == null || _cachedBanks!.isEmpty) {
        print("debug: No banks available for deserialization, clearing cache");
        await clearCache();
        return null;
      }

      try {
        final List<DetectedBank> banks = (await Future.wait(
          decoded.map((item) => DetectedBank.fromJson(
              item as Map<String, dynamic>, _cachedBanks!)),
        ))
            .where((bank) => bank != null)
            .cast<DetectedBank>()
            .toList();

        print("debug: Loaded ${banks.length} banks from cache");
        return banks;
      } catch (e) {
        // If there's a type mismatch (e.g., old Bank type in cache), clear cache
        if (e.toString().contains('is not a subtype') ||
            e.toString().contains('Bank')) {
          print(
            "debug: Type mismatch detected in cache, clearing: "
            "${e.runtimeType}",
          );
          await clearCache();
        }
        return null;
      }
    } catch (e) {
      print("debug: Error reading bank cache: ${e.runtimeType}");
      // Clear cache on any error to prevent stale data
      try {
        await clearCache();
      } catch (clearError) {
        print("debug: Error clearing cache: ${clearError.runtimeType}");
      }
      return null;
    }
  }

  /// Save detected banks to cache
  Future<void> _saveBanksToCache(List<DetectedBank> banks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = banks.map((b) => b.toJson()).toList();
      await prefs.setString(_cacheKey, json.encode(jsonList));
      await prefs.setString(
          _cacheTimestampKey, DateTime.now().toIso8601String());
      print("debug: Saved ${banks.length} banks to cache");
    } catch (e) {
      print("debug: Error saving bank cache: ${e.runtimeType}");
    }
  }

  /// Clear the cache (call when accounts change)
  Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
      await prefs.remove(_cacheTimestampKey);
      // Also clear the in-memory bank cache to force reload
      _cachedBanks = null;
      print("debug: Cleared bank detection cache");
    } catch (e) {
      print("debug: Error clearing bank cache: ${e.runtimeType}");
    }
  }

  /// Scan SMS and cache results
  Future<List<DetectedBank>> _scanAndCacheBanks(
    Set<int> registeredBankIds, {
    required Set<int> supportedBankIds,
  }) async {
    // Always the banks as they are now: one the user just taught is new, and
    // what this finds is kept for a day.
    _cachedBanks = await _bankConfigService.getBanks();

    // Get SMS messages from inbox
    List<SmsMessage> messages = await _telephony.getInboxSms(
      columns: [SmsColumn.ADDRESS, SmsColumn.BODY, SmsColumn.DATE],
      sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
    );

    // Track ALL detected banks (for caching)
    Map<int, DetectedBankData> allDetectedBanksMap = {};

    for (var message in messages) {
      String? address = message.address;
      if (address == null) continue;

      // Check if this message is from a known bank
      Bank? matchedBank = _getMatchingBank(address);
      if (matchedBank == null) continue;
      final holderSuggestion =
          suggestedAccountHolderNameFromSms(message.body ?? '');

      // Update or create detection data
      if (allDetectedBanksMap.containsKey(matchedBank.id)) {
        final detection = allDetectedBanksMap[matchedBank.id]!;
        detection.messageCount++;
        detection.addHolderSuggestion(holderSuggestion);
      } else {
        DateTime? messageDate;
        if (message.date != null) {
          messageDate = DateTime.fromMillisecondsSinceEpoch(message.date!);
        }
        allDetectedBanksMap[matchedBank.id] = DetectedBankData(
          bank: matchedBank,
          senderAddress: address,
          messageCount: 1,
          lastMessageDate: messageDate,
        )..addHolderSuggestion(holderSuggestion);
      }
    }

    // Convert to list of all detected banks
    List<DetectedBank> allBanks = allDetectedBanksMap.values
        .map((data) => DetectedBank(
              bank: data.bank,
              senderAddress: data.senderAddress,
              messageCount: data.messageCount,
              lastMessageDate: data.lastMessageDate,
              accountHolderSuggestions: data.accountHolderSuggestions,
              holderSuggestionsScanned: true,
            ))
        .toList();

    // Sort by message count
    allBanks.sort((a, b) => b.messageCount.compareTo(a.messageCount));

    // Cache ALL detected banks (not filtered)
    await _saveBanksToCache(allBanks);

    // Return only unregistered banks
    List<DetectedBank> unregisteredBanks = allBanks
        .where((db) =>
            !registeredBankIds.contains(db.bank.id) &&
            supportedBankIds.contains(db.bank.id))
        .toList();

    return unregisteredBanks;
  }

  /// Checks if the address matches any known bank and returns it
  Bank? _getMatchingBank(String address) {
    if (_cachedBanks == null) {
      // Should not happen if called after _scanAndCacheBanks or detectAllBanks
      // but handle gracefully
      return null;
    }

    return findBestBankForSenderAddress(address, _cachedBanks!);
  }

  /// Gets all banks detected from SMS (including those already registered)
  Future<List<DetectedBank>> detectAllBanks({bool forceRefresh = false}) async {
    try {
      // Try cache first
      if (!forceRefresh && await _isCacheFresh()) {
        final cachedBanks = await _getCachedBanks();
        if (_hasDetectedBanksCache(cachedBanks)) {
          return cachedBanks!;
        }

        print("debug: Detected banks cache is empty, scanning SMS inbox");
      }

      // Fetch banks from database (with caching)
      if (_cachedBanks == null) {
        _cachedBanks = await _bankConfigService.getBanks();
      }

      // Scan all banks
      List<SmsMessage> messages = await _telephony.getInboxSms(
        columns: [SmsColumn.ADDRESS, SmsColumn.BODY, SmsColumn.DATE],
        sortOrder: [OrderBy(SmsColumn.DATE, sort: Sort.DESC)],
      );

      Map<int, DetectedBankData> detectedBanksMap = {};

      for (var message in messages) {
        String? address = message.address;
        if (address == null) continue;

        Bank? matchedBank = _getMatchingBank(address);
        if (matchedBank == null) continue;
        final holderSuggestion =
            suggestedAccountHolderNameFromSms(message.body ?? '');

        if (detectedBanksMap.containsKey(matchedBank.id)) {
          final detection = detectedBanksMap[matchedBank.id]!;
          detection.messageCount++;
          detection.addHolderSuggestion(holderSuggestion);
        } else {
          DateTime? messageDate;
          if (message.date != null) {
            messageDate = DateTime.fromMillisecondsSinceEpoch(message.date!);
          }
          detectedBanksMap[matchedBank.id] = DetectedBankData(
            bank: matchedBank,
            senderAddress: address,
            messageCount: 1,
            lastMessageDate: messageDate,
          )..addHolderSuggestion(holderSuggestion);
        }
      }

      List<DetectedBank> result = detectedBanksMap.values
          .map((data) => DetectedBank(
                bank: data.bank,
                senderAddress: data.senderAddress,
                messageCount: data.messageCount,
                lastMessageDate: data.lastMessageDate,
                accountHolderSuggestions: data.accountHolderSuggestions,
                holderSuggestionsScanned: true,
              ))
          .toList();

      result.sort((a, b) => b.messageCount.compareTo(a.messageCount));

      // Cache results
      await _saveBanksToCache(result);

      return result;
    } catch (e) {
      print("debug: Error detecting all banks from SMS: ${e.runtimeType}");
      // Try cache on error
      final cachedBanks = await _getCachedBanks();
      return cachedBanks ?? [];
    }
  }
}

/// Internal helper class to track detection data while scanning
class DetectedBankData {
  final Bank bank;
  final String senderAddress;
  int messageCount;
  final DateTime? lastMessageDate;
  final Map<String, int> _holderSuggestionCounts = <String, int>{};
  final Map<String, String> _holderSuggestionLabels = <String, String>{};

  DetectedBankData({
    required this.bank,
    required this.senderAddress,
    required this.messageCount,
    this.lastMessageDate,
  });

  void addHolderSuggestion(String? suggestion) {
    final label = suggestion?.trim();
    final key = canonicalAccountHolderName(label);
    if (label == null || label.isEmpty || key == null) return;
    _holderSuggestionLabels.putIfAbsent(key, () => label);
    _holderSuggestionCounts[key] = (_holderSuggestionCounts[key] ?? 0) + 1;
  }

  List<String> get accountHolderSuggestions {
    final keys = _holderSuggestionCounts.keys.toList(growable: false)
      ..sort((left, right) {
        final countOrder = (_holderSuggestionCounts[right] ?? 0)
            .compareTo(_holderSuggestionCounts[left] ?? 0);
        if (countOrder != 0) return countOrder;
        return left.compareTo(right);
      });
    return keys
        .take(3)
        .map((key) => _holderSuggestionLabels[key]!)
        .toList(growable: false);
  }
}
