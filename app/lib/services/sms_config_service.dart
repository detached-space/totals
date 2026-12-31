import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/constants/custom_patterns.dart';
import 'package:sqflite/sqflite.dart' show Batch;
import 'package:totals/models/bank.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/models/sms_pattern.dart';
import 'package:totals/repositories/custom_sms_pattern_repository.dart';

class SmsConfigService {
  static const String _patternsAssetPath = 'assets/sms_patterns.json';
  static const Set<String> _bundledPatternOverrides = <String>{
    '4|dashen telebirr credit',
  };
  static Future<void>? _remoteConfigSyncInFlight;
  List<SmsPattern>? _assetPatternsCache;

  Future<List<SmsPattern>> _loadAssetPatterns() async {
    if (_assetPatternsCache != null) {
      return _assetPatternsCache!;
    }

    try {
      final body = await rootBundle.loadString(_patternsAssetPath);
      final patterns = _parsePatternsFromJson(body);
      _assetPatternsCache = patterns;
      print("debug: Loaded ${patterns.length} patterns from assets");
      return patterns;
    } catch (e) {
      print("debug: Error loading asset patterns: $e");
      return [];
    }
  }

  String cleanSmsText(String text) {
    try {
      // String jsonString = jsonEncode(text);
      // String cleaned = jsonDecode(jsonString);
      // cleaned = cleaned.replaceAll('\r', ' ');
      // cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ');
      // cleaned = cleaned.replaceAll(RegExp(r'\.\s*([A-Z])'), ' \$1');
      return text.trim();
    } catch (e) {
      print("debug: JSON sanitization failed: ${e.runtimeType}");
      return text;
    }
  }

  /// Built-in patterns followed by the ones users taught the app, so a
  /// built-in pattern still wins when both read a message.
  Future<List<SmsPattern>> getPatterns({bool allowRemoteFetch = true}) async {
    final builtIn = await _getBuiltInPatterns(
      allowRemoteFetch: allowRemoteFetch,
    );
    final custom = await CustomPatternConstants.load()
        ? await _loadCustomPatterns()
        : const <SmsPattern>[];
    return [...builtIn, ...custom];
  }

  Future<List<SmsPattern>> _loadCustomPatterns() async {
    try {
      final patterns = await CustomSmsPatternRepository().getPatterns();
      return patterns
          .map((pattern) => pattern.toSmsPattern())
          .toList(growable: false);
    } catch (e) {
      print("debug: Error loading custom patterns: ${e.runtimeType}");
      return const <SmsPattern>[];
    }
  }

  Future<List<SmsPattern>> _getBuiltInPatterns({
    bool allowRemoteFetch = true,
  }) async {
    final db = await DatabaseHelper.instance.database;

    // First, try to load from database
    final List<Map<String, dynamic>> maps = await db.query('sms_patterns');
    if (maps.isNotEmpty) {
      try {
        final storedPatterns = maps.map((map) {
          return SmsPattern.fromJson({
            'bankId': map['bankId'],
            'senderId': map['senderId'],
            'regex': map['regex'],
            'type': map['type'],
            'description': map['description'],
            'refRequired':
                map['refRequired'] == null ? null : (map['refRequired'] == 1),
            'hasAccount':
                map['hasAccount'] == null ? null : (map['hasAccount'] == 1),
          });
        }).toList();
        final patterns = _applyBundledPatternOverrides(
          storedPatterns,
          await _loadAssetPatterns(),
        );
        print("debug: Loaded ${patterns.length} patterns from database");
        return patterns;
      } catch (e) {
        print("debug: Error parsing stored patterns: ${e.runtimeType}");
        // Fall through to fetch from remote
      }
    }

    if (allowRemoteFetch) {
      // If not in database, try to fetch from remote (only if internet available)
      final hasInternet = await _hasInternetConnection();
      if (hasInternet) {
        try {
          final (_, remotePatterns) = await downloadConfig();
          if (remotePatterns.isNotEmpty) {
            final patterns = _applyBundledPatternOverrides(
              remotePatterns,
              await _loadAssetPatterns(),
            );
            return patterns;
          }
        } catch (e) {
          print("debug: Error fetching remote patterns: $e");
        }
      } else {
        print("debug: No internet connection, cannot fetch remote patterns");
      }
    }

    // Fallback to asset patterns
    print("debug: Using asset patterns as fallback");
    final assetPatterns = await _loadAssetPatterns();
    if (assetPatterns.isNotEmpty) {
      await savePatterns(assetPatterns);
    }
    return assetPatterns;
  }

  List<SmsPattern> _applyBundledPatternOverrides(
    List<SmsPattern> storedPatterns,
    List<SmsPattern> bundledPatterns,
  ) {
    final merged = List<SmsPattern>.from(storedPatterns);
    for (final bundled in bundledPatterns) {
      final key = _patternKey(bundled);
      if (!_bundledPatternOverrides.contains(key)) continue;
      final storedIndex = merged.indexWhere(
        (pattern) => _patternKey(pattern) == key,
      );
      if (storedIndex < 0) {
        merged.add(bundled);
      } else {
        merged[storedIndex] = bundled;
      }
    }
    return merged;
  }

  String _patternKey(SmsPattern pattern) {
    return '${pattern.bankId}|${pattern.description.trim().toLowerCase()}';
  }

