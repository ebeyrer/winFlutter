import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;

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

/// Keeps the last crew choice on the device.
class CrewPreferences {
  CrewPreferences(this._prefs);

  static const String lastCrewKey = 'social.lastCrew';
  static const String hideTaskNameKey = 'social.hideTaskName';

  final SharedPreferences _prefs;

  Future<CrewChoice> load() async {
    return CrewChoice(
      memberIds: List.unmodifiable(_prefs.getStringList(lastCrewKey) ?? []),
      hideTaskName: _prefs.getBool(hideTaskNameKey) ?? false,
    );
  }

  Future<void> save(CrewChoice choice) async {
    await _prefs.setStringList(lastCrewKey, List.of(choice.memberIds));
    await _prefs.setBool(hideTaskNameKey, choice.hideTaskName);
  }
}

final crewPreferencesProvider = Provider<CrewPreferences>((ref) {
  return CrewPreferences(ref.watch(sharedPreferencesProvider));
});

/// The crew that the UI chose for the next focus session.
///
/// The crew session service reads this value at start and then clears it.
/// If it is null, the service uses the last saved crew (remote start).
final pendingCrewChoiceProvider = StateProvider<CrewChoice?>((ref) => null);
