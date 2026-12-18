import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/review/close_day_screen.dart';
import 'package:win_flutter/features/review/review_plan.dart';
import 'package:win_flutter/features/today/today_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';
import 'package:win_flutter/ui/dusk_drift_background.dart';
import 'package:win_flutter/utils/ymd_utils.dart';

import '../ui_audit/audit_harness.dart';

final now = DateTime.now();
final today = formatYmd(now);
final tomorrow = formatYmd(DateTime(now.year, now.month, now.day + 1));

Task task(String name, {bool nice = false, bool done = false}) => Task(
      id: name,
      title: name,
      type: nice ? TaskType.niceToDo : TaskType.mustWin,
      date: today,
      completed: done,
      inProgress: false,
      createdAt: now,
    );

void main() {
  test('carry keeps existing choices, skips duplicates and caps Must-Wins', () {
    final plan = ReviewPlan([
      task('a'),
      task('b'),
      task('C'),
      task('done', done: true),
      task('extra', nice: true),
    ], [
      task('c'),
      task('d'),
    ]);
    expect(plan.count, 3);
    expect(plan.items.map((i) => i.title), ['c', 'd', 'a', 'b', 'extra']);
    expect(plan.add('f'), isNotNull);
    plan.dropAll();
    expect(plan.items.length, 2);
    expect(plan.add(' C '), isNotNull);
    expect(plan.add(' f '), isNull);
    plan.carryAll();
    expect(plan.count, 3);
    expect(plan.items.last.mustWin, isFalse);
  });

  test('individual removal can be undone without duplicating a typed task', () {
    final plan = ReviewPlan([task('Walk'), task('Read', nice: true)], []);
    plan.remove(plan.items.first);
    expect(plan.valid, isFalse);
    expect(plan.add('walk'), isNull);
    plan.carryAll();
    expect(plan.items.length, 2);
    expect(plan.valid, isTrue);
  });

  for (final dark in [false, true]) {
    testWidgets('Close the day respects Reduce Motion (dark = $dark)',
        (tester) async {
      await tester.pumpWidget(
        await auditScope(
          dark: dark,
          child: themedScreen(const CloseDayScreen(), dark: dark),
        ),
      );
      await settle(tester);
      final background = find.byType(DuskDriftBackground);
      expect(background, findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);

      reduceMotion(tester);
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      final fades = tester.widgetList<FadeTransition>(
        find.descendant(
          of: background,
          matching: find.byType(FadeTransition),
        ),
      );
      expect(
        fades.take(2).map((fade) => fade.opacity.value),
        [closeTo(.5, .001), closeTo(.5, .001)],
      );
    });
  }

  for (final drop in [false, true]) {
    testWidgets('review saves the plan and reflection, drop = $drop',
        (tester) async {
      reduceMotion(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final day = TodayDayData.empty(today).copyWith(
        tasks: [
          task('Draft'),
          task('Read', nice: true),
          task('Run', done: drop),
        ],
        reflection: 'First line',
      );
      final router = GoRouter(
        initialLocation: drop ? '/today' : '/close',
        routes: [
          GoRoute(
            path: '/close',
            builder: (context, state) => const CloseDayScreen(),
          ),
          GoRoute(
            path: '/today',
            builder: (context, state) => const Scaffold(body: Text('Home')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        await auditScope(
          prefs: {'today_day_$today': day.toJsonString()},
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      if (drop) {
        unawaited(router.push<void>('/close'));
        await tester.pumpAndSettle();
      }
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CloseDayScreen)),
      );
      expect(find.bySemanticsLabel('Loss'), findsOneWidget);
      expect(find.text('First line'), findsOneWidget);
      if (drop) {
        await tester.ensureVisible(find.text('Drop all'));
        await tester.tap(find.text('Drop all'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Call Sam');
      }
      await tester.enterText(
        find.byType(TextField).last,
        'Tomorrow I start early.',
      );
      final confirm = find.text('Confirm L & finish');
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      final saved = container.read(todayControllerProvider(today));
      expect(saved.reflection, 'Tomorrow I start early.');
      expect(saved.tasks.length, 3);
      final tasks = container.read(todayControllerProvider(tomorrow)).tasks;
      expect(
        tasks.map((t) => t.title),
        unorderedEquals(drop ? ['Call Sam'] : ['Draft', 'Read', 'Run']),
      );
      if (!drop) {
        expect(
          tasks.firstWhere((t) => t.title == 'Read').type,
          TaskType.niceToDo,
        );
      }
    });
  }
}

void reduceMotion(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}