  Future<bool> _hasInternetConnection() async {
    try {
      final connectivityResults = await Connectivity().checkConnectivity();
      // Check if we have any connection (mobile, wifi, ethernet, etc.)
      if (connectivityResults.isEmpty ||
          connectivityResults.every(
            (result) => result == ConnectivityResult.none,
          )) {
        return false;
      }
      // Additional check: try to reach a known server
      try {
        final response = await http
            .get(Uri.parse('https://www.google.com'))
            .timeout(const Duration(seconds: 3));
        return response.statusCode == 200;
      } catch (e) {
        return false;
      }
    } catch (e) {
      print("debug: Error checking connectivity: $e");
      return false;
    }
  }

  List<SmsPattern> _parsePatternsFromJson(String body) {
    String normalizedBody = body.trim();
    if (normalizedBody.startsWith('export') ||
        normalizedBody.startsWith('const') ||
        normalizedBody.startsWith('var') ||
        normalizedBody.startsWith('let')) {
      final jsonMatch =
          RegExp(r'(\[[\s\S]*\])|(\{[\s\S]*\})').firstMatch(normalizedBody);
      if (jsonMatch != null) {
        normalizedBody = jsonMatch.group(0)!;
      }
    }

    final dynamic jsonData = jsonDecode(normalizedBody);
    if (jsonData is List) {
      return jsonData
          .map((item) => SmsPattern.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    if (jsonData is Map && jsonData.containsKey('patterns')) {
      final patternsList = jsonData['patterns'] as List;
      return patternsList
          .map((item) => SmsPattern.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<SmsPattern>> _fetchRemotePatterns() async {
    const String url =
        "https://sms-parsing-visualizer.vercel.app/sms_patterns.json";

    try {
      final response = await http.get(Uri.parse(url)).timeout(
            const Duration(seconds: 10),
          );

      if (response.statusCode == 200) {
        final patterns = _parsePatternsFromJson(response.body);
        print("debug: Fetched ${patterns.length} patterns from remote");
        return patterns;
      } else {
        print("debug: Remote fetch failed with status ${response.statusCode}");
        return [];
      }
    } catch (e) {
      print("debug: Exception fetching remote patterns: $e");
      return [];
    }
  }

  /// A partial download must never replace either working list.
  Future<(List<Bank>, List<SmsPattern>)> downloadConfig() async {
    final (response, patterns) = await (
      http
          .get(
              Uri.parse('https://sms-parsing-visualizer.vercel.app/banks.json'))
          .timeout(const Duration(seconds: 10)),
      _fetchRemotePatterns(),
    ).wait;
    if (response.statusCode != 200 || patterns.isEmpty) {
      throw const FormatException('Incomplete SMS configuration');
    }
    final banks = await BankConfigService().applyRemoteBanks(
      response.body,
      patterns: patterns,
    );
    if (banks.isEmpty) throw const FormatException('Empty banks list');
    return (banks, patterns);
  }

  Future<void> savePatterns(List<SmsPattern> patterns) async {
    final db = await DatabaseHelper.instance.database;

    final batch = db.batch();
    replacePatterns(batch, patterns);
    await batch.commit(noResult: true);
  }

  static void replacePatterns(Batch batch, List<SmsPattern> patterns) {
    batch.delete('sms_patterns');
    for (var pattern in patterns) {
      batch.insert('sms_patterns', {
        'bankId': pattern.bankId,
        'senderId': pattern.senderId,
        'regex': pattern.regex,
        'type': pattern.type,
        'description': pattern.description,
        'refRequired':
            pattern.refRequired == null ? null : (pattern.refRequired! ? 1 : 0),
        'hasAccount':
            pattern.hasAccount == null ? null : (pattern.hasAccount! ? 1 : 0),
      });
    }
  }

  // Method to force fetch remote config (background sync)
  Future<void> syncRemoteConfig({bool showError = false}) {
    final inFlight = _remoteConfigSyncInFlight;
    if (inFlight != null) return inFlight;

    final sync = _syncRemoteConfig(showError: showError);
    _remoteConfigSyncInFlight = sync;
    return sync.whenComplete(() {
      if (identical(_remoteConfigSyncInFlight, sync)) {
        _remoteConfigSyncInFlight = null;
      }
    });
  }

  Future<void> _syncRemoteConfig({bool showError = false}) async {
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      print("debug: No internet connection, skipping remote sync");
      return;
    }

    try {
      await downloadConfig();
    } catch (e) {
      print("debug: Error syncing remote config: $e");
      if (showError) {
        rethrow;
      }
    }
  }

  Future<int> refreshPatternsFromInternet() async {
    print("debug: Manual SMS pattern refresh started");
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      print("debug: Manual SMS pattern refresh failed - no internet");
      throw Exception('No internet connection. Connect and try again.');
    }

    final (_, patterns) = await downloadConfig();
    print(
        "debug: Manual SMS pattern refresh completed with ${patterns.length} patterns");
    return patterns.length;
  }

  // Initialize patterns on app launch
  // Returns true if internet is needed but not available
  // Only fetches if patterns don't exist (no background sync)
  Future<bool> initializePatterns() async {
    final db = await DatabaseHelper.instance.database;
    final List<Map<String, dynamic>> maps = await db.query('sms_patterns');

    // If patterns exist, return (no sync - sync only happens on explicit refresh)
    if (maps.isNotEmpty) {
      return false; // No internet needed, we have cached patterns
    }

    // No patterns stored, need to fetch
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      return true; // Internet needed but not available
    }

    // Fetch and save patterns
    try {
      await downloadConfig();
      return false;
    } catch (e) {
      print("debug: Error initializing patterns: $e");
      // Fallback to asset patterns
      final assetPatterns = await _loadAssetPatterns();
      if (assetPatterns.isNotEmpty) {
        await savePatterns(assetPatterns);
      }
      return false;
    }
  }
}
