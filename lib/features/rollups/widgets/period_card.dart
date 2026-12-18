import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../app/theme.dart';
import '../../../ui/components/fit_segments.dart';
import '../../../ui/spacing.dart';
import '../progress_stats.dart';
import '../daily_scores.dart';

/// The W–L record of this week, month or year, against the one before.
class PeriodCard extends StatefulWidget {
  const PeriodCard({
    super.key,
    required this.stats,
    this.showScores = false,
    this.initial = ProgressPeriod.month,
  });

  final bool showScores;
  final ProgressStats stats;
  final ProgressPeriod initial;

  @override
  State<PeriodCard> createState() => _PeriodCardState();
}

class _PeriodCardState extends State<PeriodCard> {
  late ProgressPeriod _period = widget.initial;

  static String _title(ProgressPeriod p, PeriodRecord r) => switch (p) {
        ProgressPeriod.week => 'This week',
        ProgressPeriod.month => DateFormat.MMMM().format(r.start),
        ProgressPeriod.year => '${r.start.year}',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final c = comparePeriod(widget.stats.results, _period, widget.stats.today);
    final cur = c.current;
    final rate = cur.winRate;
    final title = _title(_period, cur);
    final rateText = rate == null ? 'No results yet' : '$rate% won';
    final delta = c.deltaPoints;
    final prev = _period.previousLabel;

    final String deltaText;
    final IconData deltaIcon;
    final Color deltaColor;
    if (delta == null) {
      deltaText = c.previous.hasResults
          ? 'No results yet to compare'
          : 'No results $prev to compare';
      deltaIcon = Icons.remove_rounded;
      deltaColor = t.muted;
    } else if (delta > 0) {
      deltaText = 'Up $delta points vs $prev';
      deltaIcon = Icons.trending_up_rounded;
      deltaColor = t.win;
    } else if (delta < 0) {
      deltaText = 'Down ${-delta} points vs $prev';
      deltaIcon = Icons.trending_down_rounded;
      deltaColor = t.loss;
    } else {
      deltaText = 'Same as $prev';
      deltaIcon = Icons.trending_flat_rounded;
      deltaColor = t.muted;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FitSegments(
              child: SegmentedButton<ProgressPeriod>(
                showSelectedIcon: false,
                segments: [
                  for (final p in ProgressPeriod.values)
                    ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {_period},
                onSelectionChanged: (s) => setState(() => _period = s.first),
              ),
            ),
            Gap.h16,
            Semantics(
              container: true,
              excludeSemantics: true,
              liveRegion: true,
              label: '$title: ${cur.wins} W, ${cur.losses} L. $rateText. '
                  '$deltaText.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  Gap.h4,
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '${cur.wins}–${cur.losses}',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Gap.w8,
                      Flexible(
                        child: Text(
                          rateText,
                          style: theme.textTheme.bodyLarge
                              ?.copyWith(color: t.muted),
                        ),
                      ),
                    ],
                  ),
                  Gap.h8,
                  Row(
                    children: [
                      Icon(deltaIcon, size: 20, color: deltaColor),
                      Gap.w4,
                      Expanded(
                        child: Text(
                          deltaText,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: delta == null || delta == 0
                                ? t.muted
                                : deltaColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (widget.showScores) DailyScores(comparison: c),
          ],
        ),
      ),
    );
  }
}
