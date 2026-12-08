import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/today/reflection_field_sync.dart';

void main() {
  test('a_server_value_during_an_unedited_focus_is_not_overwritten', () {
    final sync = ReflectionFieldSync()..onFocusGained('old note');

    // The server sends a newer note while the field has the focus.
    final action = sync.onBlur(fieldText: 'old note', latest: 'new note');

    expect(action, isA<ReflectionShowLatest>());
    expect((action as ReflectionShowLatest).text, 'new note');
  });

  test('an_edit_after_the_focus_gain_is_saved', () {
    final sync = ReflectionFieldSync()..onFocusGained('old note');

    final action = sync.onBlur(fieldText: 'my edit', latest: 'new note');

    expect(action, isA<ReflectionSave>());
    expect((action as ReflectionSave).text, 'my edit');
  });

  test('no_change_and_no_new_value_does_nothing', () {
    final sync = ReflectionFieldSync()..onFocusGained('note');

    expect(
      sync.onBlur(fieldText: 'note', latest: 'note'),
      isA<ReflectionKeep>(),
    );
  });

  test('each_focus_gets_a_new_baseline', () {
    final sync = ReflectionFieldSync()..onFocusGained('a');
    sync.onBlur(fieldText: 'b', latest: 'a');

    sync.onFocusGained('b');
    final action = sync.onBlur(fieldText: 'b', latest: 'c');

    expect(action, isA<ReflectionShowLatest>());
  });
}
