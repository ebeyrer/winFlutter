import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/links.dart';
import '../../ui/spacing.dart';
import '../onboarding/year_grid.dart' show YearGrid;

/// Returns the text that the user shares after a W.
String dayWonShareText({required DateTime date, required int streak}) {
  final day = YearGrid.dayOfYear(date);
  final total = YearGrid.daysInYear(date.year);
  final streakText = streak > 1 ? ' $streak-day streak.' : '';
  return 'I won day $day of $total.$streakText #WinTheYear '
      'Join me: $testFlightLink';
}

/// Shows the celebration after the last Must-Win of today is done.
///
/// It gives one heavy haptic. Reduced motion skips the stamp animation.
Future<void> showDayWonCelebration(
  BuildContext context, {
  required DateTime date,
  required int streak,
}) async {
  await HapticFeedback.heavyImpact();
  if (!context.mounted) return;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, __) => _DayWonDialog(date: date, streak: streak),
    transitionBuilder: (ctx, anim, _, child) {
      final reduce = MediaQuery.of(ctx).disableAnimations;
      if (reduce) return child;
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.85, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _DayWonDialog extends StatelessWidget {
  const _DayWonDialog({required this.date, required this.streak});

  final DateTime date;
  final int streak;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final day = YearGrid.dayOfYear(date);
    final total = YearGrid.daysInYear(date.year);
    final streakLine = streak > 1
        ? '$streak W days in a row.'
        : 'Day one of a new streak.';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Material(
          color: cs.surface,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: 'W',
                  excludeSemantics: true,
                  child: Container(
                    width: 96,
                    height: 96,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'W',
                      style: theme.textTheme.displayMedium?.copyWith(
                        color: cs.onPrimary,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                Gap.h16,
                Text(
                  'Day $day won.',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  textAlign: TextAlign.center,
                ),
                Gap.h8,
                Text(
                  '$streakLine ${total - day} days left to win this year.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                Gap.h24,
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ),
                Gap.h8,
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: () {
                      final box = context.findRenderObject() as RenderBox?;
                      SharePlus.instance.share(
                        ShareParams(
                          text: dayWonShareText(date: date, streak: streak),
                          sharePositionOrigin: box == null
                              ? null
                              : box.localToGlobal(Offset.zero) & box.size,
                        ),
                      );
                    },
                    child: const Text('Share'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
