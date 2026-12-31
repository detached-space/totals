import 'package:flutter/foundation.dart';

/// What bringing a bank's old messages in did.
class PaymentsImportResult {
  const PaymentsImportResult({
    this.added = 0,
    this.completed = 0,
    this.fixed = 0,
    this.leftAlone = 0,
  });

  /// Payments that weren't in Totals yet.
  final int added;

  /// Saved payments that got more from a second SMS about them, and had
  /// nothing wrong.
  final int completed;

  /// Saved payments that new answers corrected.
  final int fixed;

  /// Saved payments that new answers would correct, but that are split or
  /// linked to another payment, so the user has to look at them.
  final int leftAlone;

  bool get isEmpty =>
      added == 0 && completed == 0 && fixed == 0 && leftAlone == 0;

  PaymentsImportResult operator +(PaymentsImportResult other) =>
      PaymentsImportResult(
        added: added + other.added,
        completed: completed + other.completed,
        fixed: fixed + other.fixed,
        leftAlone: leftAlone + other.leftAlone,
      );
}

/// Which banks have old payments coming in right now, and what came in, for
/// the screens that show it.
///
/// Reported by the first import of a new account and by every save on
/// Teach a bank. Runs can overlap: a bank is busy until the last one is
/// done.
class PaymentsImportTracker extends ChangeNotifier {
  PaymentsImportTracker._();

  static final PaymentsImportTracker instance = PaymentsImportTracker._();

  final Map<int, int> _running = <int, int>{};
  final Map<int, PaymentsImportResult> _results = <int, PaymentsImportResult>{};

  bool isRunning(int bankId) => (_running[bankId] ?? 0) > 0;

  void started(int bankId) {
    _running[bankId] = (_running[bankId] ?? 0) + 1;
    notifyListeners();
  }

  void finished(int bankId, PaymentsImportResult result) {
    final left = (_running[bankId] ?? 1) - 1;
    if (left > 0) {
      _running[bankId] = left;
    } else {
      _running.remove(bankId);
    }
    _results[bankId] =
        (_results[bankId] ?? const PaymentsImportResult()) + result;
    notifyListeners();
  }

  /// What came in for [bankId] since this was last asked, once nothing is
  /// running anymore; null otherwise. Taking it clears it, so whoever shows
  /// it shows it once.
  PaymentsImportResult? takeResult(int bankId) =>
      isRunning(bankId) ? null : _results.remove(bankId);

  @visibleForTesting
  void reset() {
    _running.clear();
    _results.clear();
  }
}
