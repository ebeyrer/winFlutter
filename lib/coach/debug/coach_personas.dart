/// Seeded personas for the coach: fixed tasks, days and ledger rows.
///
/// The golden tests and the dev-only debug screen use them. Every persona
/// plans at a fixed `now`, so the output never changes with the clock.
library;

import '../../data/social/social_models.dart' show DayLedgerEntry, DayResult;
import '../../domain/tasks/task.dart';
import '../../utils/ymd_utils.dart';
import '../plan_context.dart';

/// The default planning time of the personas: Tue 15 Dec 2026, 08:00.
final DateTime kPersonaNow = DateTime(2026, 12, 15, 8);

class CoachPersona {
  const CoachPersona({
    required this.key,
    required this.name,
    required this.summary,
    required this.now,
    required this.tasks,
    this.dayResults = const [],
    this.ledger = const [],
    this.busy = const [],
  });

  /// A stable key (the golden file name).
  final String key;
  final String name;
  final String summary;
  final DateTime now;
  final List<Task> tasks;
  final List<DayResult> dayResults;
  final List<DayLedgerEntry> ledger;
  final List<TimeWindow> busy;

  PlanContext context(
          [PlanContextBuilder builder = const PlanContextBuilder(),]) =>
      builder.build(
        now: now,
        tasks: tasks,
        dayResults: dayResults,
        ledger: ledger,
        busy: busy,
      );
}

DateTime _day(int offset) => DateTime(
      kPersonaNow.year,
      kPersonaNow.month,
      kPersonaNow.day + offset,
    );

String _ymd(int offset) => formatYmd(_day(offset));

DateTime _at(int hour, [int minute = 0]) => DateTime(
      kPersonaNow.year,
      kPersonaNow.month,
      kPersonaNow.day,
      hour,
      minute,
    );

Task _task(
  String id,
  String title, {
  TaskType type = TaskType.mustWin,
  int dayOffset = 0,
  int? createdOffset,
  String? goal,
  int? estimate,
  int? actual,
  bool completed = false,
}) {
  final created = _day(createdOffset ?? dayOffset);
  return Task(
    id: id,
    title: title,
    type: type,
    date: _ymd(dayOffset),
    completed: completed,
    inProgress: false,
    createdAt: DateTime(created.year, created.month, created.day, 7),
    goalDate: goal,
    estimatedMinutes: estimate,
    actualMinutes: actual,
  );
}

List<DayResult> _history(int days, {required int total, required int done}) => [
      for (var i = days; i >= 1; i--)
        DayResult(
          userId: 'persona',
          date: _day(-i),
          won: done >= total,
          mustWinsTotal: total,
          mustWinsDone: done,
        ),
    ];

/// Done tasks with timing on each of the last [days] days.
List<Task> _timed(int days, {required int estimate, required int actual}) => [
      for (var i = days; i >= 1; i--)
        _task(
          'done-$i',
          'Done task $i',
          dayOffset: -i,
          estimate: estimate,
          actual: actual,
          completed: true,
        ),
    ];

List<DayLedgerEntry> _carried(String taskId, int days) => [
      for (var i = days; i >= 1; i--)
        DayLedgerEntry(taskId: taskId, date: _day(-i), completed: false),
    ];

