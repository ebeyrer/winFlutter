import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';
import '../../score/day_score.dart';
import '../progress_stats.dart';

/// The current streak, with the best streak as the goal to beat.
class StreakCard extends StatelessWidget {
  const StreakCard({super.key, required this.stats});

  final ProgressStats stats;

  static String days(int n) => n == 1 ? '1 day' : '$n days';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    final current = stats.currentStreak;
    final best = stats.bestStreak;
    final neverWon = best == 0;
    final isBest = current > 0 && current >= best;

    final String detail;
    if (neverWon) {
      detail = kFirstStreakText;
    } else if (current == 0) {
      detail = kNoStreakText;
    } else if (isBest) {
      detail = 'Your best streak ever. Every W sets a new record.';
    } else {
      final toGo = best - current + 1;
      detail = '${days(toGo)} to beat your best of ${days(best)}.';
    }

    final currentLabel = neverWon || current == 0
        ? 'Current streak: $detail'
        : 'Current streak: ${days(current)}';
    final bestLabel = 'Best streak: ${days(best)}';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    excludeSemantics: true,
                    label: currentLabel,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _Label('Current streak'),
                        Gap.h4,
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.local_fire_department_rounded,
                              size: 28,
                              color: current > 0 ? t.win : t.muted,
                            ),
                            Gap.w4,
                            Text(
                              '$current',
                              style: theme.textTheme.displaySmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                height: 1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            Gap.w4,
                            Text(
                              current == 1 ? 'day' : 'days',
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(color: t.muted),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: bestLabel,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const _Label('Best'),
                      Gap.h4,
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.emoji_events_outlined,
                            size: 20,
                            color: t.muted,
                          ),
                          Gap.w4,
                          Text(
                            '$best',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!neverWon) ...[
              Gap.h12,
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kRadiusSmall),
                  child: LinearProgressIndicator(
                    value: best == 0 ? 0 : (current / best).clamp(0.0, 1.0),
                    minHeight: 8,
                    color: t.win,
                    backgroundColor:
                        theme.colorScheme.onSurface.withValues(alpha: 0.08),
                  ),
                ),
              ),
            ],
            Gap.h8,
            Text(
              detail,
              style: theme.textTheme.bodyMedium?.copyWith(color: t.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.labelLarge?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
