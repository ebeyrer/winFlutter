import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/theme.dart';
import '../../ui/spacing.dart';
import '../rollups/progress_providers.dart';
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
    final stats = ref.watch(progressStatsProvider(todayYmd)).value;
    return ScoreCardView(
      summary: s,
      year: stats == null
          ? null
          : (wins: stats.yearWins, losses: stats.yearLosses),
      onOpenProgress: () => context.go('/settings/rollups'),
    );
  }
}

/// The view of [ScoreCard]. Tests use it with a fixed summary.
class ScoreCardView extends StatelessWidget {
  const ScoreCardView({
    super.key,
    required this.summary,
    this.year,
    this.onOpenProgress,
  });

  final ScoreSummary summary;

  /// The W–L record of this year so far. Null hides the record.
  final ({int wins, int losses})? year;

  /// Opens the Progress screen. Null hides the link.
  final VoidCallback? onOpenProgress;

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
    final t = AppTokens.of(context);
    final won = summary.tally.todayState == DayState.won;
    final streak = summary.streak;

    return Semantics(
      container: true,
      child: AnimatedContainer(
        duration: kMotionMedium,
        curve: kMotionCurve,
        padding: const EdgeInsets.all(AppSpace.s16),
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(kRadiusMedium),
          border: Border.all(
            // Light mode groups by shade, not by an outline. The transparent
            // 1 px border keeps the size the same when the day is won.
            color: won
                ? t.win
                : (theme.brightness == Brightness.dark
                    ? t.hairline
                    : Colors.transparent),
            width: won ? 2 : 1,
          ),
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
                          color: won ? t.win : null,
                        ),
                      ),
                      Gap.h4,
                      Text(
                        _detail(),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Gap.w12,
                if (streak == 0)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Text(
                      summary.hasEverWon ? kNoStreakText : kFirstStreakText,
                      key: const Key('score_card_no_streak'),
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  Semantics(
                    container: true,
                    label: streak == 1 ? '1 day streak' : '$streak day streak',
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '$streak',
                          style: theme.textTheme.displaySmall?.copyWith(
                            height: 1,
                          ),
                        ),
                        Gap.h4,
                        Text(
                          'day streak',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            Gap.h16,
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
            if (onOpenProgress != null) ...[
              Gap.h12,
              _ProgressLink(
                year: summary.today.year,
                record: year,
                onTap: onOpenProgress!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The link from the score card to the Progress screen, with the year
/// record so far.
class _ProgressLink extends StatelessWidget {
  const _ProgressLink({
    required this.year,
    required this.record,
    required this.onTap,
  });

  final int year;
  final ({int wins, int losses})? record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final r = record;
    final recordText = r == null ? null : '$year: ${r.wins} W · ${r.losses} L';
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      label: r == null
          ? 'See progress'
          : 'See progress. $year so far: ${r.wins} W, ${r.losses} L.',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadiusSmall),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Icon(Icons.insights_rounded, size: 20, color: t.muted),
              Gap.w8,
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${recordText ?? 'Your year so far'}  ',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      TextSpan(
                        text: 'See progress',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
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
    final t = AppTokens.of(context);
    final (Color bg, Color fg, String mark, String spoken) = switch (state) {
      DayState.won => (t.win, t.onWin, 'W', 'win'),
      DayState.lost => (t.loss, t.onLoss, 'L', 'loss'),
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
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: AnimatedContainer(
              duration: kMotionShort,
              curve: kMotionCurve,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(kRadiusSmall),
                border: bg == Colors.transparent
                    ? Border.all(
                        color: isToday ? t.ink : t.hairline,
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
              color: isToday ? t.ink : cs.onSurfaceVariant,
              fontWeight: isToday ? FontWeight.w800 : null,
            ),
          ),
        ],
      ),
    );
  }
}
