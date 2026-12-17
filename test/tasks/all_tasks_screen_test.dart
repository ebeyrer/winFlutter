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
import 'package:win_flutter/features/tasks/all_tasks_screen.dart';
import 'package:win_flutter/ui/components/skeleton.dart';

/// A repository that fails until [fail] is false.
class _FakeRepo implements AllTasksRepository {
  bool fail = false;
  int calls = 0;

  /// When set, the first page waits for this before it returns.
  Completer<void>? gate;

  @override
  Future<PaginatedResult<AllTask>> listAll({
    int limit = 50,
    String? cursor,
  }) async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('offline');
    return const PaginatedResult(items: [], hasMore: false, nextCursor: null);
  }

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
    expect(find.text('No tasks yet'), findsOneWidget);
  });

  testWidgets('an empty first page shows the empty state, not a spinner',
      (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('No tasks yet'), findsOneWidget);
    expect(
      find.text('Tasks you add here or on Today show here.'),
      findsOneWidget,
    );

    // The CTA opens the quick-add sheet in place. It does not go to Today.
    await tester.ensureVisible(find.text('Add a task'));
    await tester.tap(find.text('Add a task'));
    await tester.pumpAndSettle();
    expect(find.text('Today page'), findsNothing);
    expect(find.byKey(const Key('taskQuickAdd.title')), findsOneWidget);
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
    expect(find.text('No tasks yet'), findsOneWidget);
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
    expect(find.text('No tasks yet'), findsOneWidget);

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
    expect(find.text('No tasks yet'), findsNothing);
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
