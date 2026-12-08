import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/notes/local_notes_repository.dart';
import 'package:win_flutter/data/notes/note.dart';

Note _draft(String title, {String content = ''}) => Note(
      id: '',
      userId: '',
      title: title,
      content: content,
      type: NoteType.note,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  test('create, list, update, pin, archive, search and delete', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var clock = DateTime(2026, 12, 8, 9);
    final repo = LocalNotesRepository(prefs, now: () => clock);

    final a = await repo.create(_draft('Groceries', content: 'milk, eggs'));
    clock = clock.add(const Duration(minutes: 1));
    final b = await repo.create(_draft('Plan'));
    expect(a.id, isNotEmpty);
    expect(a.id, isNot(b.id));

    // Newest first.
    expect([for (final n in await repo.listAll()) n.title], ['Plan', 'Groceries']);

    clock = clock.add(const Duration(minutes: 1));
    await repo.update(a.copyWith(content: 'milk, eggs, bread'));
    expect((await repo.getById(a.id))!.content, 'milk, eggs, bread');

    await repo.togglePinned(b.id);
    expect([for (final n in await repo.listAll(pinned: true)) n.id], [b.id]);

    expect([for (final n in await repo.search('BREAD')) n.id], [a.id]);

    await repo.archive(a.id);
    expect([for (final n in await repo.listAll(archived: true)) n.id], [a.id]);

    await repo.delete(b.id);
    expect(await repo.getById(b.id), isNull);

    // The notes stay after a new repository reads the same prefs.
    final again = LocalNotesRepository(prefs);
    expect((await again.getById(a.id))?.title, 'Groceries');
  });
}
