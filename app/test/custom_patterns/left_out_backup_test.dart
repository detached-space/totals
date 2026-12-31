import 'package:flutter_test/flutter_test.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/repositories/left_out_sms_repository.dart';
import 'package:totals/services/custom_pattern_service.dart';
import 'package:totals/services/data_export_import_service.dart';
import 'package:totals/services/sms_service.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

/// What the user kept out of Totals stays out on a new phone too: payments
/// that were deleted, and the old ones of an account added without them.

InboxSms _paid(int day) => sms(
      'COOPayEBIRR',
      'Your account 1000****5157 has been debited with ETB ${100 + day}.00. '
          'Your balance is ETB ${5000 - day}.10.',
      DateTime(2026, 12, day, 9, 15),
    );

const _taps = {
  SmsTemplateField.account: '1000****5157',
  SmsTemplateField.amount: '106.00',
  SmsTemplateField.balance: '4994.10',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_left_out_backup_test'));

  final type = [for (var day = 6; day >= 1; day--) _paid(day)];

  Future<int> teachAgain() async {
    final bank = await bankWithId(listedBankId);
    final result = await teachAndBringIn(
      bank,
      type,
      _taps,
      isCredit: false,
      source:
          (await CustomPatternService.instance.loadSources(force: true)).single,
    );
    return result.added;
  }

  Future<Bank> phone() async {
    await freshPhone(type);
    return seedListedBank();
  }

  Future<String> backup() => DataExportImportService().exportAllData();
  Future<void> restore(String backup) async {
    await DataExportImportService().importAllData(backup);
    SmsService.invalidateBankCache();
  }

  test('deleted payments', () async {
    final bank = await phone();
    await addAccount(bank.id, '1000123455157');
    expect(await teachAgain(), 6);
    await deleteLikeTheUser((await payments()).take(3));
    expect(await teachAgain(), 0);
    final saved = await backup();

    await phone();
    await restore(saved);
    expect(await payments(), hasLength(3));
    expect(await teachAgain(), 0);
    expect(await payments(), hasLength(3));

    // The same backup once more adds nothing.
    final kept = await LeftOutSmsRepository().getAll();
    await restore(saved);
    expect(await LeftOutSmsRepository().getAll(), hasLength(kept.length));
  });

  test('the old payments of an account that was added without them', () async {
    final bank = await phone();
    await registerWithoutOldPayments(bank.id, '1000123455157');
    expect(await teachAgain(), 0);
    final saved = await backup();

    await phone();
    await restore(saved);
    expect(await teachAgain(), 0);
    expect(await payments(), isEmpty);
    // New ones come in.
    await SmsService.processMessage(
      _paid(6).body.replaceAll('106.00', '75.00'),
      'COOPayEBIRR',
      messageDate: DateTime.now(),
      allowRemoteBankFetch: false,
    );
    expect(await payments(), hasLength(1));
  });

  test('an account that is there already keeps its own answer', () async {
    final bank = await phone();
    await registerWithoutOldPayments(bank.id, '1000123455157');
    final saved = await backup();

    await phone();
    await addAccount(listedBankId, '1000123455157');
    await restore(saved);
    expect(await teachAgain(), 6);
  });
}
