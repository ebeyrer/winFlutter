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
    final detail = neverWon ? kFirstStreakText : kNoStreakText;
    final currentLabel = neverWon || current == 0
        ? 'Current streak: $detail'
        : 'Current streak: ${days(current)}';
    final bestLabel = 'Best streak: ${days(best)}';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: currentLabel,
                  child: Text(
                    '$current-day streak',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: t.win,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: bestLabel,
                  child: Text('Best ${days(best)}'),
                ),
              ],
            ),
            if (current == 0) Text(detail, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
