import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/coach/plan_context.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/domain/tasks/task.dart';

final _now = DateTime(2026, 12, 15, 8);
DateTime _at(int h, [int m = 0]) => DateTime(2026, 12, 15, h, m);

Task _t(
  String id, {
  String date = '2026-12-15',
  TaskType type = TaskType.mustWin,
  bool completed = false,
  DateTime? deletedAt,
  int? est,
  int? act,
  String? goal,
}) =>
    Task(
      id: id,
      title: 'Task $id',
      type: type,
      date: date,
      completed: completed,
      inProgress: false,
      createdAt: DateTime(2026, 12, 1),
      deletedAt: deletedAt,
      estimatedMinutes: est,
      actualMinutes: act,
      goalDate: goal,
    );

DayResult _r(String ymd, {int total = 2, int done = 1}) => DayResult(
      userId: 'u',
      date: DateTime.parse(ymd),
      won: done >= total,
      mustWinsTotal: total,
      mustWinsDone: done,
    );

void main() {
  const builder = PlanContextBuilder();

  group('candidates', () {
    test('keep open tasks of today and past days only', () {
      final ctx = builder.build(now: _now, tasks: [
        _t('today'),
        _t('past', date: '2026-12-10'),
        _t('future', date: '2026-12-16'),
        _t('done', completed: true),
        _t('deleted', deletedAt: DateTime(2026, 12, 14)),
        _t('bad-date', date: 'nope'),
        _t('today'), // duplicate id
      ],);
      expect(ctx.candidates.map((c) => c.taskId), ['today', 'past']);
      expect(ctx.candidates[1].carryoverDays, 5);
    });

    test('carry the goal date and a positive estimate', () {
      final ctx = builder.build(now: _now, tasks: [
        _t('a', goal: '2026-12-20', est: 25),
        _t('b', est: 0),
      ],);
      expect(ctx.candidates[0].goalDate, DateTime(2026, 12, 20));
      expect(ctx.candidates[0].estimateMinutes, 25);
      expect(ctx.candidates[1].estimateMinutes, isNull);
    });

    test('carryover comes from open ledger rows', () {
      final ctx = builder.build(
        now: _now,
        tasks: [_t('a')],
        ledger: [
          DayLedgerEntry(taskId: 'a', date: DateTime(2026, 12, 13), completed: false),
          DayLedgerEntry(taskId: 'a', date: DateTime(2026, 12, 14), completed: false),
        ],
      );
      final c = ctx.candidates.single;
      expect(c.carryoverDays, 2);
      expect(c.carryoverCitations, ['ledger:a:2026-12-13', 'ledger:a:2026-12-14']);
    });
  });

  group('history', () {
    test('keeps day results of the last 14 days, oldest first', () {
      final ctx = builder.build(now: _now, tasks: const [], dayResults: [
        _r('2026-12-14'),
        _r('2026-12-01'),
        _r('2026-11-30'), // out of the window
        _r('2026-12-15'), // today, not settled history
        _r('2026-12-14'), // duplicate
      ],);
      expect(ctx.days.map((d) => d.id), ['day:2026-12-01', 'day:2026-12-14']);
    });

    test('sums the timing of done tasks into the day', () {
      final ctx = builder.build(
        now: _now,
        dayResults: [_r('2026-12-14')],
        tasks: [
          _t('x', date: '2026-12-14', completed: true, est: 30, act: 45),
          _t('y', date: '2026-12-14', completed: true, est: 20, act: 25),
          _t('z', date: '2026-12-14', completed: true, est: 20), // no actual
          _t('w', date: '2026-12-14', est: 20, act: 20), // not done
        ],
      );
      final d = ctx.days.single;
      expect(d.estimatedMinutes, 50);
      expect(d.actualMinutes, 70);
      expect(d.hasTiming, isTrue);
    });

    test('keeps ledger rows of the window and of candidates', () {
      final ctx = builder.build(
        now: _now,
        tasks: [_t('open')],
        ledger: [
          DayLedgerEntry(taskId: 'open', date: DateTime(2026, 10, 1), completed: false),
          DayLedgerEntry(taskId: 'gone', date: DateTime(2026, 12, 10), completed: true),
          DayLedgerEntry(taskId: 'old', date: DateTime(2026, 10, 1), completed: false),
        ],
      );
      expect(ctx.ledger.map((r) => r.id),
          ['ledger:open:2026-10-01', 'ledger:gone:2026-12-10'],);
      expect(ctx.citableIds, {
        'day:2026-12-15',
        'ledger:open:2026-10-01',
        'ledger:gone:2026-12-10',
      });
    });
  });

  group('free time', () {
    test('is the work hours with no calendar', () {
      final ctx = builder.build(now: _now, tasks: const []);
      expect(ctx.freeWindows, [TimeWindow(_at(9), _at(18))]);
      expect(ctx.freeMinutes, 540);
      expect(ctx.busyMinutes, 0);
    });

    test('removes merged and clipped busy windows', () {
      final ctx = builder.build(now: _now, tasks: const [], busy: [
        TimeWindow(_at(7), _at(9, 30)),
        TimeWindow(_at(12), _at(13)),
        TimeWindow(_at(12, 30), _at(14)),
        TimeWindow(_at(17, 30), _at(20)),
        TimeWindow(_at(15), _at(15)), // empty
      ],);
      expect(ctx.busy, [
        TimeWindow(_at(9), _at(9, 30)),
        TimeWindow(_at(12), _at(14)),
        TimeWindow(_at(17, 30), _at(18)),
      ]);
      expect(ctx.freeWindows, [
        TimeWindow(_at(9, 30), _at(12)),
        TimeWindow(_at(14), _at(17, 30)),
      ]);
      expect(ctx.freeMinutes, 150 + 210);
    });

    test('starts at the next 5-minute mark after now', () {
      final ctx = builder.build(now: _at(13, 2, ), tasks: const []);
      expect(ctx.freeWindows.first.start, _at(13, 5));
      expect(ctx.freeMinutes, 295);
    });

    test('is empty after the work hours', () {
      final ctx = builder.build(now: _at(18, 30), tasks: const []);
      expect(ctx.freeWindows, isEmpty);
      expect(ctx.freeMinutes, 0);
    });

    test('uses custom work hours', () {
      final ctx = const PlanContextBuilder(dayStartMinutes: 6 * 60, dayEndMinutes: 10 * 60)
          .build(now: DateTime(2026, 12, 15, 5), tasks: const []);
      expect(ctx.freeMinutes, 240);
    });
  });

  test('roundUpTo5Minutes', () {
    expect(roundUpTo5Minutes(_at(9)), _at(9));
    expect(roundUpTo5Minutes(_at(9, 1)), _at(9, 5));
    expect(roundUpTo5Minutes(DateTime(2026, 12, 15, 9, 5, 30)), _at(9, 10));
    expect(roundUpTo5Minutes(_at(9, 58)), _at(10));
  });

  test('toJson has the citable ids and the candidates', () {
    final ctx = builder.build(
      now: _now,
      tasks: [_t('a', est: 30)],
      dayResults: [_r('2026-12-14')],
    );
    final json = ctx.toJson();
    expect(json['todayId'], 'day:2026-12-15');
    expect(json['freeMinutes'], 540);
    expect((json['days'] as List).single, containsPair('id', 'day:2026-12-14'));
    expect((json['candidates'] as List).single,
        containsPair('type', 'must-win'),);
  });
}
