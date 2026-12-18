import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';

/// The progress of a task list, for its section header: one small segment
/// per task (a bar past [maxSegments]) and "1 of 3".
///
/// When every task of an [emphasized] list (the Must-Wins) is done, it
/// turns to the win colour and reads "All done".
class TaskListProgress extends StatelessWidget {
  const TaskListProgress({
    super.key,
    required this.done,
    required this.total,
    this.emphasized = false,
  });

  final int done;
  final int total;
  final bool emphasized;

  static const int maxSegments = 5;

  static String semanticsFor(int done, int total) => '$done of $total done';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(context);
    final complete = total > 0 && done >= total;
    final won = emphasized && complete;
    final fill = won
        ? tokens.win
        : emphasized
            ? theme.colorScheme.primary
            : tokens.muted;
    final track = tokens.hairline;

    Widget segment(bool on) => AnimatedContainer(
          duration: kMotionShort,
          curve: kMotionCurve,
          width: 14,
          height: 6,
          decoration: BoxDecoration(
            color: on ? fill : track,
            borderRadius: BorderRadius.circular(3),
          ),
        );

    final bar = total <= maxSegments
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < total; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                segment(i < done),
              ],
            ],
          )
        : SizedBox(
            width: 56,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: total == 0 ? 0 : done / total),
                duration: kMotionShort,
                curve: kMotionCurve,
                builder: (context, v, _) => LinearProgressIndicator(
                  value: v,
                  minHeight: 6,
                  color: fill,
                  backgroundColor: track,
                ),
              ),
            ),
          );

    final label = won ? 'All done' : '$done of $total';
    return Semantics(
      label: semanticsFor(done, total),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          bar,
          Gap.w8,
          AnimatedSwitcher(
            duration: kMotionShort,
            child: Text(
              label,
              key: ValueKey(label),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: won
                    ? tokens.win
                    : emphasized
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
