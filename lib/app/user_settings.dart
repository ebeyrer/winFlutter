import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme.dart';

enum OneHandModeHand {
  left,
  right;

  static OneHandModeHand fromString(String? raw) {
    return OneHandModeHand.values.firstWhere(
      (v) => v.name == raw,
      orElse: () => OneHandModeHand.right,
    );
  }
}

@immutable
class UserSettings {
  const UserSettings({
    required this.dumbPhoneOnboardingComplete,
    required this.oneHandModeEnabled,
    required this.oneHandModeHand,
    required this.disableHorizontalScreenPadding,
  });

  /// Whether the user has completed the Dumb Phone Mode onboarding flow.
  final bool dumbPhoneOnboardingComplete;
  final bool oneHandModeEnabled;
  final OneHandModeHand oneHandModeHand;
  final bool disableHorizontalScreenPadding;

  UserSettings copyWith({
    bool? dumbPhoneOnboardingComplete,
    bool? oneHandModeEnabled,
    OneHandModeHand? oneHandModeHand,
    bool? disableHorizontalScreenPadding,
  }) {
    return UserSettings(
      dumbPhoneOnboardingComplete:
          dumbPhoneOnboardingComplete ?? this.dumbPhoneOnboardingComplete,
      oneHandModeEnabled: oneHandModeEnabled ?? this.oneHandModeEnabled,
      oneHandModeHand: oneHandModeHand ?? this.oneHandModeHand,
      disableHorizontalScreenPadding:
          disableHorizontalScreenPadding ?? this.disableHorizontalScreenPadding,
    );
  }
}

final userSettingsControllerProvider =
    StateNotifierProvider<UserSettingsController, UserSettings>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return UserSettingsController(prefs);
});

class UserSettingsController extends StateNotifier<UserSettings> {
  UserSettingsController(this._prefs)
      : super(
          UserSettings(
            dumbPhoneOnboardingComplete:
                _prefs.getBool(_kDumbPhoneOnboardingComplete) ?? false,
            oneHandModeEnabled: _prefs.getBool(_kOneHandModeEnabled) ?? false,
            oneHandModeHand: OneHandModeHand.fromString(
              _prefs.getString(_kOneHandModeHand),
            ),
            disableHorizontalScreenPadding:
                _prefs.getBool(_kDisableHorizontalScreenPadding) ?? false,
          ),
        );

  final SharedPreferences _prefs;

  static const _kDumbPhoneOnboardingComplete =
      'settings_dumb_phone_onboarding_complete_v1';
  static const _kOneHandModeEnabled = 'settings_one_hand_mode_enabled';
  static const _kOneHandModeHand = 'settings_one_hand_mode_hand';
  static const _kDisableHorizontalScreenPadding =
      'settings_disable_horizontal_screen_padding';

  Future<void> setDumbPhoneOnboardingComplete(bool complete) async {
    state = state.copyWith(dumbPhoneOnboardingComplete: complete);
    await _prefs.setBool(_kDumbPhoneOnboardingComplete, complete);
  }

  Future<void> setOneHandModeEnabled(bool enabled) async {
    state = state.copyWith(oneHandModeEnabled: enabled);
    await _prefs.setBool(_kOneHandModeEnabled, enabled);
  }

  Future<void> setOneHandModeHand(OneHandModeHand hand) async {
    state = state.copyWith(oneHandModeHand: hand);
    await _prefs.setString(_kOneHandModeHand, hand.name);
  }

  Future<void> setDisableHorizontalScreenPadding(bool disabled) async {
    state = state.copyWith(disableHorizontalScreenPadding: disabled);
    await _prefs.setBool(_kDisableHorizontalScreenPadding, disabled);
  }
}
