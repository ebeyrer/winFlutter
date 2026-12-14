import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/features/rollups/progress_stats.dart';
import 'package:win_flutter/features/score/day_score.dart';

DayResult _r(DateTime d, bool won) => DayResult(
      userId: 'u',
      date: d,
      won: won,
      mustWinsTotal: 1,
      mustWinsDone: won ? 1 : 0,
    );

void main() {
  group('bestStreak', () {
    test('is 0 with no wins', () {
      expect(bestStreak({}), 0);
      expect(bestStreak({DateTime(2026, 1, 1): false}), 0);
    });

    test('finds the longest run of wins in a row', () {
      final results = {
        DateTime(2026, 1, 1): true,
        DateTime(2026, 1, 2): true,
        DateTime(2026, 1, 3): false,
        DateTime(2026, 1, 4): true,
        DateTime(2026, 1, 5): true,
        DateTime(2026, 1, 6): true,
        // A gap with no result (no plan, or away) is neutral.
        DateTime(2026, 1, 8): true,
      };
      expect(bestStreak(results), 4);
    });

    test('a 7-day gap joins two runs, an 8-day gap splits them', () {
      expect(
        bestStreak({
          DateTime(2026, 1, 1): true,
          DateTime(2026, 1, 2): true,
          // 7 days with no plan: Jan 3..9.
          DateTime(2026, 1, 10): true,
        }),
        3,
      );
      expect(
        bestStreak({
          DateTime(2026, 1, 1): true,
          DateTime(2026, 1, 2): true,
          // 8 days with no plan: Jan 3..10.
          DateTime(2026, 1, 11): true,
        }),
        2,
      );
    });

    test('counts across a month and a DST change', () {
      final results = {
        for (var d = DateTime(2026, 3, 1);
            d.isBefore(DateTime(2026, 4, 3));
            d = DateTime(d.year, d.month, d.day + 1))
          d: true,
      };
      expect(bestStreak(results), 33);
    });
  });

  group('computeProgress', () {
    final today = DateTime(2026, 12, 8);

    test('back after 8+ days away: streak 0, best keeps the old run, no L',
        () {
      final s = computeProgress(
        today: today,
        todayTally: const DayTally(total: 0, done: 0),
        settled: [
          for (var d = 20; d <= 25; d++) _r(DateTime(2026, 11, d), true),
        ],
      );
      expect(s.currentStreak, 0);
      expect(s.bestStreak, 6);
      expect(s.monthLosses, 0);
      expect(s.yearLosses, 0);
      for (var d = 26; d <= 30; d++) {
        expect(s.stateOf(DateTime(2026, 11, d)), DayState.noPlan);
      }
    });

    test('counts month and year W and L', () {
      final s = computeProgress(
        today: today,
        todayTally: const DayTally(total: 0, done: 0),
        settled: [
          _r(DateTime(2026, 12, 7), true),
          _r(DateTime(2026, 12, 6), false),
          _r(DateTime(2026, 12, 1), true),
          _r(DateTime(2026, 11, 30), true),
          _r(DateTime(2026, 6, 1), false),
          // Last year: not in the year counts.
          _r(DateTime(2025, 12, 31), true),
        ],
      );
      expect(s.monthWins, 2);
      expect(s.monthLosses, 1);
      expect(s.yearWins, 3);
      expect(s.yearLosses, 2);
      expect(s.currentStreak, 1);
      expect(s.bestStreak, 2);
      expect(ProgressStats.winRate(s.yearWins, s.yearLosses), 60);
      expect(s.isEmpty, isFalse);
    });

    test('a won today counts; an open today is not an L', () {
      final won = computeProgress(
        today: today,
        todayTally: const DayTally(total: 2, done: 2),
        settled: [_r(DateTime(2026, 12, 7), true)],
      );
      expect(won.monthWins, 2);
      expect(won.monthLosses, 0);
      expect(won.currentStreak, 2);
      expect(won.bestStreak, 2);
      expect(won.stateOf(today), DayState.won);

      final open = computeProgress(
        today: today,
        todayTally: const DayTally(total: 2, done: 1),
        settled: const [],
      );
      expect(open.monthLosses, 0);
      expect(open.stateOf(today), DayState.open);
      expect(open.isEmpty, isTrue);
    });

    test('local yesterday fills the gap before the server settles it', () {
      final s = computeProgress(
        today: today,
        todayTally: const DayTally(total: 0, done: 0),
        settled: const [],
        yesterday: const DayTally(total: 1, done: 0),
      );
      expect(s.monthLosses, 1);
      expect(s.stateOf(DateTime(2026, 12, 7)), DayState.lost);
      expect(s.stateOf(DateTime(2026, 12, 6)), DayState.noPlan);
    });

    test('win rate is null with no results', () {
      expect(ProgressStats.winRate(0, 0), isNull);
      expect(ProgressStats.winRate(1, 2), 33);
    });
  });

  test('localDayResults keeps only past days with Must-Wins', () {
    final results = localDayResults(
      today: DateTime(2026, 12, 8),
      mustWinsByDay: {
        DateTime(2026, 12, 6): const DayTally(total: 2, done: 2),
        DateTime(2026, 12, 7): const DayTally(total: 2, done: 1),
        DateTime(2026, 12, 5): const DayTally(total: 0, done: 0),
        DateTime(2026, 12, 8): const DayTally(total: 1, done: 1),
      },
    );
    expect(results, hasLength(2));
    final byDay = {for (final r in results) r.date.day: r.won};
    expect(byDay, {6: true, 7: false});
  });
}
