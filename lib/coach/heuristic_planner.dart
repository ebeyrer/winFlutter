/// The deterministic fallback planner. It always returns a plan.
///
/// Rules:
/// - Order: goal date (soonest first, none last), then carryover age (oldest
///   first), then type (Must-Win first), then created time, then id.
/// - Capacity: free minutes ÷ the historic over-estimate ratio (1.0 with no
///   history).
/// - Must-Wins: first fit by the order above, at most [kMaxMustWins] (less
///   for an over-planner, see [mustWinCap]). The first candidate is always a
///   Must-Win, even on a full day: one small win still counts.
/// - Nice-to-Dos: the next candidates in order, at most [maxNiceToDos].
/// - Focus blocks: one per Must-Win, first fit in the free windows, sized
///   by estimate × ratio.
/// - Every note with a number cites the day or ledger ids it comes from.
library;

import 'dart:math' as math;

import '../domain/tasks/task.dart';
import '../utils/ymd_utils.dart';
import 'coach_stats.dart';
import 'plan_context.dart';
import 'plan_proposal.dart';

class HeuristicPlanner {
  const HeuristicPlanner({
    this.defaultEstimateMinutes = 30,
    this.maxNiceToDos = 3,
    this.carryoverNoteDays = 3,
  });

  /// The estimate of a task with none.
  final int defaultEstimateMinutes;
  final int maxNiceToDos;

  /// A task that moved for this many days or more gets a note.
  final int carryoverNoteDays;

  /// The order of the candidates (see the library doc).
  static int compareCandidates(PlanCandidate a, PlanCandidate b) {
    final ga = a.goalDate;
    final gb = b.goalDate;
    if (ga != null || gb != null) {
      if (ga == null) return 1;
      if (gb == null) return -1;
      final c = ga.compareTo(gb);
      if (c != 0) return c;
    }
    final carry = b.carryoverDays.compareTo(a.carryoverDays);
    if (carry != 0) return carry;
    final type = a.type.index.compareTo(b.type.index);
    if (type != 0) return type;
    final created = a.createdAt.compareTo(b.createdAt);
    if (created != 0) return created;
    return a.taskId.compareTo(b.taskId);
  }

  /// The candidates in plan order.
  List<PlanCandidate> rank(PlanContext ctx) =>
      [...ctx.candidates]..sort(compareCandidates);

  PlanProposal plan(PlanContext ctx) {
    final ratio = overEstimateRatio(ctx.days);
    final cap = mustWinCap(ctx.days, hardCap: kMaxMustWins);
    final rate = finishRate(ctx.days);
    final avgDone = averageDonePerDay(ctx.days);
    final free = ctx.freeMinutes;
    final capacity = capacityMinutes(free, ratio.value);

    final ranked = rank(ctx);
    final mustWins = <PlanCandidate>[];
    final rest = <PlanCandidate>[];
    var remaining = capacity;
    for (final c in ranked) {
      final est = c.estimateMinutes ?? defaultEstimateMinutes;
      final fits = est <= remaining;
      if (mustWins.length < cap.value && (fits || mustWins.isEmpty)) {
        mustWins.add(c);
        remaining = math.max(0, remaining - est);
      } else {
        rest.add(c);
      }
    }
    final niceToDos = rest.take(maxNiceToDos).toList();
    final leftOut = rest.length - niceToDos.length;

    final blocks = _focusBlocks(ctx, mustWins, ratio.value);

    final notes = <PlanNote>[
      ..._capacityNotes(ctx, free, capacity, ratio),
      if (rate != null)
        PlanNote(
          text: 'You finished ${(rate.value * 100).round()}% of your '
              'Must-Wins over the last ${rate.citations.length} '
              '${rate.citations.length == 1 ? 'day' : 'days'}.',
          citations: rate.citations,
        )
      else
        const PlanNote(
          text: 'No history yet. The coach learns from the days you finish.',
        ),
      if (cap.hasHistory &&
          cap.value < kMaxMustWins &&
          ranked.length > cap.value &&
          avgDone != null)
        PlanNote(
          text: 'You finished ${_oneDecimal(avgDone.value)} '
              '${_oneDecimal(avgDone.value) == '1' ? 'Must-Win' : 'Must-Wins'} a day '
              'on average, so this plan has ${cap.value}. '
              'Win the day, then add more.',
          citations: cap.citations,
        ),
      for (final c in mustWins.followedBy(niceToDos))
        if (c.carryoverDays >= carryoverNoteDays &&
            c.carryoverCitations.isNotEmpty)
          PlanNote(
            text: '"${c.title}" has moved for ${c.carryoverDays} days. '
                'Do it first, make it smaller, or drop it.',
            citations: c.carryoverCitations,
          ),
      if (leftOut > 0)
        PlanNote(
          text: '$leftOut open ${leftOut == 1 ? 'task is' : 'tasks are'} '
              'not in this plan.',
          citations: [ctx.todayId],
        ),
    ];

    return PlanProposal(
      source: PlanSource.heuristic,
      capacityMinutes: capacity,
      mustWins: [for (final c in mustWins) _item(ctx, c, mustWin: true)],
      niceToDos: [for (final c in niceToDos) _item(ctx, c, mustWin: false)],
      focusBlocks: blocks,
      notes: notes,
    );
  }

