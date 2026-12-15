/// The input of a day plan: open tasks, recent days, ledger rows, and the
/// free time of today.
///
/// [PlanContextBuilder] is pure and deterministic. It reads no clock and no
/// storage: the caller passes `now` and the rows. Thus the heuristic, the
/// server and the on-device model get the same context, and tests can seed
/// it.
library;

import '../data/social/social_models.dart' show DayLedgerEntry, DayResult;
import '../domain/tasks/task.dart';
import '../utils/ymd_utils.dart';
import 'coach_stats.dart' show carryoverAge;

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole calendar days from [from] to [to] (DST safe).
int calendarDaysBetween(DateTime from, DateTime to) {
  final a = DateTime.utc(from.year, from.month, from.day);
  final b = DateTime.utc(to.year, to.month, to.day);
  return b.difference(a).inDays;
}

/// The citation id of a day.
String dayCitationId(DateTime date) => 'day:${formatYmd(date)}';

/// The citation id of a ledger row (its key is the task and the date).
String ledgerCitationId(String taskId, DateTime date) =>
    'ledger:$taskId:${formatYmd(date)}';

/// A span of time on one day. [end] is after [start].
class TimeWindow {
  const TimeWindow(this.start, this.end);

  final DateTime start;
  final DateTime end;

  int get minutes => end.difference(start).inMinutes;

  Map<String, Object?> toJson() => {
        'start': start.toIso8601String(),
        'end': end.toIso8601String(),
      };

  @override
  bool operator ==(Object other) =>
      other is TimeWindow && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'TimeWindow($start, $end)';
}

/// One settled past day (a `day_results` row), with the minutes of the
/// tasks that were done on it.
class DaySummary {
  const DaySummary({
    required this.date,
    required this.won,
    required this.mustWinsTotal,
    required this.mustWinsDone,
    this.estimatedMinutes = 0,
    this.actualMinutes = 0,
  });

  final DateTime date;
  final bool won;
  final int mustWinsTotal;
  final int mustWinsDone;

  /// The sum of the estimates of the done tasks that have an estimate and
  /// an actual time.
  final int estimatedMinutes;

  /// The sum of the actual minutes of the same tasks.
  final int actualMinutes;

  String get id => dayCitationId(date);

  bool get hasTiming => estimatedMinutes > 0 && actualMinutes > 0;

  Map<String, Object?> toJson() => {
        'id': id,
        'won': won,
        'mustWinsTotal': mustWinsTotal,
        'mustWinsDone': mustWinsDone,
        if (hasTiming) 'estimatedMinutes': estimatedMinutes,
        if (hasTiming) 'actualMinutes': actualMinutes,
      };
}

/// A `day_task_ledger` row: a Must-Win that left a past day.
class LedgerRow {
  const LedgerRow({
    required this.taskId,
    required this.date,
    required this.completed,
  });

  factory LedgerRow.fromEntry(DayLedgerEntry e) => LedgerRow(
      taskId: e.taskId, date: _dateOnly(e.date), completed: e.completed,);

  final String taskId;
  final DateTime date;
  final bool completed;

  String get id => ledgerCitationId(taskId, date);

  Map<String, Object?> toJson() => {
        'id': id,
        'taskId': taskId,
        'completed': completed,
      };
}

/// An open task that the plan can use.
class PlanCandidate {
  const PlanCandidate({
    required this.taskId,
    required this.title,
    required this.type,
    required this.date,
    required this.createdAt,
    this.goalDate,
    this.estimateMinutes,
    this.carryoverDays = 0,
    this.carryoverCitations = const [],
  });

  final String taskId;
  final String title;
  final TaskType type;

  /// The scheduled day of the task. Before today for a task that was not
  /// moved yet.
  final DateTime date;
  final DateTime createdAt;
  final DateTime? goalDate;
  final int? estimateMinutes;

  /// How many days the task has moved from day to day without being done.
  final int carryoverDays;

  /// The ledger rows that [carryoverDays] comes from.
  final List<String> carryoverCitations;

  Map<String, Object?> toJson() => {
        'taskId': taskId,
        'title': title,
        'type': type.dbValue,
        'date': formatYmd(date),
        if (goalDate != null) 'goalDate': formatYmd(goalDate!),
        if (estimateMinutes != null) 'estimateMinutes': estimateMinutes,
        'carryoverDays': carryoverDays,
        'carryoverCitations': carryoverCitations,
      };
}

