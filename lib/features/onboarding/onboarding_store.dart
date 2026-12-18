import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/auth.dart';
import '../../app/theme.dart';

/// The time of the daily planning reminder.
class ReminderTime {
  const ReminderTime({required this.hour, required this.minute});

  final int hour;
  final int minute;

  static const morningDefault = ReminderTime(hour: 8, minute: 0);

  @override
  bool operator ==(Object other) =>
      other is ReminderTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);
}

/// Stores the first-run state on the device.
///
/// The completed flag has the user id in its key, so a second account on the
/// same device also sees the onboarding.
class OnboardingStore {
  OnboardingStore(this._prefs);

  final SharedPreferences _prefs;

  static const _completedPrefix = 'onboarding.completed.';
  static const _reminderEnabledKey = 'reminder.enabled';
  static const _reminderHourKey = 'reminder.hour';
  static const _reminderMinuteKey = 'reminder.minute';

  /// Accounts made before this date existed before the onboarding, so they
  /// skip it. Their owners already know the app.
  static final DateTime onboardingLaunchDate = DateTime.utc(2026, 12, 8);

  bool isCompleted(String userId) =>
      _prefs.getBool('$_completedPrefix$userId') ?? false;

  Future<void> markCompleted(String userId) async {
    await _prefs.setBool('$_completedPrefix$userId', true);
    await _prefs.remove('$_stepPrefix$userId');
  }

  static const _stepPrefix = 'onboarding.step.';

  /// The step the user last reached, so a reload resumes there instead of
  /// at step 1.
  int savedStep(String userId) => _prefs.getInt('$_stepPrefix$userId') ?? 0;

  Future<void> saveStep(String userId, int step) =>
      _prefs.setInt('$_stepPrefix$userId', step);

  /// Returns true if the user must see the onboarding.
  bool needsOnboarding({required String userId, DateTime? accountCreatedAt}) {
    if (isCompleted(userId)) return false;
    if (accountCreatedAt != null &&
        accountCreatedAt.toUtc().isBefore(onboardingLaunchDate)) {
      return false;
    }
    return true;
  }

  bool get reminderEnabled => _prefs.getBool(_reminderEnabledKey) ?? false;

  ReminderTime get reminderTime {
    final hour = _prefs.getInt(_reminderHourKey);
    final minute = _prefs.getInt(_reminderMinuteKey);
    if (hour == null || minute == null) return ReminderTime.morningDefault;
    return ReminderTime(hour: hour, minute: minute);
  }

  Future<void> setReminder({
    required bool enabled,
    required ReminderTime time,
  }) async {
    await _prefs.setBool(_reminderEnabledKey, enabled);
    await _prefs.setInt(_reminderHourKey, time.hour);
    await _prefs.setInt(_reminderMinuteKey, time.minute);
  }
}

final onboardingStoreProvider = Provider<OnboardingStore>((ref) {
  return OnboardingStore(ref.watch(sharedPreferencesProvider));
});

/// Increments when the onboarding finishes, so the router runs its redirect
/// again.
final onboardingVersionProvider = StateProvider<int>((ref) => 0);

/// The onboarding key of the demo user, who has no account id.
const String kDemoOnboardingUserId = 'demo';

/// True when demo mode shows the onboarding to a fresh install.
///
/// Widget tests pump the demo app many times and expect Today, so the demo
/// onboarding is off in tests. A test for it overrides this provider.
final demoOnboardingEnabledProvider = Provider<bool>((ref) {
  if (kIsWeb) return true;
  return !Platform.environment.containsKey('FLUTTER_TEST');
});

/// The key that the first-run state of [auth] is stored under.
///
/// A signed-in account uses its user id. Demo mode uses
/// [kDemoOnboardingUserId], so a fresh demo install runs the same first run
/// as a new account. Null when there is no first run to track.
String? onboardingUserKey(AuthState? auth, {required bool demoEnabled}) {
  if (auth == null || !auth.isSignedIn) return null;
  if (auth.userId != null) return auth.userId;
  if (auth.isDemo && demoEnabled) return kDemoOnboardingUserId;
  return null;
}

/// The first-run key of the current user. See [onboardingUserKey].
final onboardingUserKeyProvider = Provider<String?>((ref) {
  return onboardingUserKey(
    ref.watch(authStateProvider).value,
    demoEnabled: ref.watch(demoOnboardingEnabledProvider),
  );
});