  List<PlanNote> _capacityNotes(
    PlanContext ctx,
    int free,
    int capacity,
    CitedStat<double> ratio,
  ) {
    if (free <= 0) {
      return [
        PlanNote(
          text: 'No free time is left in your day. '
              'Pick one small Must-Win.',
          citations: [ctx.todayId],
        ),
      ];
    }
    final busy = ctx.busyMinutes;
    final freeText = busy > 0
        ? 'You have ${formatMinutes(free)} free after '
            '${formatMinutes(busy)} of calendar events.'
        : 'You have ${formatMinutes(free)} free today.';
    if (ratio.hasHistory && ratio.value > 1.0) {
      return [
        PlanNote(text: freeText, citations: [ctx.todayId]),
        PlanNote(
          text: 'Your tasks took ${ratio.value.toStringAsFixed(1)}x your '
              'estimates, so the plan uses ${formatMinutes(capacity)}.',
          citations: ratio.citations,
        ),
      ];
    }
    return [
      PlanNote(text: freeText, citations: [ctx.todayId]),
    ];
  }

  PlanItem _item(PlanContext ctx, PlanCandidate c, {required bool mustWin}) {
    final reasons = <String>[];
    final goal = c.goalDate;
    if (goal != null) {
      final days = calendarDaysBetween(ctx.today, goal);
      reasons.add(switch (days) {
        < -1 => 'Goal date passed ${-days} days ago',
        -1 => 'Goal date was yesterday',
        0 => 'Due today',
        1 => 'Due tomorrow',
        < 8 => 'Due in $days days',
        _ => 'Goal date ${friendlyYmd(formatYmd(goal))}',
      },);
    }
    if (c.carryoverDays > 0) {
      reasons.add(c.carryoverCitations.isNotEmpty
          ? 'Carried for ${c.carryoverDays} '
              '${c.carryoverDays == 1 ? 'day' : 'days'}'
          : 'Still open from an earlier day',);
    }
    if (reasons.isEmpty) {
      reasons.add(switch ((mustWin, c.type)) {
        (true, TaskType.mustWin) => 'You marked it a Must-Win',
        (true, TaskType.niceToDo) => 'Fits in your free time',
        (false, _) => 'If time allows',
      },);
    }
    return PlanItem(
      taskId: c.taskId,
      title: c.title,
      // The shared schema allows 1..720 (tasks.estimate_minutes allows up
      // to 1440).
      estimateMinutes:
          (c.estimateMinutes ?? defaultEstimateMinutes).clamp(1, 720),
      reason: reasons.join('. '),
      citations: c.carryoverCitations,
    );
  }

  List<FocusBlock> _focusBlocks(
    PlanContext ctx,
    List<PlanCandidate> mustWins,
    double ratio,
  ) {
    final windows = [...ctx.freeWindows];
    final out = <FocusBlock>[];
    for (final c in mustWins) {
      final est = c.estimateMinutes ?? defaultEstimateMinutes;
      var minutes = (est * ratio).ceil();
      minutes = ((minutes + 4) ~/ 5) * 5;
      minutes = minutes.clamp(5, 240);
      final i = windows.indexWhere((w) => w.minutes >= minutes);
      if (i < 0) continue;
      final w = windows[i];
      out.add(
          FocusBlock(startsAt: w.start, minutes: minutes, taskId: c.taskId),);
      final next = w.start.add(Duration(minutes: minutes));
      if (w.end.isAfter(next)) {
        windows[i] = TimeWindow(next, w.end);
      } else {
        windows.removeAt(i);
      }
    }
    return out;
  }
}

/// `2` for 2.0, `1.5` for 1.5.
String _oneDecimal(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1);
}
