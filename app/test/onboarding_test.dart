import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:totals/services/onboarding_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OnboardingService', () {
    test('a fresh install shows the tutorial', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await OnboardingService.instance.resolve();
      expect(OnboardingService.instance.shouldShow, isTrue);
    });

    test('a completed tutorial is not shown again', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        OnboardingService.completedKey: true,
      });
      await OnboardingService.instance.resolve();
      expect(OnboardingService.instance.shouldShow, isFalse);
    });

    test('an existing install is treated as onboarded, for good', () async {
      // Earlier versions had no tutorial, so nobody has the flag: a setting the user
      // changed marks the install as already in use.
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_font': 'inter',
      });
      await OnboardingService.instance.resolve();
      expect(OnboardingService.instance.shouldShow, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(OnboardingService.completedKey), isTrue);
    });

    test('showing the tutorial is remembered', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await OnboardingService.instance.resolve();
      await OnboardingService.instance.markCompleted();
      expect(OnboardingService.instance.shouldShow, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(OnboardingService.completedKey), isTrue);
    });
  });
}
