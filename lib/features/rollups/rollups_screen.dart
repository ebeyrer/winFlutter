import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/errors.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/empty_state_card.dart';
import '../../ui/components/error_state.dart';
import '../../ui/components/section_header.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../score/day_score.dart';
import '../share/share_result.dart';
import 'progress_providers.dart';
import 'progress_stats.dart';
import 'results_year_grid.dart';

/// The Progress screen: streaks, W–L counts and the year of results.
class RollupsScreen extends ConsumerWidget {
  const RollupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todayYmd = formatYmd(DateTime.now());
    final async = ref.watch(progressStatsProvider(todayYmd));

    return AppScaffold(
      title: 'Progress',
      actions: [
        if (async.value case final stats? when !stats.isEmpty)
          IconButton(
            tooltip: 'Share results',
            icon: const Icon(Icons.ios_share),
            onPressed: () => showShareResult(context, stats.today),
          ),
      ],
      children: [
        async.when(
          data: (stats) => ProgressView(
            stats: stats,
            onGoToToday: () => context.go('/today'),
          ),
          loading: () => const Padding(
            padding: EdgeInsets.all(AppSpace.s24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => ErrorState(
            title: 'Couldn’t load your progress',
            message: friendlyError(e),
            onRetry: () => ref.invalidate(progressDayResultsProvider),
          ),
        ),
      ],
    );
  }
}

/// The view of the Progress screen. Tests use it with fixed stats.
class ProgressView extends StatelessWidget {
  const ProgressView({super.key, required this.stats, this.onGoToToday});

  final ProgressStats stats;
  final VoidCallback? onGoToToday;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (stats.isEmpty)
          EmptyStateCard(
            icon: Icons.flag_outlined,
            title: 'Your first W shows here.',
            description: 'Finish every Must-Win on a day to win it.',
            ctaLabel: onGoToToday == null ? null : 'Go to Today',
            onCtaPressed: onGoToToday,
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: stats.bestStreak == 0
                    // Never won a day yet: a first goal, not a big "0".
                    ? const _StatTile(
                        label: 'Current streak',
                        value: null,
                        detail: kFirstStreakText,
                        semanticsLabel: 'Current streak: $kFirstStreakText',
                      )
                    : _StatTile(
                        label: 'Current streak',
                        value: '${stats.currentStreak}',
                        detail: stats.currentStreak == 0
                            ? kNoStreakText
                            : _days(stats.currentStreak),
                        semanticsLabel: stats.currentStreak == 0
                            ? 'Current streak: $kNoStreakText'
                            : 'Current streak: ${_days(stats.currentStreak, long: true)}',
                      ),
              ),
              Gap.w12,
              Expanded(
                child: _StatTile(
                  label: 'Best streak',
                  value: '${stats.bestStreak}',
                  detail: _days(stats.bestStreak),
                  semanticsLabel:
                      'Best streak: ${_days(stats.bestStreak, long: true)}',
                ),
              ),
            ],
          ),
          Gap.h12,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _RecordTile(
                  label: 'This month',
                  wins: stats.monthWins,
                  losses: stats.monthLosses,
                ),
              ),
              Gap.w12,
              Expanded(
                child: _RecordTile(
                  label: 'This year',
                  wins: stats.yearWins,
                  losses: stats.yearLosses,
                ),
              ),
            ],
          ),
        ],
        Gap.h24,
        SectionHeader(title: '${stats.today.year}'),
        Card(
          // Keep the grid label and the today line as two nodes.
          semanticContainer: false,
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ResultsYearGrid(stats: stats),
                Gap.h12,
                Text(
                  _todayLine(stats.todayTally),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _days(int n, {bool long = false}) {
    final unit = n == 1 ? 'day' : 'days';
    return long ? '$n $unit' : unit;
  }

  static String _todayLine(DayTally t) {
    switch (t.todayState) {
      case DayState.won:
        return 'Today: W. All Must-Wins are done.';
      case DayState.noPlan:
        return 'Today: no Must-Wins yet.';
      case DayState.open:
      case DayState.lost:
        final noun = t.total == 1 ? 'Must-Win' : 'Must-Wins';
        return 'Today: ${t.done} of ${t.total} $noun done.';
    }
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.detail,
    required this.semanticsLabel,
  });

  final String label;

  /// The big number. Null shows only [detail], as a sentence.
  final String? value;
  final String detail;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      container: true,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Gap.h8,
              if (value == null)
                Text(detail, style: theme.textTheme.titleSmall)
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      value!,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Gap.w4,
                    Text(
                      detail,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({
    required this.label,
    required this.wins,
    required this.losses,
  });

  final String label;
  final int wins;
  final int losses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rate = ProgressStats.winRate(wins, losses);
    final rateText = rate == null ? 'No results yet' : '$rate% won';
    return Semantics(
      container: true,
      label: '$label: $wins W, $losses L. $rateText.',
      excludeSemantics: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Gap.h8,
              Text(
                '$wins–$losses',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Gap.h4,
              Text(
                rateText,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
