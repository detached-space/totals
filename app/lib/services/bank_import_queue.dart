import 'dart:async';

import 'package:totals/services/account_sync_status_service.dart';

/// Lets one import at a time work on a bank's payments: the first import of
/// a new account, what a save on Teach a bank brings in, and "Reparse
/// accounts". Two at once could save the same SMS twice.
class BankImportQueue {
  BankImportQueue._();

  /// What shows on the account and the bank while an import is at work.
  static const String addingPayments = 'Adding your payments…';

  static final Map<int, Future<void>> _last = <int, Future<void>>{};

  /// Runs [work] once everything asked for before it on [bankId] is done.
  ///
  /// [work] marks the bank as busy in [AccountSyncStatusService] before its
  /// first pause, which keeps a reparse from starting; not earlier, or the
  /// one before it would wait for it in turn.
  static Future<T> run<T>(int bankId, Future<T> Function() work) {
    final before = _last[bankId] ?? Future<void>.value();
    final result = before.then((_) => _reparseDone(bankId)).then((_) => work());
    final done = result.then<void>((_) {}, onError: (_) {});
    _last[bankId] = done;
    unawaited(
      done.whenComplete(() {
        if (identical(_last[bankId], done)) _last.remove(bankId);
      }),
    );
    return result;
  }

  /// A reparse has no place in the queue, but says when it is busy.
  static Future<void> _reparseDone(int bankId) async {
    final status = AccountSyncStatusService.instance;
    while (status.hasAnyAccountSyncing(bankId)) {
      final changed = Completer<void>();
      void listener() {
        if (!changed.isCompleted) changed.complete();
      }

      status.addListener(listener);
      await changed.future;
      status.removeListener(listener);
    }
  }
}
