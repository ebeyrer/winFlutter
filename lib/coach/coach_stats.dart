/// Pure coach statistics. Each result has the ids it was computed from, so
/// a note that shows the number can cite them.
library;

import 'dart:math' as math;

import 'plan_context.dart';

/// A number and the citation ids that it comes from.
class CitedStat<T> {
  const CitedStat(this.value, this.citations);

  final T value;
  final List<String> citations;

  bool get hasHistory => citations.isNotEmpty;

  @override
  String toString() => 'CitedStat($value, $citations)';
}

/// The smallest number of days with timing before the estimate ratio is
/// used. With fewer days the ratio is 1.0.
const int kMinRatioSamples = 3;

/// The smallest number of settled days before the finish rate changes the
/// Must-Win cap.
const int kMinCapSamples = 3;

/// Bounds of the over-estimate ratio.
const double kMinRatio = 1.0;
const double kMaxRatio = 3.0;

/// The share of Must-Wins that were done over [days] (0..1).
///
/// Null when no day has a Must-Win.
CitedStat<double>? finishRate(Iterable<DaySummary> days) {
  var total = 0;
  var done = 0;
  final ids = <String>[];
  for (final d in days) {
    if (d.mustWinsTotal <= 0) continue;
    total += d.mustWinsTotal;
    done += d.mustWinsDone;
    ids.add(d.id);
  }
  if (total == 0) return null;
  return CitedStat(done / total, ids);
}

/// The mean number of Must-Wins done per settled day. Null with no days.
CitedStat<double>? averageDonePerDay(Iterable<DaySummary> days) {
  final list = days.toList();
  if (list.isEmpty) return null;
  final done = list.fold<int>(0, (s, d) => s + d.mustWinsDone);
  return CitedStat(done / list.length, [for (final d in list) d.id]);
}

/// How much longer tasks take than their estimates: the sum of actual
/// minutes divided by the sum of estimates, over days that have both.
///
/// The value is in [kMinRatio]..[kMaxRatio]. It is 1.0 with no citations
/// when fewer than [kMinRatioSamples] days have timing (a new user).
CitedStat<double> overEstimateRatio(Iterable<DaySummary> days) {
  var est = 0;
  var act = 0;
  final ids = <String>[];
  for (final d in days) {
    if (!d.hasTiming) continue;
    est += d.estimatedMinutes;
    act += d.actualMinutes;
    ids.add(d.id);
  }
  if (ids.length < kMinRatioSamples || est <= 0) {
    return const CitedStat(1.0, []);
  }
  final raw = act / est;
  final clamped = raw.clamp(kMinRatio, kMaxRatio).toDouble();
  // Round to 0.1 so that the note and the math use the same number.
  return CitedStat((clamped * 10).round() / 10, ids);
}

/// The days that an open task has moved, from its open ledger rows and its
/// scheduled [date]. The citations are the open ledger rows of the task.
CitedStat<int> carryoverAge({
  required String taskId,
  required DateTime date,
  required DateTime today,
  required Iterable<LedgerRow> ledger,
}) {
  var oldest = DateTime(date.year, date.month, date.day);
  final t = DateTime(today.year, today.month, today.day);
  final rows = [
    for (final r in ledger)
      if (r.taskId == taskId && !r.completed && r.date.isBefore(t)) r,
  ]..sort((a, b) => a.date.compareTo(b.date));
  if (rows.isNotEmpty && rows.first.date.isBefore(oldest)) {
    oldest = rows.first.date;
  }
  final age = math.max(0, calendarDaysBetween(oldest, t));
  return CitedStat(age, [for (final r in rows) r.id]);
}

/// The minutes to plan: [freeMinutes] divided by [ratio], rounded down to
/// 5 minutes.
int capacityMinutes(int freeMinutes, double ratio) {
  if (freeMinutes <= 0) return 0;
  final r = ratio < kMinRatio ? kMinRatio : ratio;
  final raw = (freeMinutes / r).floor();
  return raw - raw % 5;
}

/// The number of Must-Wins to plan (1..[hardCap]).
///
/// With at least [kMinCapSamples] settled days and a finish rate under 60%
/// (an over-planner), the cap is the mean done per day, rounded. Otherwise
/// it is [hardCap].
CitedStat<int> mustWinCap(Iterable<DaySummary> days, {int hardCap = 3}) {
  final list = days.toList();
  if (list.length < kMinCapSamples) return CitedStat(hardCap, const []);
  final rate = finishRate(list);
  final avg = averageDonePerDay(list);
  if (rate == null || avg == null || rate.value >= 0.6) {
    return CitedStat(hardCap, const []);
  }
  final cap = avg.value.round().clamp(1, hardCap);
  return CitedStat(cap, avg.citations);
}

/// Formats minutes as `45m` or `2h 40m`.
String formatMinutes(int minutes) {
  if (minutes < 60) return '${minutes}m';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}
