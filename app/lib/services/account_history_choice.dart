import 'package:shared_preferences/shared_preferences.dart';

/// The "Bring in old payments" switch of Add Account, remembered per account,
/// so a bank that is taught later still keeps to the answer.
///
/// Kept as the moment the account was added when the switch was off: what
/// arrives after that isn't old, also when Totals only learns to read it
/// later. Accounts from before this was remembered get everything.
class AccountHistoryChoice {
  AccountHistoryChoice._();

  static String _key(int bankId, String accountNumber) =>
      'account_no_old_payments_${bankId}_${accountNumber.trim()}';

  static Future<void> remember({
    required int bankId,
    required String accountNumber,
    required bool wantsOldPayments,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _key(bankId, accountNumber);
    if (wantsOldPayments) {
      await prefs.remove(key);
    } else {
      await prefs.setInt(key, DateTime.now().millisecondsSinceEpoch);
    }
  }

  /// The answer from a backup.
  static Future<void> restore({
    required int bankId,
    required String accountNumber,
    required DateTime start,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _key(bankId, accountNumber),
      start.millisecondsSinceEpoch,
    );
  }

  /// From when on the account gets payments, or null when it gets them all.
  static Future<DateTime?> startOf({
    required int bankId,
    required String accountNumber,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final millis = prefs.getInt(_key(bankId, accountNumber));
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  /// The answer for the account under its old number, also for the new one:
  /// before the number changes, so that the app can be closed at any moment.
  /// [move] is for right after.
  static Future<void> copy({
    required int bankId,
    required String from,
    required String to,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final millis = prefs.getInt(_key(bankId, from));
    if (millis != null) await prefs.setInt(_key(bankId, to), millis);
  }

  /// Keeps the answer when the account's number changes, e.g. when the full
  /// number takes the place of one with stars.
  static Future<void> move({
    required int bankId,
    required String from,
    required String to,
  }) async {
    if (from.trim() == to.trim()) return;
    final prefs = await SharedPreferences.getInstance();
    final millis = prefs.getInt(_key(bankId, from));
    if (millis == null) return;
    await prefs.setInt(_key(bankId, to), millis);
    await prefs.remove(_key(bankId, from));
  }
}
