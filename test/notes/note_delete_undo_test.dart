import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/notes/local_notes_repository.dart';
import 'package:win_flutter/data/notes/note.dart';
import 'package:win_flutter/features/notes/note_editor_screen.dart';
import 'package:win_flutter/features/notes/notes_screen.dart';
import 'package:win_flutter/ui/components/undo_snack_bar.dart';

GoRouter _router() => GoRouter(
      initialLocation: '/settings/notes',
      routes: [
        GoRoute(
          path: '/settings/notes',
          builder: (_, __) => const NotesScreen(),
          routes: [
            GoRoute(
              path: ':id',
              builder: (_, state) =>
                  NoteEditorScreen(noteId: state.pathParameters['id'] ?? ''),
            ),
          ],
        ),
      ],
    );

/// Opens the notes list with one saved note, then opens and deletes it.
Future<SharedPreferences> _openAndDelete(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime(2026, 12, 17);
  await LocalNotesRepository(prefs).create(
    Note(
      id: '',
      userId: '',
      title: 'Groceries',
      content: 'Milk',
      type: NoteType.note,
      createdAt: now,
      updatedAt: now,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
      ],
      child: MaterialApp.router(routerConfig: _router()),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('Groceries'));
  await tester.pumpAndSettle();
  expect(find.byType(NoteEditorScreen), findsOneWidget);

  await tester.tap(find.byTooltip('Delete'));
  // Let the editor close, but not the snack bar.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return prefs;
}

void main() {
  testWidgets('delete closes the editor at once, with no dialog',
      (tester) async {
    final prefs = await _openAndDelete(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(NoteEditorScreen), findsNothing);
    expect(find.text('Deleted "Groceries"'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    // The list hides the note, but it is not deleted yet.
    expect(find.text('Groceries'), findsNothing);
    expect(await LocalNotesRepository(prefs).listAll(), hasLength(1));
  });

  testWidgets('Undo keeps the note', (tester) async {
    final prefs = await _openAndDelete(tester);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    // Well past the snack bar time: still nothing is deleted.
    await tester.pump(kUndoSnackBarDuration * 2);
    await tester.pumpAndSettle();

    expect(find.text('Groceries'), findsOneWidget);
    final notes = await LocalNotesRepository(prefs).listAll();
    expect(notes.map((n) => n.title), ['Groceries']);
  });

  testWidgets('the delete is committed when the snack bar closes',
      (tester) async {
    final prefs = await _openAndDelete(tester);

    await tester.pump(kUndoSnackBarDuration);
    await tester.pumpAndSettle();

    expect(find.text('Undo'), findsNothing);
    expect(await LocalNotesRepository(prefs).listAll(), isEmpty);
    expect(find.text('Groceries'), findsNothing);
    expect(find.byKey(const Key('notes_first_run_empty')), findsOneWidget);
  });
}
