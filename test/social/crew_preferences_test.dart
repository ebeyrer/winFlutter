import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';

void main() {
  test('load_returns_an_empty_crew_when_nothing_is_saved', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = CrewPreferences(
      await SharedPreferences.getInstance(),
      userId: 'me',
    );

    final choice = await prefs.load();

    expect(choice.memberIds, isEmpty);
    expect(choice.hideTaskName, isFalse);
  });

  test('save_then_load_returns_the_same_choice', () async {
    SharedPreferences.setMockInitialValues({});
    final raw = await SharedPreferences.getInstance();
    final prefs = CrewPreferences(raw, userId: 'me');

    await prefs.save(
      const CrewChoice(memberIds: ['u2', 'u3'], hideTaskName: true),
    );
    final choice = await prefs.load();

    expect(choice.memberIds, ['u2', 'u3']);
    expect(choice.hideTaskName, isTrue);
    expect(raw.getStringList('social.lastCrew.me'), ['u2', 'u3']);
    expect(raw.getBool('social.hideTaskName.me'), isTrue);
  });

  test('a_null_user_id_never_reads_or_writes_the_crew', () async {
    SharedPreferences.setMockInitialValues({
      'social.lastCrew': ['old'],
      'social.hideTaskName': true,
    });
    final raw = await SharedPreferences.getInstance();
    final prefs = CrewPreferences(raw);

    expect((await prefs.load()).memberIds, isEmpty);
    await prefs.save(
      const CrewChoice(memberIds: ['u2'], hideTaskName: false),
    );

    expect(raw.getStringList('social.lastCrew'), ['old']);
    expect(raw.getBool('social.hideTaskName'), isTrue);
    expect(raw.getKeys(), {'social.lastCrew', 'social.hideTaskName'});
  });

  test('user_scoped_key_is_null_with_no_user_id', () {
    expect(userScopedKey('social.pendingEnds', null), isNull);
    expect(userScopedKey('social.pendingEnds', 'u1'), 'social.pendingEnds.u1');
  });
}
