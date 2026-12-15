import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/coach_stats.dart';
import 'package:win_flutter/coach/plan_context.dart';

DaySummary _d(
  int day, {
  int total = 3,
  int done = 3,
  int est = 0,
  int act = 0,
}) =>
    DaySummary(
      date: DateTime(2026, 12, day),
      won: done >= total,
      mustWinsTotal: total,
      mustWinsDone: done,
      estimatedMinutes: est,
      actualMinutes: act,
    );

void main() {
  group('finishRate', () {
    test('is null with no days', () {
      expect(finishRate(const []), isNull);
    });

    test('sums done over total and cites each day', () {
      final r = finishRate([_d(1, total: 4, done: 1), _d(2, total: 2, done: 2)])!;
      expect(r.value, closeTo(0.5, 1e-9));
      expect(r.citations, ['day:2026-12-01', 'day:2026-12-02']);
    });
  });

  group('averageDonePerDay', () {
    test('is null with no days', () {
      expect(averageDonePerDay(const []), isNull);
    });

    test('is the mean done count', () {
      final r = averageDonePerDay([_d(1, done: 1), _d(2, done: 2)])!;
      expect(r.value, 1.5);
      expect(r.citations, hasLength(2));
    });
  });

  group('overEstimateRatio', () {
    test('defaults to 1.0 with no history', () {
      final r = overEstimateRatio(const []);
      expect(r.value, 1.0);
      expect(r.citations, isEmpty);
      expect(r.hasHistory, isFalse);
    });

    test('defaults to 1.0 with fewer than 3 timed days', () {
      final r = overEstimateRatio([
        _d(1, est: 30, act: 90),
        _d(2, est: 30, act: 90),
        _d(3),
      ]);
      expect(r.value, 1.0);
      expect(r.citations, isEmpty);
    });

    test('is actual over estimate, cites only timed days', () {
      final r = overEstimateRatio([
        _d(1, est: 60, act: 90),
        _d(2),
        _d(3, est: 30, act: 45),
        _d(4, est: 30, act: 45),
      ]);
      expect(r.value, 1.5);
      expect(r.citations, ['day:2026-12-01', 'day:2026-12-03', 'day:2026-12-04']);
    });

    test('clamps to 1.0 when tasks run short', () {
      final r = overEstimateRatio([
        for (var i = 1; i <= 3; i++) _d(i, est: 60, act: 30),
      ]);
      expect(r.value, 1.0);
      expect(r.citations, hasLength(3));
    });

    test('clamps to 3.0 for wild overruns', () {
      final r = overEstimateRatio([
        for (var i = 1; i <= 3; i++) _d(i, est: 10, act: 100),
      ]);
      expect(r.value, 3.0);
    });

    test('rounds to one decimal', () {
      final r = overEstimateRatio([
        for (var i = 1; i <= 3; i++) _d(i, est: 30, act: 37),
      ]);
      expect(r.value, 1.2);
    });
  });

  group('carryoverAge', () {
    final today = DateTime(2026, 12, 15);
    LedgerRow row(String id, int day, {bool completed = false}) =>
        LedgerRow(taskId: id, date: DateTime(2026, 12, day), completed: completed);

    test('is 0 for a task of today with no ledger rows', () {
      final r = carryoverAge(taskId: 'a', date: today, today: today, ledger: const []);
      expect(r.value, 0);
      expect(r.citations, isEmpty);
    });

    test('counts from the oldest open ledger row and cites the rows', () {
      final r = carryoverAge(
        taskId: 'a',
        date: today,
        today: today,
        ledger: [row('a', 13), row('a', 11), row('b', 1), row('a', 14)],
      );
      expect(r.value, 4);
      expect(r.citations,
          ['ledger:a:2026-12-11', 'ledger:a:2026-12-13', 'ledger:a:2026-12-14'],);
    });

    test('ignores completed rows', () {
      final r = carryoverAge(
        taskId: 'a',
        date: today,
        today: today,
        ledger: [row('a', 10, completed: true)],
      );
      expect(r.value, 0);
      expect(r.citations, isEmpty);
    });

    test('uses the scheduled date of a task that was not moved', () {
      final r = carryoverAge(
        taskId: 'a',
        date: DateTime(2026, 12, 12),
        today: today,
        ledger: const [],
      );
      expect(r.value, 3);
      expect(r.citations, isEmpty);
    });

    test('is DST safe', () {
      // 8 Mar 2026 has a DST change in many US zones.
      final r = carryoverAge(
        taskId: 'a',
        date: DateTime(2026, 3, 7),
        today: DateTime(2026, 3, 10),
        ledger: const [],
      );
      expect(r.value, 3);
    });
  });

  group('capacityMinutes', () {
    test('is 0 with no free time', () {
      expect(capacityMinutes(0, 1.0), 0);
      expect(capacityMinutes(-30, 1.0), 0);
    });

    test('divides by the ratio and rounds down to 5 minutes', () {
      expect(capacityMinutes(540, 1.0), 540);
      expect(capacityMinutes(540, 1.5), 360);
      expect(capacityMinutes(100, 1.3), 75);
      expect(capacityMinutes(7, 1.0), 5);
    });

    test('never grows the free time', () {
      expect(capacityMinutes(120, 0.5), 120);
    });
  });

  group('mustWinCap', () {
    test('is the hard cap with little history', () {
      final r = mustWinCap([_d(1, total: 6, done: 1), _d(2, total: 6, done: 1)]);
      expect(r.value, 3);
      expect(r.citations, isEmpty);
    });

    test('is the hard cap for a good finisher', () {
      final r = mustWinCap([for (var i = 1; i <= 5; i++) _d(i, total: 3, done: 2)]);
      expect(r.value, 3);
    });

    test('drops to the mean done for an over-planner', () {
      final r = mustWinCap([for (var i = 1; i <= 5; i++) _d(i, total: 6, done: 2)]);
      expect(r.value, 2);
      expect(r.citations, hasLength(5));
    });

    test('is at least 1', () {
      final r = mustWinCap([for (var i = 1; i <= 5; i++) _d(i, total: 3, done: 0)]);
      expect(r.value, 1);
    });
  });

  test('formatMinutes', () {
    expect(formatMinutes(0), '0m');
    expect(formatMinutes(45), '45m');
    expect(formatMinutes(60), '1h');
    expect(formatMinutes(160), '2h 40m');
  });
}