final List<CoachPersona> coachPersonas = [
  CoachPersona(
    key: 'new_user',
    name: 'New user',
    summary: 'First day. No history, no estimates on some tasks.',
    now: kPersonaNow,
    tasks: [
      _task('nu-1', 'Write project brief', estimate: 60),
      _task('nu-2', 'Call the dentist', type: TaskType.niceToDo),
      _task('nu-3', 'Plan the weekend', estimate: 20),
    ],
  ),
  CoachPersona(
    key: 'over_planner',
    name: 'Over-planner',
    summary: 'Plans 6 Must-Wins a day, finishes 2. Tasks run 1.5x long.',
    now: kPersonaNow,
    dayResults: _history(14, total: 6, done: 2),
    tasks: [
      ..._timed(14, estimate: 30, actual: 45),
      for (var i = 1; i <= 7; i++)
        _task('op-$i', 'Big task $i', estimate: 45, createdOffset: -1),
    ],
  ),
  CoachPersona(
    key: 'carryover_hoarder',
    name: 'Carryover hoarder',
    summary: 'Moves the same tasks forward day after day.',
    now: kPersonaNow,
    dayResults: _history(10, total: 3, done: 2),
    ledger: [
      ..._carried('ch-taxes', 9),
      ..._carried('ch-garage', 4),
      ..._carried('ch-email', 1),
    ],
    tasks: [
      _task('ch-new', 'Reply to Sam', createdOffset: 0, estimate: 15),
      _task('ch-email', 'Clear the inbox', createdOffset: -1, estimate: 30),
      _task('ch-garage', 'Clean the garage', createdOffset: -4, estimate: 120),
      _task('ch-taxes', 'File the taxes', createdOffset: -9, estimate: 90),
      _task('ch-gym', 'Gym', type: TaskType.niceToDo, estimate: 60),
    ],
  ),
  CoachPersona(
    key: 'deadline_driven',
    name: 'Deadline driven',
    summary: 'Tasks have goal dates: one passed, one today, others later.',
    now: kPersonaNow,
    dayResults: _history(7, total: 2, done: 2),
    tasks: [
      _task('dd-none', 'Read a chapter', estimate: 30),
      _task('dd-jan', 'Draft the Q1 plan', goal: '2027-01-20', estimate: 60),
      _task('dd-fri', 'Ship the beta', goal: _ymd(3), estimate: 90),
      _task('dd-today', 'Send the invoice', goal: _ymd(0), estimate: 15),
      _task('dd-late', 'Renew the passport', goal: _ymd(-2), estimate: 30),
    ],
  ),
  CoachPersona(
    key: 'busy_calendar',
    name: 'Busy calendar',
    summary: 'Meetings 9-12 and 13-16:30 leave 2h 30m free.',
    now: kPersonaNow,
    dayResults: _history(5, total: 2, done: 2),
    busy: [
      TimeWindow(_at(9), _at(10, 30)),
      TimeWindow(_at(10), _at(12)),
      TimeWindow(_at(13), _at(16, 30)),
    ],
    tasks: [
      _task('bc-1', 'Write the design doc', estimate: 90),
      _task('bc-2', 'Review pull requests', estimate: 60),
      _task('bc-3', 'Prepare the demo', estimate: 45),
      _task('bc-4', 'Expense report', estimate: 30),
    ],
  ),
  CoachPersona(
    key: 'steady_winner',
    name: 'Steady winner',
    summary: 'Wins 3 of 3 every day. Estimates are right.',
    now: kPersonaNow,
    dayResults: _history(14, total: 3, done: 3),
    tasks: [
      ..._timed(14, estimate: 40, actual: 40),
      _task('sw-1', 'Morning run', estimate: 45),
      _task('sw-2', 'Deep work block', estimate: 120),
      _task('sw-3', 'Language lesson', estimate: 30),
      _task('sw-4', 'Tidy the desk', type: TaskType.niceToDo, estimate: 10),
    ],
  ),
  CoachPersona(
    key: 'under_estimator',
    name: 'Under-estimator',
    summary: 'Tasks take twice the estimate.',
    now: kPersonaNow,
    dayResults: _history(14, total: 3, done: 2),
    tasks: [
      ..._timed(14, estimate: 30, actual: 60),
      _task('ue-1', 'Edit the video', estimate: 120),
      _task('ue-2', 'Write the newsletter', estimate: 90),
      _task('ue-3', 'Fix the bike', estimate: 60),
      _task('ue-4', 'Order groceries', estimate: 30),
    ],
  ),
  CoachPersona(
    key: 'full_calendar',
    name: 'Full calendar',
    summary: 'Back-to-back events all day. No free time.',
    now: kPersonaNow,
    dayResults: _history(3, total: 1, done: 1),
    busy: [TimeWindow(_at(8), _at(19))],
    tasks: [
      _task('fc-1', 'Prepare the offsite', estimate: 60),
      _task('fc-2', 'Text Mom', estimate: 5),
    ],
  ),
  CoachPersona(
    key: 'late_starter',
    name: 'Late starter',
    summary: 'Opens the app at 15:12. 2h 45m of the day is left.',
    now: DateTime(2026, 12, 15, 15, 12),
    dayResults: _history(4, total: 2, done: 1),
    tasks: [
      _task('ls-1', 'Finish the slides', estimate: 90),
      _task('ls-2', 'Call the bank', estimate: 20),
      _task('ls-3', 'Laundry', type: TaskType.niceToDo, estimate: 30),
    ],
  ),
  CoachPersona(
    key: 'nothing_open',
    name: 'Nothing open',
    summary: 'Has history, but no open task today.',
    now: kPersonaNow,
    dayResults: _history(6, total: 2, done: 1),
    tasks: [
      _task('no-done', 'Already done',
          estimate: 30, actual: 30, completed: true,),
      _task('no-next', 'Tomorrow task', dayOffset: 1),
    ],
  ),
  CoachPersona(
    key: 'nice_to_do_only',
    name: 'Nice-to-Dos only',
    summary: 'Only optional tasks. The coach still picks a Must-Win.',
    now: kPersonaNow,
    dayResults: _history(14, total: 2, done: 2),
    tasks: [
      _task('nt-1', 'Water the plants', type: TaskType.niceToDo, estimate: 10),
      _task('nt-2', 'Sort photos', type: TaskType.niceToDo),
      _task('nt-3', 'Try a new recipe', type: TaskType.niceToDo, estimate: 60),
    ],
  ),
  CoachPersona(
    key: 'unmoved_backlog',
    name: 'Unmoved backlog',
    summary: 'Open tasks still sit on past days (not rolled over yet).',
    now: kPersonaNow,
    dayResults: _history(3, total: 2, done: 0),
    ledger: [
      DayLedgerEntry(taskId: 'ub-old', date: _day(-4), completed: false),
    ],
    tasks: [
      _task('ub-today', 'Today task', estimate: 30),
      _task('ub-yday', 'Yesterday task', dayOffset: -1, estimate: 30),
      _task('ub-old', 'Old task',
          dayOffset: -3, createdOffset: -4, estimate: 30,),
    ],
  ),
];

CoachPersona personaByKey(String key) =>
    coachPersonas.firstWhere((p) => p.key == key);
