import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_providers.dart' show socialUserIdProvider;

/// Returns the SharedPreferences key of [base] for one user.
///
/// The crew state of one user is not visible to a different user on the same
/// device. With no user id, the key is null. Then the callers do not read or
/// write the value. A shared key for all users does not exist.
String? userScopedKey(String base, String? userId) =>
    userId == null ? null : '$base.$userId';

/// The crew for one focus session.
///
/// An empty [memberIds] list is valid. Then no crew session starts.
class CrewChoice {
  const CrewChoice({required this.memberIds, required this.hideTaskName});

  static const CrewChoice none =
      CrewChoice(memberIds: <String>[], hideTaskName: false);

  final List<String> memberIds;
  final bool hideTaskName;
}

/// Keeps the last crew choice of one user on the device.
class CrewPreferences {
  CrewPreferences(this._prefs, {String? userId}) : _userId = userId;

  static const String lastCrewKey = 'social.lastCrew';
  static const String hideTaskNameKey = 'social.hideTaskName';

  final SharedPreferences _prefs;
  final String? _userId;

  String? get _lastCrewKey => userScopedKey(lastCrewKey, _userId);
  String? get _hideTaskNameKey => userScopedKey(hideTaskNameKey, _userId);

  /// Returns [CrewChoice.none] if no user is signed in.
  Future<CrewChoice> load() async {
    final crewKey = _lastCrewKey;
    final hideKey = _hideTaskNameKey;
    if (crewKey == null || hideKey == null) return CrewChoice.none;
    return CrewChoice(
      memberIds: List.unmodifiable(_prefs.getStringList(crewKey) ?? []),
      hideTaskName: _prefs.getBool(hideKey) ?? false,
    );
  }

  /// Does nothing if no user is signed in.
  Future<void> save(CrewChoice choice) async {
    final crewKey = _lastCrewKey;
    final hideKey = _hideTaskNameKey;
    if (crewKey == null || hideKey == null) return;
    await _prefs.setStringList(crewKey, List.of(choice.memberIds));
    await _prefs.setBool(hideKey, choice.hideTaskName);
  }
}

final crewPreferencesProvider = Provider<CrewPreferences>((ref) {
  return CrewPreferences(
    ref.watch(sharedPreferencesProvider),
    userId: ref.watch(socialUserIdProvider),
  );
});

/// The crew that the UI chose for the next focus session.
///
/// The crew session service reads this value at start and then clears it.
/// If it is null, the service uses the last saved crew (remote start).
/// A user change clears it.
final pendingCrewChoiceProvider = StateProvider<CrewChoice?>((ref) {
  ref.watch(socialUserIdProvider);
  return null;
});
