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

/// Returns the number of W days in a row that end today or yesterday.
///
/// Today adds 1 only when it is a W. An open today does not break the
/// streak. A past day with no W (an L or no plan) ends the streak.
/// For yesterday, a server result wins over [yesterday] (the local tasks).
int currentStreak({
  required DateTime today,
  required DayTally todayTally,
  required List<DayResult> settled,
  DayTally? yesterday,
}) {
  final byDate = {for (final r in settled) _dateOnly(r.date): r};
  final t = _dateOnly(today);
  var n = todayTally.todayState == DayState.won ? 1 : 0;
  var d = shiftCalendarDays(t, -1);

  bool wonOn(DateTime date) {
    final r = byDate[date];
    if (r != null) return r.won;
    if (date == shiftCalendarDays(t, -1) && yesterday != null) {
      return yesterday.pastState == DayState.won;
    }
    return false;
  }

  // Stop after 400 days. A streak cannot be longer than the results we load.
  for (var i = 0; i < 400 && wonOn(d); i++) {
    n++;
    d = shiftCalendarDays(d, -1);
  }
  return n;
}

/// Returns the streak of a friend from the server results only.
///
/// The newest result must be for yesterday or the day before (the local day
/// of the friend can be behind or ahead of mine). Else the streak is 0.
int friendStreak(List<DayResult> results, {required DateTime today}) {
  if (results.isEmpty) return 0;
  final byDate = {for (final r in results) _dateOnly(r.date): r};
  final t = _dateOnly(today);
  var d = shiftCalendarDays(t, -1);
  if (!byDate.containsKey(d)) d = shiftCalendarDays(d, -1);
  var n = 0;
  for (var i = 0; i < 400 && (byDate[d]?.won ?? false); i++) {
    n++;
    d = shiftCalendarDays(d, -1);
  }
  return n;
}
