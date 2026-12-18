import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/features/onboarding/onboarding_store.dart';

void main() {
  late OnboardingStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = OnboardingStore(await SharedPreferences.getInstance());
  });

  test('a new account needs onboarding until it is completed', () async {
    final created = DateTime.utc(2026, 12, 9);
    expect(store.needsOnboarding(userId: 'a', accountCreatedAt: created), true);
    await store.markCompleted('a');
    expect(store.needsOnboarding(userId: 'a', accountCreatedAt: created), false);
  });

  test('completion is per account', () async {
    await store.markCompleted('a');
    expect(store.needsOnboarding(userId: 'b'), true);
  });

  test('an account made before the launch date skips onboarding', () {
    expect(
      store.needsOnboarding(
        userId: 'old',
        accountCreatedAt: DateTime.utc(2026, 6, 1),
      ),
      false,
    );
  });

  test('reminder defaults to off at 8:00 and persists', () async {
    expect(store.reminderEnabled, false);
    expect(store.reminderTime, ReminderTime.morningDefault);
    await store.setReminder(
      enabled: true,
      time: const ReminderTime(hour: 7, minute: 30),
    );
    expect(store.reminderEnabled, true);
    expect(store.reminderTime, const ReminderTime(hour: 7, minute: 30));
  });

  group('onboardingUserKey', () {
    test('a signed-in account uses its user id', () {
      const auth = AuthState.signedIn(isDemo: false, userId: 'u1');
      expect(onboardingUserKey(auth, demoEnabled: true), 'u1');
      expect(onboardingUserKey(auth, demoEnabled: false), 'u1');
    });

    test('the demo uses a fixed key, so a fresh install runs the first run',
        () {
      const auth = AuthState.signedIn(isDemo: true);
      expect(
        onboardingUserKey(auth, demoEnabled: true),
        kDemoOnboardingUserId,
      );
      expect(onboardingUserKey(auth, demoEnabled: false), isNull);
    });

    test('a signed-out user has no first run', () {
      const auth = AuthState.signedOut(needsSetup: false);
      expect(onboardingUserKey(auth, demoEnabled: true), isNull);
      expect(onboardingUserKey(null, demoEnabled: true), isNull);
    });
  });
}
