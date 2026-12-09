import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/tasks/local_all_tasks_repository.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/features/today/zombie_task_review_screen.dart';

import '../support_demo_day.dart';

void main() {
  final now = DateTime.now();
  final old = DateTime(now.year, now.month, now.day - 5);

  test('LocalAllTasksRepository.delete removes only that task', () async {
    final entry = demoDay(old, [
      ('Old one', TodayTaskType.mustWin, false),
      ('Keep me', TodayTaskType.niceToDo, false),
    ]);
    SharedPreferences.setMockInitialValues({entry.key: entry.value});
    final prefs = await SharedPreferences.getInstance();
    final repo = LocalAllTasksRepository(prefs);

    final before = await repo.listAll();
    final target = before.items.firstWhere((t) => t.title == 'Old one');
    await repo.delete(ymd: target.ymd, taskId: target.id);

    final after = await repo.listAll();
    expect([for (final t in after.items) t.title], ['Keep me']);
  });

  testWidgets('demo mode: Delete removes the old task', (tester) async {
    final entry = demoDay(old, [('Old one', TodayTaskType.mustWin, false)]);
    SharedPreferences.setMockInitialValues({entry.key: entry.value});
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/tasks/cleanup',
      routes: [
        GoRoute(
          path: '/tasks/cleanup',
          builder: (_, __) => const ZombieTaskReviewScreen(),
        ),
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

    expect(find.text('Review old tasks'), findsOneWidget);
    expect(find.text('Old one'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Nothing left to review.'), findsOneWidget);
    expect(find.text('Tasks not available.'), findsNothing);
    final left = await LocalAllTasksRepository(prefs).listAll();
    expect(left.items, isEmpty);
  });
}
