import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/models/custom_sms_pattern.dart';
import 'package:totals/models/sms_pattern.dart';

/// Taught patterns that aren't there any more: newer answers took their place,
/// or the user deleted them.
///
/// They are never tried on a new message, but the payments they read are still
/// in Totals. When a later round reads those messages again, this tells which
/// part of a payment was read, and may go, and which one the user typed.
class OlderAnswers {
  OlderAnswers._();

  static const String _key = 'older_taught_answers_v1';

  /// Nobody teaches a bank this often; it's here so the list can't grow
  /// forever.
  static const int _maxPerBank = 50;

  static Future<List<SmsPattern>> of(int bankId) async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final raw in prefs.getStringList(_key) ?? const <String>[])
        if (_decode(raw) case final pattern? when pattern.bankId == bankId)
          pattern,
    ];
  }

  /// Those of all banks, as if they had been [bankId]'s. A sender can have been
  /// taught under the wrong bank first, and its payments came from there.
  static Future<List<SmsPattern>> asOf(int bankId) async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final raw in prefs.getStringList(_key) ?? const <String>[])
        if (_decode(raw) case final pattern?)
          SmsPattern.fromJson({...pattern.toJson(), 'bankId': bankId}),
    ];
  }

  static Future<void> keep(Iterable<CustomSmsPattern> patterns) async {
    if (patterns.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    // Newest first, each one once.
    final all = {
      for (final pattern in patterns) jsonEncode(pattern.toSmsPattern()),
      ...?prefs.getStringList(_key)?.reversed,
    };
    final perBank = <int, int>{};
    final kept = <String>[];
    for (final raw in all) {
      final bankId = _decode(raw)?.bankId;
      if (bankId == null) continue;
      final count = (perBank[bankId] ?? 0) + 1;
      perBank[bankId] = count;
      if (count <= _maxPerBank) kept.add(raw);
    }
    await prefs.setStringList(_key, kept.reversed.toList());
  }

  /// For when everything that was taught is cleared: patterns hold parts of
  /// messages.
  static Future<void> forgetAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static SmsPattern? _decode(String raw) {
    try {
      return SmsPattern.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
