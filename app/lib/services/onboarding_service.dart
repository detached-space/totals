import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/database/database_helper.dart';

/// Decides whether this launch is a fresh install, which is shown (once) how to add a bank
/// account.
///
/// The flag alone can't tell a fresh install from an update: earlier versions never showed
/// this, so nobody has it set. Anyone who already has data, has granted SMS access or has
/// changed a setting is treated as onboarded and never sees it.
class OnboardingService {
  OnboardingService._();

  static final OnboardingService instance = OnboardingService._();

  static const String completedKey = 'has_completed_onboarding';

  /// Preferences only written once the app has been used (none of them by the onboarding).
  static const List<String> _usageKeys = [
    'sms_permission_privacy_prompt_dismissed',
    'battery_optimization_prompt_handled',
    'ui_scale',
    'app_top_padding',
    'app_font',
    'app_calendar',
  ];

  /// Tables that only hold rows after real use (the rest are seeded on first launch).
  static const List<String> _usageTables = [
    'transactions',
    'accounts',
    'user_accounts',
    'failed_parses',
  ];

  bool _shouldShow = false;

  /// Whether to show the first-run tutorial. Settled by [resolve] during startup, before
  /// anything this launch writes could make a fresh install look used.
  bool get shouldShow => _shouldShow;

  Future<void> resolve() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(completedKey)) {
      _shouldShow = prefs.getBool(completedKey) != true;
      return;
    }
    if (await _isExistingInstall(prefs)) {
      await prefs.setBool(completedKey, true);
      _shouldShow = false;
      return;
    }
    _shouldShow = true;
  }

  Future<void> markCompleted() async {
    _shouldShow = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(completedKey, true);
  }

  Future<bool> _isExistingInstall(SharedPreferences prefs) async {
    if (_usageKeys.any(prefs.containsKey)) return true;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (await Permission.sms.status.isGranted) return true;
      } catch (_) {
        // Fall through to the data check.
      }
    }

    try {
      final db = await DatabaseHelper.instance.database;
      for (final table in _usageTables) {
        try {
          final rows = await db.rawQuery('SELECT 1 FROM $table LIMIT 1');
          if (rows.isNotEmpty) return true;
        } catch (_) {
          // A table missing from an older schema just doesn't count.
        }
      }
    } catch (_) {
      // Without the database, treat it as new: the tutorial is safe to show.
    }
    return false;
  }
}
