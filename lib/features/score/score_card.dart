import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../ui/spacing.dart';
import 'day_score.dart';
import 'score_providers.dart';

/// The score of today on the Today screen: the W state, the streak and the
/// last 7 days.
class ScoreCard extends ConsumerWidget {
  const ScoreCard({super.key, required this.todayYmd});

  final String todayYmd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(scoreSummaryProvider(todayYmd));
    return ScoreCardView(summary: s);
  }
}

/// The view of [ScoreCard]. Tests use it with a fixed summary.
class ScoreCardView extends StatelessWidget {
  const ScoreCardView({super.key, required this.summary});

  final ScoreSummary summary;

  String _headline() {
    final t = summary.tally;
    switch (t.todayState) {
      case DayState.won:
        return 'Today is a W.';
      case DayState.noPlan:
        return 'No Must-Wins yet.';
      case DayState.open:
      case DayState.lost:
        final noun = t.total == 1 ? 'Must-Win' : 'Must-Wins';
        return '${t.done} of ${t.total} $noun done.';
    }
  }

  String _detail() {
    switch (summary.tally.todayState) {
      case DayState.won:
        return 'All Must-Wins are done.';
      case DayState.noPlan:
        return 'Add one to play today.';
      case DayState.open:
      case DayState.lost:
        return 'Finish all of them to win the day.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final won = summary.tally.todayState == DayState.won;
    final streak = summary.streak;

    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.s12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _headline(),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: won ? cs.primary : null,
                        ),
                      ),
                      Gap.h4,
                      Text(
                        _detail(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Gap.w12,
                Semantics(
                  container: true,
                  label: streak == 1 ? '1 day streak' : '$streak day streak',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '$streak',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        'day streak',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Gap.h12,
            Row(
              children: [
                for (var i = 0; i < summary.week.length; i++) ...[
                  if (i > 0) Gap.w4,
                  Expanded(
                    child: _DayCell(
                      date: summary.week[i].date,
                      state: summary.week[i].state,
                      isToday: i == summary.week.length - 1,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.state,
    required this.isToday,
  });

  final DateTime date;
  final DayState state;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final (Color bg, Color fg, String mark, String spoken) = switch (state) {
      DayState.won => (cs.primary, cs.onPrimary, 'W', 'win'),
      DayState.lost => (cs.errorContainer, cs.onErrorContainer, 'L', 'loss'),
      DayState.open => (Colors.transparent, cs.onSurfaceVariant, '', 'open'),
      DayState.noPlan => (
          Colors.transparent,
          cs.onSurfaceVariant,
          '',
          'no Must-Wins',
        ),
    };
    final weekday = DateFormat.E().format(date);
    return Semantics(
      container: true,
      label: '${isToday ? 'Today' : DateFormat.EEEE().format(date)}: $spoken',
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(8),
                border: bg == Colors.transparent
                    ? Border.all(
                        color: isToday ? cs.primary : cs.outlineVariant,
                        width: isToday ? 2 : 1,
                      )
                    : null,
              ),
              child: Text(
                mark,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          Gap.h4,
          Text(
            weekday.substring(0, 1),
            style: theme.textTheme.labelSmall?.copyWith(
              color: isToday ? cs.primary : cs.onSurfaceVariant,
              fontWeight: isToday ? FontWeight.w700 : null,
            ),
          ),
        ],
      ),
    );
  }
}
