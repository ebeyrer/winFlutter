import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';

void main() {
  test('load_returns_an_empty_crew_when_nothing_is_saved', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = CrewPreferences(await SharedPreferences.getInstance());

    final choice = await prefs.load();

    expect(choice.memberIds, isEmpty);
    expect(choice.hideTaskName, isFalse);
  });

  test('save_then_load_returns_the_same_choice', () async {
    SharedPreferences.setMockInitialValues({});
    final raw = await SharedPreferences.getInstance();
    final prefs = CrewPreferences(raw);

    await prefs.save(
      const CrewChoice(memberIds: ['u2', 'u3'], hideTaskName: true),
    );
    final choice = await prefs.load();

    expect(choice.memberIds, ['u2', 'u3']);
    expect(choice.hideTaskName, isTrue);
    expect(raw.getStringList('social.lastCrew'), ['u2', 'u3']);
    expect(raw.getBool('social.hideTaskName'), isTrue);
  });
}
