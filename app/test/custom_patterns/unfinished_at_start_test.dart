import 'package:flutter_test/flutter_test.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/bank_detection_startup_service.dart';
import 'package:totals/services/sms_inbox.dart';
import 'package:totals/services/unfinished_imports.dart';
import 'package:totals/utils/sms_template_builder.dart';

import 'listed_bank.dart';
import 'made_up_inbox.dart';

InboxSms _sms(int day) => sms(
      'COOPayEBIRR',
      'Dear Customer, ETB ${100 + day}.50 was taken from 1000****5678.',
      DateTime(2026, 11, day, 9),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => preparePhone('totals_unfinished_at_start_test'));

  test('what was cut short when the app was closed is done when it opens',
      () async {
    final type = [for (var day = 5; day >= 1; day--) _sms(day)];
    await freshPhone(type);
    await addAccount(listedBankId, '1000123455678');
    final bank = (await BankConfigService().getBanks(allowRemoteFetch: false))
        .singleWhere((bank) => bank.id == listedBankId);
    // Saved, and closed right after.
    await teach(
      bank,
      type.first,
      const {
        SmsTemplateField.amount: '105.50',
        SmsTemplateField.account: '1000****5678',
      },
      isCredit: false,
      type: type,
    );
    expect(await payments(), isEmpty);

    await BankDetectionStartupService.runOnAppOpen();
    expect(await payments(), hasLength(5));
    expect(await UnfinishedImports.left(), isEmpty);
  });
}