class PlanContext {
  const PlanContext({
    required this.now,
    required this.candidates,
    required this.days,
    required this.ledger,
    required this.availability,
    required this.busy,
    required this.freeWindows,
  });

  /// The time of planning (local time).
  final DateTime now;

  /// Open tasks of today and of past days, in input order.
  final List<PlanCandidate> candidates;

  /// Settled days of the history window, oldest first.
  final List<DaySummary> days;

  /// Ledger rows of the history window and of the candidates.
  final List<LedgerRow> ledger;

  /// The hours the user works today.
  final TimeWindow availability;

  /// Busy calendar windows inside [availability], merged and sorted.
  final List<TimeWindow> busy;

  /// Free windows: [availability] minus [busy] minus the time before [now].
  final List<TimeWindow> freeWindows;

  DateTime get today => _dateOnly(now);

  /// The citation id of today (for numbers about today's calendar).
  String get todayId => dayCitationId(today);

  int get freeMinutes => freeWindows.fold(0, (s, w) => s + w.minutes);

  int get busyMinutes => busy.fold(0, (s, w) => s + w.minutes);

  /// All ids that a plan may cite.
  Set<String> get citableIds => {
        todayId,
        for (final d in days) d.id,
        for (final r in ledger) r.id,
      };

  Map<String, Object?> toJson() => {
        'now': now.toIso8601String(),
        'todayId': todayId,
        'availability': availability.toJson(),
        'busy': [for (final w in busy) w.toJson()],
        'freeMinutes': freeMinutes,
        'candidates': [for (final c in candidates) c.toJson()],
        'days': [for (final d in days) d.toJson()],
        'ledger': [for (final r in ledger) r.toJson()],
      };
}

/// Builds a [PlanContext] from raw rows.
class PlanContextBuilder {
  const PlanContextBuilder({
    this.historyDays = 14,
    this.dayStartMinutes = 9 * 60,
    this.dayEndMinutes = 18 * 60,
  })  : assert(historyDays > 0),
        assert(dayStartMinutes >= 0 && dayEndMinutes <= 24 * 60),
        assert(dayStartMinutes < dayEndMinutes);

  /// The number of past days in the history window.
  final int historyDays;

  /// The default work hours (minutes after midnight).
  final int dayStartMinutes;
  final int dayEndMinutes;

