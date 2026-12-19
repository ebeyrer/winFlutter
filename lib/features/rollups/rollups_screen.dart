import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/errors.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/settings_avatar.dart';
import '../../ui/components/empty_state_card.dart';
import '../../ui/components/error_state.dart';
import '../../ui/components/section_header.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../score/day_score.dart';
import '../score/day_ledger.dart';
import '../score/score_providers.dart';
import '../share/share_result.dart';
import 'progress_providers.dart';
import 'progress_stats.dart';
import 'results_year_grid.dart';
import 'widgets/month_calendar.dart';
import 'widgets/period_card.dart';
import 'widgets/streak_card.dart';
import 'widgets/win_rate_trend_chart.dart';
import 'widgets/year_hero_card.dart';

/// The Progress screen: is the user winning the year? The year record,
/// streaks, this period against the last, the weekly trend and the history.
class RollupsScreen extends ConsumerWidget {
  const RollupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todayYmd = formatYmd(DateTime.now());
    final async = ref.watch(progressStatsProvider(todayYmd));

    return AppScaffold(
      title: 'Progress',
      actions: const [SettingsAvatar()],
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
            onRetry: () {
              ref.invalidate(dayLedgerProvider);
              ref.invalidate(myDayResultsProvider);
              ref.invalidate(progressDayResultsProvider);
            },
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
          YearHeroCard(stats: stats),
          Gap.h12,
          StreakCard(stats: stats),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.chevron_right),
              label: const Text('Compare'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AppScaffold(
                    title: 'Compare',
                    children: [
                      PeriodCard(stats: stats, showScores: true),
                      const SectionHeader(title: 'Win rate by week'),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: WinRateTrendChart(
                            weeks: weeklyRecords(
                              stats.results,
                              stats.today,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.s8,
                AppSpace.s8,
                AppSpace.s8,
                AppSpace.s16,
              ),
              child: MonthCalendar(stats: stats),
            ),
          ),
          Gap.h12,
          FilledButton.icon(
            onPressed: () => showShareResult(context, stats.today),
            icon: const Icon(Icons.ios_share),
            label: Text(
              stats.todayTally.allDone ? 'Share your W' : 'Share results',
            ),
          ),
        ],
        SectionHeader(title: '${stats.today.year} at a glance'),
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
