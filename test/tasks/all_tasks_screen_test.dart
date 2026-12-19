import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/paginated_result.dart';
import 'package:win_flutter/data/tasks/all_tasks_models.dart';
import 'package:win_flutter/data/tasks/all_tasks_providers.dart';
import 'package:win_flutter/data/tasks/all_tasks_repository.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/tasks/all_tasks_screen.dart';
import 'package:win_flutter/ui/components/skeleton.dart';

/// A repository that fails until [fail] is false. It serves [pages] one
/// page per call; the cursor is the index of the next page.
class _FakeRepo implements AllTasksRepository, BulkTaskMover {
  final moves = <List<String>>[];

  @override
  Future<Set<String>> moveAndReopen(List<String> ids, String ymd) async {
    moves.add(ids);
    return ids.toSet();
  }

  _FakeRepo({this.pages = const [[]]});

  final List<List<AllTask>> pages;
  bool fail = false;
  int calls = 0;

  /// When set, the first page waits for this before it returns.
  Completer<void>? gate;

  @override
  Future<PaginatedResult<AllTask>> listAll({
    int limit = 50,
    String? cursor,
    String? fromYmd,
    String? throughYmd,
  }) async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('offline');
    final index = cursor == null ? 0 : int.parse(cursor);
    final hasMore = index + 1 < pages.length;
    return PaginatedResult(
      items: pages[index],
      hasMore: hasMore,
      nextCursor: hasMore ? '${index + 1}' : null,
    );
  }

  @override
  Future<void> moveToDate({
    required String fromYmd,
    required String toYmd,
    required String taskId,
    required bool resetCompleted,
  }) async =>
      throw StateError('offline');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  _FakeRepo repo, {
  bool settle = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    initialLocation: '/tasks',
    routes: [
      GoRoute(path: '/tasks', builder: (_, __) => const AllTasksScreen()),
      GoRoute(path: '/today', builder: (_, __) => const Text('Today page')),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
        allTasksRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

void main() {
  testWidgets('the server moves the selection in one call', (tester) async {
    final repo = _FakeRepo(
      pages: [
        [
          for (final id in ['a', 'b'])
            AllTask(
              id: id,
              title: 'Move $id',
              type: TaskType.mustWin,
              ymd: '2026-01-01',
              goalYmd: null,
              completed: false,
              inProgress: false,
              createdAtMs: 1,
            ),
        ]
      ],
    );
    await _pump(tester, repo);
    await tester.tap(find.byTooltip('Select'));
    await tester.pumpAndSettle();
    for (final id in ['a', 'b']) {
      await tester.ensureVisible(find.text('Move $id'));
      await tester.tap(find.text('Move $id'));
      await tester.pumpAndSettle();
    }
    final move = find.text('Move to Today (2)');
    await tester.ensureVisible(move);
    await tester.tap(move);
    await tester.pumpAndSettle();
    expect(repo.moves.single, unorderedEquals(['a', 'b']));
  });

  testWidgets('a failed move leaves the task visible', (tester) async {
    const task = AllTask(
      id: 'a',
      title: 'Write report',
      type: TaskType.mustWin,
      ymd: '2026-01-01',
      goalYmd: null,
      completed: false,
      inProgress: false,
      createdAtMs: 1,
    );
    await _pump(
      tester,
      _FakeRepo(
        pages: [
          [task],
        ],
      ),
    );
    await tester.ensureVisible(find.byTooltip('More'));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Today'));
    await tester.pumpAndSettle();
    expect(find.text('Could not update task.'), findsOneWidget);
    expect(find.text('Write report'), findsOneWidget);
  });

  testWidgets('the first load shows a task-shaped skeleton, not a spinner',
      (tester) async {
    final repo = _FakeRepo()..gate = Completer<void>();
    await _pump(tester, repo, settle: false);
    // The skeleton pulses forever, so pump frames instead of settling.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(SkeletonTaskList), findsOneWidget);
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    repo.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SkeletonTaskList), findsNothing);
    expect(find.byKey(const Key('tasks_first_run_empty')), findsOneWidget);
  });

  testWidgets('an empty first page shows the empty state, not a spinner',
      (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Every task, in one place'), findsOneWidget);
    // A user with no tasks has nothing to search or filter.
    expect(find.text('Search tasks'), findsNothing);
    expect(find.text('Completed'), findsNothing);

    // The CTA opens the quick-add sheet in place. It does not go to Today.
    await tester.ensureVisible(find.text('Add your first task'));
    await tester.tap(find.text('Add your first task'));
    await tester.pumpAndSettle();
    expect(find.text('Today page'), findsNothing);
    expect(find.byKey(const Key('taskQuickAdd.title')), findsOneWidget);
  });

  testWidgets('a search loads later pages before it says nothing matches',
      (tester) async {
    AllTask task(String id, String title) => AllTask(
          id: id,
          title: title,
          type: TaskType.mustWin,
          ymd: '2026-01-01',
          goalYmd: null,
          completed: false,
          inProgress: false,
          createdAtMs: 1,
        );
    // The first page fills the screen, so no scroll loads the next one.
    final repo = _FakeRepo(
      pages: [
        [for (var i = 0; i < 30; i++) task('a$i', 'Water plants $i')],
        [task('b', 'Pay rent')],
        [task('c', 'Book dentist')],
      ],
    );
    await _pump(tester, repo);
    expect(find.text('Book dentist'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'dentist');
    await tester.pumpAndSettle();

    expect(find.text('Book dentist'), findsOneWidget);
    expect(find.text('Nothing matches'), findsNothing);

    // Every page is loaded now: a search with no match says so.
    await tester.enterText(find.byType(TextField).first, 'taxes');
    await tester.pumpAndSettle();

    expect(find.text('Nothing matches'), findsOneWidget);
  });

  testWidgets('a failed load shows an error with Retry', (tester) async {
    final repo = _FakeRepo()..fail = true;
    await _pump(tester, repo);

    expect(find.text('Couldn’t load tasks'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    repo.fail = false;
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Every task, in one place'), findsOneWidget);
  });

  testWidgets('quick add creates a task and the list shows it', (tester) async {
    // Use the real local repository (demo mode), so the sheet and the list
    // use the same storage as Today.
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/tasks',
      routes: [
        GoRoute(path: '/tasks', builder: (_, __) => const AllTasksScreen()),
      ],
    );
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
    expect(find.text('Every task, in one place'), findsOneWidget);

    await tester.tap(find.byTooltip('Add task'));
    await tester.pumpAndSettle();

    // Date defaults to today. Choose Nice-to-Do.
    expect(find.text('Today'), findsWidgets);
    await tester.enterText(
      find.byKey(const Key('taskQuickAdd.title')),
      'Buy stamps',
    );
    await tester.tap(find.text('Nice-to-Do').last);
    await tester.pump();
    await tester.tap(find.byKey(const Key('taskQuickAdd.submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('taskQuickAdd.title')), findsNothing);
    expect(find.text('Nice-to-Do added'), findsOneWidget);
    expect(find.text('Buy stamps'), findsOneWidget);
    expect(find.text('Every task, in one place'), findsNothing);
  });

  testWidgets('pull to refresh loads the list again', (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);
    final before = repo.calls;
    expect(find.byTooltip('Refresh'), findsNothing);

    await tester.fling(
      find.byType(ListView).first,
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(repo.calls, greaterThan(before));
  });
}
