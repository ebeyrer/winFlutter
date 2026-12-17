import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/features/rollups/progress_stats.dart';
import 'package:win_flutter/features/rollups/rollups_screen.dart';
import 'package:win_flutter/features/score/day_score.dart';
import 'package:win_flutter/features/today/today_models.dart';

import '../support_demo_day.dart';

DayResult _r(DateTime d, bool won) => DayResult(
      userId: 'u',
      date: d,
      won: won,
      mustWinsTotal: 1,
      mustWinsDone: won ? 1 : 0,
    );

Future<void> _pumpView(WidgetTester tester, ProgressStats stats) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ProgressView(stats: stats)),
      ),
    ),
  );
}

void main() {
  final today = DateTime(2026, 12, 8);

  testWidgets('new user sees the empty state and the year grid',
      (tester) async {
    await _pumpView(
      tester,
      computeProgress(
        today: today,
        todayTally: const DayTally(total: 0, done: 0),
        settled: const [],
      ),
    );
    expect(find.text('Your first W shows here.'), findsOneWidget);
    expect(find.text('Current streak'), findsNothing);
    expect(find.text('Today: no Must-Wins yet.'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Year 2026. 0 W, 0 L. Day 342 of 365.'),
      findsOneWidget,
    );
  });

  testWidgets('a user with only Ls sees a first goal, not a 0 streak',
      (tester) async {
    await _pumpView(
      tester,
      computeProgress(
        today: today,
        todayTally: const DayTally(total: 1, done: 0),
        settled: [_r(DateTime(2026, 12, 7), false)],
      ),
    );
    expect(find.text(kFirstStreakText), findsOneWidget);
    expect(
      find.bySemanticsLabel('Current streak: $kFirstStreakText'),
      findsOneWidget,
    );
    expect(find.text(kNoStreakText), findsNothing);
  });

  testWidgets('shows streaks and W-L records', (tester) async {
    await _pumpView(
      tester,
      computeProgress(
        today: today,
        todayTally: const DayTally(total: 3, done: 1),
        settled: [
          _r(DateTime(2026, 12, 7), true),
          _r(DateTime(2026, 12, 6), true),
          _r(DateTime(2026, 12, 5), false),
          _r(DateTime(2026, 11, 2), true),
          _r(DateTime(2026, 11, 3), true),
          _r(DateTime(2026, 11, 4), true),
        ],
      ),
    );
    expect(find.bySemanticsLabel('Current streak: 2 days'), findsOneWidget);
    expect(find.bySemanticsLabel('Best streak: 3 days'), findsOneWidget);
    expect(
      find.bySemanticsLabel('This month: 2 W, 1 L. 67% won.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('This year: 5 W, 1 L. 83% won.'),
      findsOneWidget,
    );
    expect(find.text('Today: 1 of 3 Must-Wins done.'), findsOneWidget);
  });

  testWidgets('demo mode derives results from local tasks', (tester) async {
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day);
    DateTime ago(int n) => DateTime(d.year, d.month, d.day - n);
    SharedPreferences.setMockInitialValues(
      Map.fromEntries([
        demoDay(d, [('Today', TodayTaskType.mustWin, true)]),
        demoDay(ago(1), [('A', TodayTaskType.mustWin, true)]),
        demoDay(ago(2), [('B', TodayTaskType.mustWin, true)]),
        demoDay(ago(3), [
          ('C', TodayTaskType.mustWin, true),
          ('D', TodayTaskType.mustWin, false),
        ]),
        // Nice-to-Dos do not make a result.
        demoDay(ago(4), [('E', TodayTaskType.niceToDo, false)]),
      ]),
    );
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          envProvider.overrideWithValue(
            Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
          ),
        ],
        child: const MaterialApp(home: RollupsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Progress'), findsOneWidget);
    expect(find.bySemanticsLabel('Current streak: 3 days'), findsOneWidget);
    expect(find.bySemanticsLabel('Best streak: 3 days'), findsOneWidget);
    expect(find.text('Today: W. All Must-Wins are done.'), findsOneWidget);
  });
}