  /// Builds the context.
  ///
  /// - [tasks]: the tasks of today, of past days and of the history window.
  ///   Open tasks dated today or before become candidates. Done tasks of
  ///   the history window give the estimate and actual minutes.
  /// - [dayResults]: settled days. Only the history window is used.
  /// - [ledger]: ledger rows. Rows of the window and rows of candidates are
  ///   used.
  /// - [busy]: calendar busy windows of today.
  /// - [availability]: the work hours of today. Defaults to
  ///   [dayStartMinutes]..[dayEndMinutes].
  PlanContext build({
    required DateTime now,
    required Iterable<Task> tasks,
    Iterable<DayResult> dayResults = const [],
    Iterable<DayLedgerEntry> ledger = const [],
    Iterable<TimeWindow> busy = const [],
    TimeWindow? availability,
  }) {
    final today = _dateOnly(now);
    final windowStart =
        DateTime(today.year, today.month, today.day - historyDays);
    bool inWindow(DateTime d) => !d.isBefore(windowStart) && d.isBefore(today);

    final ledgerRows = [for (final e in ledger) LedgerRow.fromEntry(e)];

    // Candidates.
    final candidates = <PlanCandidate>[];
    final candidateIds = <String>{};
    for (final t in tasks) {
      if (t.completed || t.isDeleted) continue;
      final date = parseYmd(t.date);
      if (date == null || date.isAfter(today)) continue;
      if (!candidateIds.add(t.id)) continue;
      final age = carryoverAge(
        taskId: t.id,
        date: date,
        today: today,
        ledger: ledgerRows,
      );
      final estimate = t.estimatedMinutes;
      candidates.add(PlanCandidate(
        taskId: t.id,
        title: t.title,
        type: t.type,
        date: date,
        createdAt: t.createdAt,
        goalDate: t.goalDate == null ? null : parseYmd(t.goalDate!),
        estimateMinutes: estimate != null && estimate > 0 ? estimate : null,
        carryoverDays: age.value,
        carryoverCitations: age.citations,
      ),);
    }

    // Minutes of done tasks by day.
    final est = <DateTime, int>{};
    final act = <DateTime, int>{};
    for (final t in tasks) {
      if (!t.completed || t.isDeleted) continue;
      final date = parseYmd(t.date);
      if (date == null || !inWindow(date)) continue;
      final e = t.estimatedMinutes ?? 0;
      final a = t.actualMinutes ?? 0;
      if (e <= 0 || a <= 0) continue;
      est[date] = (est[date] ?? 0) + e;
      act[date] = (act[date] ?? 0) + a;
    }

    final seenDays = <DateTime>{};
    final days = <DaySummary>[
      for (final r in dayResults)
        if (inWindow(_dateOnly(r.date)) && seenDays.add(_dateOnly(r.date)))
          DaySummary(
            date: _dateOnly(r.date),
            won: r.won,
            mustWinsTotal: r.mustWinsTotal,
            mustWinsDone: r.mustWinsDone,
            estimatedMinutes: est[_dateOnly(r.date)] ?? 0,
            actualMinutes: act[_dateOnly(r.date)] ?? 0,
          ),
    ]..sort((a, b) => a.date.compareTo(b.date));

    final keptLedger = [
      for (final r in ledgerRows)
        if (inWindow(r.date) || candidateIds.contains(r.taskId)) r,
    ]..sort((a, b) {
        final c = a.date.compareTo(b.date);
        return c != 0 ? c : a.taskId.compareTo(b.taskId);
      });

    final avail = availability ??
        TimeWindow(
          DateTime(today.year, today.month, today.day, 0, dayStartMinutes),
          DateTime(today.year, today.month, today.day, 0, dayEndMinutes),
        );
    final merged = mergeWindows([
      for (final w in busy)
        if (clip(w, avail) case final c?) c,
    ]);

    // Free time starts at the next 5-minute mark after now.
    final startAt = roundUpTo5Minutes(now);
    final open = startAt.isAfter(avail.start)
        ? (startAt.isBefore(avail.end) ? TimeWindow(startAt, avail.end) : null)
        : avail;
    final free = open == null ? <TimeWindow>[] : subtractWindows(open, merged);

    return PlanContext(
      now: now,
      candidates: candidates,
      days: days,
      ledger: keptLedger,
      availability: avail,
      busy: merged,
      freeWindows: free,
    );
  }
}

/// [t] rounded up to the next 5-minute mark (no change on a mark).
DateTime roundUpTo5Minutes(DateTime t) {
  final base = DateTime(t.year, t.month, t.day, t.hour, t.minute);
  final exact = base == t && t.minute % 5 == 0;
  if (exact) return t;
  final add = 5 - t.minute % 5;
  return DateTime(t.year, t.month, t.day, t.hour, t.minute + add);
}

/// The part of [w] inside [bounds], or null.
TimeWindow? clip(TimeWindow w, TimeWindow bounds) {
  final s = w.start.isBefore(bounds.start) ? bounds.start : w.start;
  final e = w.end.isAfter(bounds.end) ? bounds.end : w.end;
  return e.isAfter(s) ? TimeWindow(s, e) : null;
}

/// Sorts [windows] and merges the ones that overlap or touch.
List<TimeWindow> mergeWindows(Iterable<TimeWindow> windows) {
  final sorted = [
    for (final w in windows)
      if (w.end.isAfter(w.start)) w,
  ]..sort((a, b) => a.start.compareTo(b.start));
  final out = <TimeWindow>[];
  for (final w in sorted) {
    if (out.isNotEmpty && !w.start.isAfter(out.last.end)) {
      final last = out.removeLast();
      out.add(TimeWindow(
        last.start,
        w.end.isAfter(last.end) ? w.end : last.end,
      ),);
    } else {
      out.add(w);
    }
  }
  return out;
}

/// [from] minus the sorted, merged [busy] windows.
List<TimeWindow> subtractWindows(TimeWindow from, List<TimeWindow> busy) {
  final out = <TimeWindow>[];
  var cursor = from.start;
  for (final b in busy) {
    if (!b.end.isAfter(cursor)) continue;
    if (!b.start.isBefore(from.end)) break;
    if (b.start.isAfter(cursor)) out.add(TimeWindow(cursor, b.start));
    if (b.end.isAfter(cursor)) cursor = b.end;
  }
  if (from.end.isAfter(cursor)) out.add(TimeWindow(cursor, from.end));
  return out;
}
