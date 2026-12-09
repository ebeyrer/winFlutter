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

/// A repository that fails until [fail] is false.
class _FakeRepo implements AllTasksRepository {
  bool fail = false;
  int calls = 0;

  @override
  Future<PaginatedResult<AllTask>> listAll({
    int limit = 50,
    String? cursor,
  }) async {
    calls++;
    if (fail) throw StateError('offline');
    return const PaginatedResult(items: [], hasMore: false, nextCursor: null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester tester, _FakeRepo repo) async {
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
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an empty first page shows the empty state, not a spinner',
      (tester) async {
    final repo = _FakeRepo();
    await _pump(tester, repo);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('No tasks yet'), findsOneWidget);
    expect(find.text('Tasks you plan on Today show here.'), findsOneWidget);

    await tester.ensureVisible(find.text('Add a task'));
    await tester.tap(find.text('Add a task'));
    await tester.pumpAndSettle();
    expect(find.text('Today page'), findsOneWidget);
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
}
