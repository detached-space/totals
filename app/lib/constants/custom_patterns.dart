import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SMS patterns and banks users create themselves.
class CustomPatternConstants {
  CustomPatternConstants._();

  static const String _switchKey = 'teachEnabled';
  static final teaching = ValueNotifier<bool>(true);
  static bool get enabled => teaching.value;

  // The receiver and the UI have separate preference caches.
  static Future<bool> load({bool reload = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (reload) await prefs.reload();
    return teaching.value = prefs.getBool(_switchKey) ?? true;
  }

  static Future<void> remember(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_switchKey, enabled);
    teaching.value = enabled;
  }

  /// Banks made up by users (not in the catalog) get ids from here, far above
  /// any official bank id, so a bank added to banks.json later can't collide.
  static const int firstCustomBankId = 10000;

  static const String customBankImage = 'assets/images/custom_bank.png';

  static bool isCustomBankId(int id) => id >= firstCustomBankId;
}
