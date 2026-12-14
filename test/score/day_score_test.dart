import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/score/day_score.dart';

Task _task(String id, {TaskType type = TaskType.mustWin, bool done = false, bool deleted = false}) {
  final now = DateTime(2026, 12, 8);
  return Task(
    id: id,
    title: id,
    type: type,
    date: '2026-12-08',
    completed: done,
    inProgress: false,
    createdAt: now,
    updatedAt: now,
    deletedAt: deleted ? now : null,
  );
}

DayResult _r(DateTime date, bool won, {String user = 'me'}) => DayResult(
      userId: user,
      date: date,
      won: won,
      mustWinsTotal: 2,
      mustWinsDone: won ? 2 : 1,
    );

void main() {
  final today = DateTime(2026, 12, 8, 15, 30);
  DateTime day(int offset) => DateTime(2026, 12, 8 + offset);

  group('DayTally', () {
    test('counts live Must-Wins only', () {
      final t = DayTally.of([
        _task('a', done: true),
        _task('b'),
        _task('c', type: TaskType.niceToDo, done: true),
        _task('d', deleted: true),
      ]);
      expect((t.total, t.done), (2, 1));
      expect(t.todayState, DayState.open);
      expect(t.pastState, DayState.lost);
    });

    test('all done is a W, none is no plan', () {
      expect(DayTally.of([_task('a', done: true)]).todayState, DayState.won);
      expect(DayTally.of(const []).todayState, DayState.noPlan);
      expect(DayTally.of(const []).pastState, DayState.noPlan);
    });
  });

  group('currentStreak', () {
    const open = DayTally(total: 2, done: 1);
    const won = DayTally(total: 2, done: 2);

    test('open today does not break the streak', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-1), true), _r(day(-2), true), _r(day(-3), false)],
      );
      expect(n, 2);
    });

    test('a W today adds one', () {
      final n = currentStreak(
        today: today,
        todayTally: won,
        settled: [_r(day(-1), true)],
      );
      expect(n, 2);
    });

    test('a day with no result is neutral: it skips, not breaks', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-1), true), _r(day(-3), true)],
      );
      expect(n, 2);
    });

    test('several away days in a row do not break the streak', () {
      final n = currentStreak(
        today: today,
        todayTally: won,
        settled: [_r(day(-6), true), _r(day(-7), true), _r(day(-8), false)],
      );
      expect(n, 3);
    });

    test('a no-plan yesterday from local tasks is neutral', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-2), true), _r(day(-3), true)],
        yesterday: const DayTally(total: 0, done: 0),
      );
      expect(n, 2);
    });

    test('only an L ends the streak', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-2), true), _r(day(-4), false), _r(day(-5), true)],
      );
      expect(n, 1);
    });

    test('a 7-day gap keeps the streak', () {
      // W on day -8 and -9, then 7 days with no plan (-7..-1).
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-8), true), _r(day(-9), true)],
      );
      expect(kMaxStreakGapDays, 7);
      expect(n, 2);
    });

    test('an 8-day gap ends the streak quietly', () {
      // W on day -9 and -10, then 8 days with no plan (-8..-1).
      final settled = [_r(day(-9), true), _r(day(-10), true)];
      expect(
        currentStreak(today: today, todayTally: open, settled: settled),
        0,
      );
      // A W today starts a new streak.
      expect(
        currentStreak(today: today, todayTally: won, settled: settled),
        1,
      );
    });

    test('a 7-day gap between two runs joins them', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-1), true), _r(day(-9), true), _r(day(-18), true)],
      );
      // -2..-8 is a 7-day gap (kept); -10..-17 is 8 days (ends).
      expect(n, 2);
    });

    test('an L ends the streak right away, even after a short gap', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-1), true), _r(day(-2), false), _r(day(-3), true)],
      );
      expect(n, 1);
    });

    test('no results gives 0, or 1 with a W today', () {
      expect(currentStreak(today: today, todayTally: open, settled: const []), 0);
      expect(currentStreak(today: today, todayTally: won, settled: const []), 1);
    });

    test('local tasks fill an unsettled yesterday', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-2), true)],
        yesterday: won,
      );
      expect(n, 2);
      final lost = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-2), true)],
        yesterday: open,
      );
      expect(lost, 0);
    });

    test('a server result for yesterday wins over local tasks', () {
      final n = currentStreak(
        today: today,
        todayTally: open,
        settled: [_r(day(-1), false)],
        yesterday: won,
      );
      expect(n, 0);
    });

    test('the streak crosses a month and a DST change', () {
      final t = DateTime(2026, 11, 2);
      final settled = [
        for (var i = 1; i <= 10; i++) _r(DateTime(2026, 11, 2 - i), true),
      ];
      expect(
        currentStreak(today: t, todayTally: open, settled: settled),
        10,
      );
    });
  });

  test('lastSevenDays gives 7 days, oldest first, today last', () {
    final week = lastSevenDays(
      today: today,
      todayTally: const DayTally(total: 1, done: 0),
      settled: [_r(day(-6), true), _r(day(-2), false)],
      yesterday: const DayTally(total: 1, done: 1),
    );
    expect(week.length, 7);
    expect(week.first.date, day(-6));
    expect(week.last.date, day(0));
    expect(week.map((d) => d.state), [
      DayState.won,
      DayState.noPlan,
      DayState.noPlan,
      DayState.noPlan,
      DayState.lost,
      DayState.won,
      DayState.open,
    ]);
  });

  group('friendStreak', () {
    test('counts from yesterday', () {
      expect(
        friendStreak([_r(day(-1), true), _r(day(-2), true)], today: today),
        2,
      );
    });

    test('allows one unsettled day for a friend in another zone', () {
      expect(
        friendStreak([_r(day(-2), true), _r(day(-3), true)], today: today),
        2,
      );
    });

    test('days away are neutral; an L ends the streak', () {
      expect(friendStreak([_r(day(-3), true)], today: today), 1);
      expect(
        friendStreak(
          [_r(day(-1), true), _r(day(-5), true), _r(day(-6), false)],
          today: today,
        ),
        2,
      );
      expect(friendStreak([_r(day(-1), false)], today: today), 0);
    });

    test('a friend: a 7-day gap keeps the streak, 8 days ends it', () {
      // Yesterday may be unsettled, so the gap counts from yesterday.
      expect(friendStreak([_r(day(-9), true)], today: today), 1);
      expect(friendStreak([_r(day(-10), true)], today: today), 0);
      expect(
        friendStreak([_r(day(-1), true), _r(day(-9), true)], today: today),
        2,
      );
      expect(
        friendStreak([_r(day(-1), true), _r(day(-10), true)], today: today),
        1,
      );
      expect(friendStreak(const [], today: today), 0);
    });
  });
}
