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

/// The same note routes as the app router.
GoRouter _router() => GoRouter(
      initialLocation: '/settings/notes',
      routes: [
        GoRoute(
          path: '/settings/notes',
          builder: (_, __) => const NotesScreen(),
          routes: [
            GoRoute(
              path: 'new',
              builder: (_, state) => NoteEditorScreen(
                noteId: '',
                initialType: NoteType.fromDb(
                  state.uri.queryParameters['type'] ?? 'note',
                ),
              ),
            ),
            GoRoute(
              path: ':id',
              builder: (_, state) =>
                  NoteEditorScreen(noteId: state.pathParameters['id'] ?? ''),
            ),
          ],
        ),
      ],
    );

Future<(SharedPreferences, GoRouter)> _pump(
  WidgetTester tester, {
  List<String> existing = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  for (final title in existing) {
    await LocalNotesRepository(prefs).create(
      Note(
        id: '',
        userId: '',
        title: title,
        content: '',
        type: NoteType.note,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
  }
  final router = _router();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return (prefs, router);
}

Future<void> _back(WidgetTester tester, GoRouter router) async {
  router.pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('new note opens the editor with no type dialog', (tester) async {
    final (prefs, _) = await _pump(tester);

    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(NoteEditorScreen), findsOneWidget);
    // A draft is not in the repository before the user types.
    expect(await LocalNotesRepository(prefs).listAll(), isEmpty);
  });

  testWidgets('an empty new note is discarded on back', (tester) async {
    final (prefs, router) = await _pump(tester);

    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await _back(tester, router);

    expect(find.byType(NotesScreen), findsOneWidget);
    expect(find.byKey(const Key('notes_first_run_empty')), findsOneWidget);
    expect(await LocalNotesRepository(prefs).listAll(), isEmpty);
  });

  testWidgets('a typed note is saved and shows in the list', (tester) async {
    final (prefs, router) = await _pump(tester);

    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'Groceries',
    );
    // Back before the save timer fires. The exit work saves the note.
    await _back(tester, router);
    await tester.pumpAndSettle();

    final notes = await LocalNotesRepository(prefs).listAll();
    expect(notes.map((n) => n.title), ['Groceries']);
    expect(notes.single.type, NoteType.note);
    expect(find.text('Groceries'), findsOneWidget);
  });

  testWidgets('a note that the user clears again is deleted on back',
      (tester) async {
    final (prefs, router) = await _pump(tester);

    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    final title = find.widgetWithText(TextField, 'Title');
    await tester.enterText(title, 'Temp');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(await LocalNotesRepository(prefs).listAll(), hasLength(1));

    await tester.enterText(title, '');
    await _back(tester, router);
    await tester.pumpAndSettle();

    expect(await LocalNotesRepository(prefs).listAll(), isEmpty);
  });

  testWidgets('the type selector changes the type of the note', (tester) async {
    final (prefs, router) = await _pump(tester);

    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Project'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Ship');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await _back(tester, router);

    final notes = await LocalNotesRepository(prefs).listAll();
    expect(notes.single.type, NoteType.project);
  });

  testWidgets('a new note takes the type of the active filter', (tester) async {
    // The filters show once the user has a note.
    final (prefs, router) = await _pump(tester, existing: ['Older note']);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Inbox'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Idea');
    await _back(tester, router);
    await tester.pumpAndSettle();

    final notes = await LocalNotesRepository(prefs).listAll();
    expect(notes.singleWhere((n) => n.title == 'Idea').type, NoteType.inbox);
    expect(find.text('Idea'), findsOneWidget);
  });

  testWidgets('the list has pull-to-refresh and no Refresh button',
      (tester) async {
    await _pump(tester);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    expect(find.byTooltip('Refresh'), findsNothing);
  });
}
