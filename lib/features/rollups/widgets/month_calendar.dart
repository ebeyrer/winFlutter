import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';
import '../../score/day_score.dart';
import '../progress_stats.dart';
import '../daily_scores.dart';

/// One month of results as a calendar, with buttons for the months before.
///
/// Each day shows a W or an L as a letter on its color, so the result does
/// not rely on color alone. Today has an outline.
class MonthCalendar extends ConsumerStatefulWidget {
  const MonthCalendar({super.key, required this.stats});

  final ProgressStats stats;

  @override
  ConsumerState<MonthCalendar> createState() => _MonthCalendarState();
}

class _MonthCalendarState extends ConsumerState<MonthCalendar> {
  bool _scoresRequested = false;

  @override
  void didUpdateWidget(MonthCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stats != widget.stats) _scoresRequested = false;
  }

  late DateTime _month =
      DateTime(widget.stats.today.year, widget.stats.today.month);

  DateTime get _thisMonth =>
      DateTime(widget.stats.today.year, widget.stats.today.month);

  /// The first month with a result, or this month.
  DateTime get _firstMonth {
    DateTime? first;
    for (final d in widget.stats.results.keys) {
      if (first == null || d.isBefore(first)) first = d;
    }
    return first == null ? _thisMonth : DateTime(first.year, first.month);
  }

  void _shift(int months) {
    setState(() {
      _scoresRequested = false;
      _month = DateTime(_month.year, _month.month + months);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final stats = widget.stats;
    final monthName = DateFormat.yMMMM().format(_month);
    final canBack = _month.isAfter(_firstMonth);
    final canForward = _month.isBefore(_thisMonth);

    var wins = 0;
    var losses = 0;
    for (final e in stats.results.entries) {
      if (e.key.year == _month.year && e.key.month == _month.month) {
        e.value ? wins++ : losses++;
      }
    }

    final first = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final last = DateTime(_month.year, _month.month, daysInMonth);
    final range = (first, last.isAfter(stats.today) ? stats.today : last);
    // Keep a single lazy month query alive across modal dismissals.
    if (_scoresRequested) ref.listen(dailyScoresProvider(range), (_, __) {});
    void openDay(DateTime date) {
      if (!_scoresRequested) setState(() => _scoresRequested = true);
      showScore(context, date, stats.stateOf(date), range: range);
    }

    final lead = first.weekday - DateTime.monday;
    final cells = lead + daysInMonth;
    final rows = (cells / 7).ceil();
    // Monday first, as in the year grid.
    final weekdayNames = [
      for (var i = 0; i < 7; i++)
        DateFormat.E().format(DateTime(2024, 1, 1 + i)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed: canBack ? () => _shift(-1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                label: '$monthName: $wins W, $losses L',
                excludeSemantics: true,
                child: Column(
                  children: [
                    Text(
                      monthName,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '$wins W · $losses L',
                      textAlign: TextAlign.center,
                      style:
                          theme.textTheme.bodySmall?.copyWith(color: t.muted),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: canForward ? () => _shift(1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        Gap.h8,
        ExcludeSemantics(
          child: Row(
            children: [
              for (final n in weekdayNames)
                Expanded(
                  child: Text(
                    n.substring(0, 1),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: t.muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Gap.h4,
        for (var r = 0; r < rows; r++)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.s4),
            child: Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: () {
                        final day = r * 7 + c - lead + 1;
                        if (day < 1 || day > daysInMonth) {
                          return const AspectRatio(aspectRatio: 1);
                        }
                        return _DayCell(
                          date: DateTime(_month.year, _month.month, day),
                          stats: stats,
                          onOpen: openDay,
                        );
                      }(),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.stats,
    required this.onOpen,
  });

  final ValueChanged<DateTime> onOpen;

  final DateTime date;
  final ProgressStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final today = stats.today;
    final isToday = date == today;
    final isFuture = date.isAfter(today);
    final state = stats.stateOf(date);
    final ink = theme.colorScheme.onSurface;

    final (Color bg, Color fg, String mark, String spoken) = isFuture
        ? (Colors.transparent, t.muted.withValues(alpha: 0.6), '', 'to come')
        : switch (state) {
            DayState.won => (t.win, t.onWin, 'W', 'W'),
            DayState.lost => (t.loss, t.onLoss, 'L', 'L'),
            DayState.open => (
                Colors.transparent,
                t.ink,
                '',
                '${stats.todayTally.done} of ${stats.todayTally.total} '
                    'Must-Wins done',
              ),
            DayState.noPlan => (
                ink.withValues(alpha: 0.06),
                t.muted,
                '',
                'no result',
              ),
          };
    final label = '${isToday ? 'Today, ' : ''}'
        '${DateFormat.MMMMd().format(date)}: $spoken';

    return Semantics(
      container: true,
      label: label,
      button: !isFuture,
      onTap: isFuture ? null : () => onOpen(date),
      excludeSemantics: true,
      child: GestureDetector(
        onTap: isFuture ? null : () => onOpen(date),
        child: AspectRatio(
          aspectRatio: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(kRadiusSmall),
              border: isToday ? Border.all(color: t.ink, width: 2) : null,
            ),
            child: Stack(
              children: [
                Positioned(
                  top: 3,
                  left: 5,
                  child: Text(
                    '${date.day}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: mark.isEmpty ? fg : fg.withValues(alpha: 0.85),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (mark.isNotEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        mark,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
