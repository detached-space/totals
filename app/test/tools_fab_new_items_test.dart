import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/services/advanced_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new installs show Teach a bank', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = AdvancedSettingsService.instance;
    await service.reload();

    expect(service.toolsFabItems.value, contains(ToolsFabItem.teachBank));
  });

  test('a saved tools selection gets Teach a bank once', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'redesign_tools_fab_items': <String>['quick_accounts', 'loans'],
    });
    final service = AdvancedSettingsService.instance;
    await service.reload();

    expect(
      service.toolsFabItems.value,
      containsAll(<ToolsFabItem>{
        ToolsFabItem.quickAccounts,
        ToolsFabItem.loans,
        ToolsFabItem.teachBank,
      }),
    );

    // Taking it off sticks.
    await service.setToolsFabItems(<ToolsFabItem>{ToolsFabItem.loans});
    await service.reload();
    expect(
      service.toolsFabItems.value,
      isNot(contains(ToolsFabItem.teachBank)),
    );
  });
}
