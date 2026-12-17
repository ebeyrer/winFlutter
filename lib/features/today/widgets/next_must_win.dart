import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';
import '../today_models.dart';

/// The id of the Must-Win to do next: the first one not done, in list order.
///
/// Returns null when every task is done, or when there are none.
String? nextMustWinId(Iterable<TodayTask> mustWins) {
  for (final task in mustWins) {
    if (!task.completed) return task.id;
  }
  return null;
}

/// Sets the next Must-Win apart from the rest of the list with a soft
/// accent background. No border, no motion.
///
/// When [active] is false it returns [child] as is, so the list keeps one
/// shape for every row.
class NextMustWinHighlight extends StatelessWidget {
  const NextMustWinHighlight({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!active) return child;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
      // A Material, so that the row's ink splash shows on the background.
      child: Material(
        color: AppTokens.of(context).accentSoft,
        borderRadius: BorderRadius.circular(AppSpace.s12),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// The small "Next" word under the title of the next Must-Win.
///
/// Screen readers hear "Next Must-Win", read with the rest of the row.
class NextMustWinLabel extends StatelessWidget {
  const NextMustWinLabel({super.key});

  static const text = 'Next';
  static const semanticsLabel = 'Next Must-Win';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      semanticsLabel: semanticsLabel,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
