import 'package:flutter_test/flutter_test.dart';
import 'package:totals/services/account_sync_status_service.dart';
import 'package:totals/services/bank_import_queue.dart';

void main() {
  test('one import at a time per bank, also after one that failed', () async {
    final steps = <String>[];
    Future<void> work(int bankId, String name, {bool fails = false}) =>
        BankImportQueue.run(bankId, () async {
          steps.add('$name begins');
          await Future<void>.delayed(const Duration(milliseconds: 20));
          steps.add('$name ends');
          if (fails) throw StateError('closed');
        });

    await Future.wait([
      expectLater(work(14, 'first', fails: true), throwsStateError),
      work(14, 'second'),
      work(4, 'other bank'),
    ]);
    expect(
      steps.where((step) => !step.startsWith('other')),
      ['first begins', 'first ends', 'second begins', 'second ends'],
    );
    expect(
      steps.indexOf('other bank begins'),
      lessThan(steps.indexOf('first ends')),
      reason: 'another bank has nothing to wait for',
    );
  });

  test('a reparse of the bank goes first', () async {
    final status = AccountSyncStatusService.instance
      ..setSyncStatus('1000123455678', 14, 'Reparsing')
      ..setSyncStatus('1000777779911', 14, 'Reparsing');
    addTearDown(status.clearAll);
    var began = false;
    final work = BankImportQueue.run(14, () async => began = true);
    status.clearSyncStatus('1000777779911', 14);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(began, isFalse, reason: 'the other account is still at it');
    status.clearSyncStatus('1000123455678', 14);
    await work;
    expect(began, isTrue);
  });
}
