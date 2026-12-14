import '../../data/social/social_models.dart';
import '../score/day_score.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// The W/L numbers for the Progress screen.
class ProgressStats {
  const ProgressStats({
    required this.today,
    required this.todayTally,
    required this.currentStreak,
    required this.bestStreak,
    required this.monthWins,
    required this.monthLosses,
    required this.yearWins,
    required this.yearLosses,
    required this.results,
  });

  final DateTime today;

  /// The live Must-Win count of today.
  final DayTally todayTally;

  /// The live state of today. Today is never an L.
  DayState get todayState => todayTally.todayState;

  final int currentStreak;
  final int bestStreak;
  final int monthWins;
  final int monthLosses;
  final int yearWins;
  final int yearLosses;

  /// The W (true) or L (false) of each day that has a result, by date.
  /// Today is in the map only when it is a W.
  final Map<DateTime, bool> results;

  /// True when the user has no W and no L yet.
  bool get isEmpty => results.isEmpty;

  /// The share of won days, from 0 to 100. Null if no day has a result.
  static int? winRate(int wins, int losses) {
    final total = wins + losses;
    if (total == 0) return null;
    return (wins * 100 / total).round();
  }

  /// The state of [date] for the year grid.
  DayState stateOf(DateTime date) {
    final d = _dateOnly(date);
    if (d == _dateOnly(today)) return todayState;
    final won = results[d];
    if (won == null) return DayState.noPlan;
    return won ? DayState.won : DayState.lost;
  }
}

/// Returns the longest run of W days in [results] with no L between them.
///
/// A day with no result (no plan, or away) is neutral, up to
/// [kMaxStreakGapDays] such days in a row. A longer gap ends the run, like an
/// L. Same rule as [currentStreak]. An old run stays the best.
int bestStreak(Map<DateTime, bool> results) {
  final days = results.keys.map(_dateOnly).toSet().toList()..sort();
  final byDate = {for (final e in results.entries) _dateOnly(e.key): e.value};
  var best = 0;
  var run = 0;
  DateTime? prev;
  for (final d in days) {
    if (prev != null) {
      var gap = 0;
      for (var x = shiftCalendarDays(prev, 1);
          x.isBefore(d) && !streakGapEnds(gap);
          x = shiftCalendarDays(x, 1)) {
        gap++;
      }
      if (streakGapEnds(gap)) run = 0;
    }
    if (byDate[d]!) {
      run++;
      if (run > best) best = run;
    } else {
      run = 0;
    }
    prev = d;
  }
  return best;
}

/// Makes the Progress numbers from the server results and the live today.
///
/// [settled] holds the settled day results. The server settles yesterday at
/// 03:00 local time, so [yesterday] (from the local tasks) fills that gap.
ProgressStats computeProgress({
  required DateTime today,
  required DayTally todayTally,
  required List<DayResult> settled,
  DayTally? yesterday,
}) {
  final t = _dateOnly(today);
  final y = shiftCalendarDays(t, -1);
  final results = <DateTime, bool>{};
  for (final r in settled) {
    final d = _dateOnly(r.date);
    // Ignore today and later days: today comes from the live tally.
    if (!d.isBefore(t)) continue;
    results[d] = r.won;
  }
  if (!results.containsKey(y) && yesterday != null && yesterday.hasPlan) {
    results[y] = yesterday.allDone;
  }
  if (todayTally.todayState == DayState.won) results[t] = true;

  var monthWins = 0;
  var monthLosses = 0;
  var yearWins = 0;
  var yearLosses = 0;
  for (final e in results.entries) {
    if (e.key.year != t.year) continue;
    if (e.value) {
      yearWins++;
    } else {
      yearLosses++;
    }
    if (e.key.month != t.month) continue;
    if (e.value) {
      monthWins++;
    } else {
      monthLosses++;
    }
  }

  final current = currentStreak(
    today: t,
    todayTally: todayTally,
    settled: settled,
    yesterday: yesterday,
  );
  final best = bestStreak(results);

  return ProgressStats(
    today: t,
    todayTally: todayTally,
    currentStreak: current,
    bestStreak: best > current ? best : current,
    monthWins: monthWins,
    monthLosses: monthLosses,
    yearWins: yearWins,
    yearLosses: yearLosses,
    results: results,
  );
}

/// Makes day results from local tasks, for demo mode.
///
/// [mustWinsByDay] holds the Must-Win count of each day, by date.
/// A day before [today] with one or more Must-Wins gets a result.
List<DayResult> localDayResults({
  required DateTime today,
  required Map<DateTime, DayTally> mustWinsByDay,
}) {
  final t = _dateOnly(today);
  return [
    for (final e in mustWinsByDay.entries)
      if (_dateOnly(e.key).isBefore(t) && e.value.hasPlan)
        DayResult(
          userId: 'local',
          date: _dateOnly(e.key),
          won: e.value.allDone,
          mustWinsTotal: e.value.total,
          mustWinsDone: e.value.done,
        ),
  ];
}
