import '../../data/social/social_models.dart';
import '../../domain/tasks/task.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;

/// The state of one day for the score card.
enum DayState {
  /// The day had one or more Must-Wins and all are done.
  won,

  /// The day had one or more Must-Wins and one or more are not done.
  lost,

  /// The day had no Must-Wins. It has no result.
  noPlan,

  /// Today, with one or more open Must-Wins. The day is not over.
  open,
}

/// The Must-Win count of one day.
class DayTally {
  const DayTally({required this.total, required this.done});

  final int total;
  final int done;

  bool get hasPlan => total > 0;
  bool get allDone => total > 0 && done == total;

  /// Counts the live Must-Wins in [tasks]. Deleted tasks do not count.
  factory DayTally.of(Iterable<Task> tasks) {
    var total = 0;
    var done = 0;
    for (final t in tasks) {
      if (t.type != TaskType.mustWin || t.isDeleted) continue;
      total++;
      if (t.completed) done++;
    }
    return DayTally(total: total, done: done);
  }

  /// The state of today. Today is never [DayState.lost]: the day is not over.
  DayState get todayState {
    if (!hasPlan) return DayState.noPlan;
    return allDone ? DayState.won : DayState.open;
  }

  /// The state of a past day that the server did not settle yet.
  DayState get pastState {
    if (!hasPlan) return DayState.noPlan;
    return allDone ? DayState.won : DayState.lost;
  }
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Returns the state of each day from [today] - 6 to [today], oldest first.
///
/// [settled] holds the server results. A past day with no server result has
/// no plan, except yesterday: the server settles yesterday at 03:00 local
/// time, so [yesterday] (from the local tasks) fills the gap.
List<({DateTime date, DayState state})> lastSevenDays({
  required DateTime today,
  required DayTally todayTally,
  required List<DayResult> settled,
  DayTally? yesterday,
}) {
  final byDate = {for (final r in settled) _dateOnly(r.date): r};
  final t = _dateOnly(today);
  final y = shiftCalendarDays(t, -1);
  return [
    for (var i = 6; i >= 0; i--)
      () {
        final date = shiftCalendarDays(t, -i);
        if (date == t) return (date: date, state: todayTally.todayState);
        final r = byDate[date];
        if (r != null) {
          return (date: date, state: r.won ? DayState.won : DayState.lost);
        }
        if (date == y && yesterday != null) {
          return (date: date, state: yesterday.pastState);
        }
        return (date: date, state: DayState.noPlan);
      }(),
  ];
}

/// How far back [currentStreak] looks at most.
///
/// A streak cannot be longer than the results we load (about a year).
const int kStreakLookbackDays = 400;

/// The most no-plan days in a row that a streak can bridge.
///
/// A no-plan day (no Must-Wins, or away) is neutral: it neither extends nor
/// breaks a streak. But after more than this many no-plan days in a row, the
/// streak ends quietly (no L, no alert). An L still ends a streak at once.
/// Use this for every streak rule (mine, friends', best, crew).
const int kMaxStreakGapDays = 7;

/// The neutral line for a streak of 0. A streak ends quietly: no "lost".
const String kNoStreakText = 'New streak starts with your next W';

/// The line for a streak of 0 when the user has never won a day: a first
/// goal instead of a big "0".
const String kFirstStreakText = 'Win today to start your streak';

/// True if [gapDays] no-plan days in a row end a streak.
bool streakGapEnds(int gapDays) => gapDays > kMaxStreakGapDays;

/// Returns the current streak: the W days since the last L.
///
/// Today adds 1 only when it is a W. An open today does not break the
/// streak. A past day with no plan (no Must-Wins, or the user was away) is
/// neutral: it neither extends nor breaks the streak, up to
/// [kMaxStreakGapDays] such days in a row. One more ends it. An L ends it.
/// For yesterday, a server result wins over [yesterday] (the local tasks).
int currentStreak({
  required DateTime today,
  required DayTally todayTally,
  required List<DayResult> settled,
  DayTally? yesterday,
}) {
  final byDate = {for (final r in settled) _dateOnly(r.date): r};
  final t = _dateOnly(today);
  final y = shiftCalendarDays(t, -1);
  var n = todayTally.todayState == DayState.won ? 1 : 0;

  DayState stateOn(DateTime date) {
    final r = byDate[date];
    if (r != null) return r.won ? DayState.won : DayState.lost;
    if (date == y && yesterday != null) return yesterday.pastState;
    return DayState.noPlan;
  }

  // Results older than the oldest one cannot extend the streak.
  final oldest = byDate.keys.fold<DateTime>(
    y,
    (a, b) => b.isBefore(a) ? b : a,
  );
  var gap = 0;
  var d = y;
  for (var i = 0; i < kStreakLookbackDays && !d.isBefore(oldest); i++) {
    final s = stateOn(d);
    if (s == DayState.lost) break;
    if (s == DayState.won) {
      n++;
      gap = 0;
    } else if (streakGapEnds(++gap)) {
      break;
    }
    d = shiftCalendarDays(d, -1);
  }
  return n;
}

/// The no-plan days strictly between [newer] and [older].
int _daysBetween(DateTime newer, DateTime older) {
  var n = 0;
  var d = shiftCalendarDays(older, 1);
  while (d.isBefore(newer) && n <= kMaxStreakGapDays + 1) {
    n++;
    d = shiftCalendarDays(d, 1);
  }
  return n;
}

/// Returns the streak of a friend from the server results only.
///
/// Same rule as [currentStreak]: the W days since the last L, and a gap of
/// more than [kMaxStreakGapDays] days with no result ends it. Yesterday may
/// not be settled yet for the friend, so the first gap counts from
/// yesterday. Results for today or later (a friend ahead of my day) count.
int friendStreak(List<DayResult> results, {required DateTime today}) {
  if (results.isEmpty) return 0;
  final t = _dateOnly(today);
  final seen = <DateTime>{};
  final sorted = [
    for (final r in results)
      if (seen.add(_dateOnly(r.date))) r,
  ]..sort((a, b) => b.date.compareTo(a.date));
  var n = 0;
  // The newest result must be close to today: the days after it, up to
  // yesterday, count as a gap. Yesterday itself may not be settled yet.
  var newer = shiftCalendarDays(t, -1);
  for (final r in sorted) {
    final d = _dateOnly(r.date);
    if (d.isBefore(newer) && streakGapEnds(_daysBetween(newer, d))) break;
    if (!r.won) break;
    n++;
    newer = d;
  }
  return n;
}
