import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';
import '../../onboarding/year_grid.dart' show YearGrid;
import '../progress_stats.dart';

/// The top of the Progress screen: is the user winning the year?
///
/// It shows the year W–L record, the win rate and the days left, plus a bar
/// of the year so far split into W, L and days with no result.
class YearHeroCard extends StatelessWidget {
  const YearHeroCard({super.key, required this.stats});

  final ProgressStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final year = stats.today.year;
    final wins = stats.yearWins;
    final losses = stats.yearLosses;
    final day = YearGrid.dayOfYear(stats.today);
    final total = YearGrid.daysInYear(year);
    final left = total - day;
    final rate = ProgressStats.winRate(wins, losses);
    final verdict = yearVerdict(year, wins, losses);
    final leftText = left == 1 ? '1 day left' : '$left days left';
    final rateText = rate == null ? 'No results yet' : '$rate% of days won';
    final winning = wins > losses;

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$verdict $wins W, $losses L this year. $rateText. $leftText.',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                verdict,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: winning ? t.win : t.ink,
                ),
              ),
              Gap.h8,
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  _Count(value: wins, letter: 'W', color: t.win),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.s8,
                    ),
                    child: Text(
                      '–',
                      style: theme.textTheme.displaySmall
                          ?.copyWith(color: t.muted),
                    ),
                  ),
                  _Count(value: losses, letter: 'L', color: t.loss),
                ],
              ),
              Gap.h12,
              _YearBar(
                wins: wins,
                losses: losses,
                elapsed: day,
                total: total,
              ),
              Gap.h8,
              Text(
                '$rateText · Day $day of $total · $leftText',
                style: theme.textTheme.bodyMedium?.copyWith(color: t.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    required this.value,
    required this.letter,
    required this.color,
  });

  final int value;
  final String letter;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$value',
          style: theme.textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            height: 1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Gap.w4,
        Text(
          letter,
          style: theme.textTheme.titleLarge?.copyWith(
            color: color,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

/// The year as one bar: W, then L, then the rest of the elapsed days, then
/// the days still to come.
class _YearBar extends StatelessWidget {
  const _YearBar({
    required this.wins,
    required this.losses,
    required this.elapsed,
    required this.total,
  });

  final int wins;
  final int losses;
  final int elapsed;
  final int total;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    final ink = Theme.of(context).colorScheme.onSurface;
    final none = (elapsed - wins - losses).clamp(0, total);
    final future = (total - elapsed).clamp(0, total);
    Widget part(int flex, Color color) => flex == 0
        ? const SizedBox.shrink()
        : Expanded(flex: flex, child: ColoredBox(color: color));
    return ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusSmall),
      child: SizedBox(
        height: 10,
        child: Row(
          children: [
            part(wins, t.win),
            if (wins > 0 && losses > 0) const SizedBox(width: 2),
            part(losses, t.loss),
            part(none, ink.withValues(alpha: 0.14)),
            part(future, ink.withValues(alpha: 0.05)),
          ],
        ),
      ),
    );
  }
}
