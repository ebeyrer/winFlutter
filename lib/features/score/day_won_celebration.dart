import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/links.dart';
import '../../app/theme.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../onboarding/year_grid.dart' show YearGrid;
import '../rollups/progress_providers.dart';

/// Returns the text that the user shares after a W.
String dayWonShareText({required DateTime date, required int streak}) {
  final day = YearGrid.dayOfYear(date);
  final total = YearGrid.daysInYear(date.year);
  final streakText = streak > 1 ? ' $streak-day streak.' : '';
  return 'I won day $day of $total.$streakText #WinTheYear '
      'Join me: $testFlightLink';
}

/// "an" before a number said with a vowel sound (8, 11, 18, 80…), else "a".
String articleForNumber(int n, {bool capital = false}) {
  final s = '$n';
  final an = s.startsWith('8') ||
      ((s.length == 2 || s.length == 5) && s.startsWith('11')) ||
      ((s.length == 2 || s.length == 5) && s.startsWith('18'));
  final word = an ? 'an' : 'a';
  return capital ? word[0].toUpperCase() + word.substring(1) : word;
}

/// Shows the celebration after the last Must-Win of today is done.
///
/// It gives one heavy haptic, stamps a W with a short burst and shows the
/// streak and the year record. Reduced motion skips the animations.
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

class _DayWonDialog extends ConsumerStatefulWidget {
  const _DayWonDialog({required this.date, required this.streak});

  final DateTime date;
  final int streak;

  @override
  ConsumerState<_DayWonDialog> createState() => _DayWonDialogState();
}

class _DayWonDialogState extends ConsumerState<_DayWonDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _burst = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _burst.value = 1;
    } else if (!_burst.isAnimating && _burst.value == 0) {
      _burst.forward();
    }
  }

  @override
  void dispose() {
    _burst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = AppTokens.of(context);
    final date = widget.date;
    final streak = widget.streak;
    final day = YearGrid.dayOfYear(date);
    final total = YearGrid.daysInYear(date.year);
    final stats = ref.watch(progressStatsProvider(formatYmd(date))).value;
    final isBest = stats != null && streak > 1 && streak >= stats.bestStreak;
    final streakLine = streak > 1
        ? (isBest
            ? '${articleForNumber(streak, capital: true)} $streak-day streak. '
                'Your best ever.'
            : 'That’s ${articleForNumber(streak)} $streak-day streak.')
        : 'Day one of a new streak.';
    final yearLine = stats == null
        ? null
        : '${date.year}: ${stats.yearWins} W · ${stats.yearLosses} L · '
            '${total - day} days left';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Material(
          color: t.card,
          borderRadius: BorderRadius.circular(kRadiusSheet),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: 'W',
                  excludeSemantics: true,
                  child: SizedBox(
                    width: 160,
                    height: 136,
                    child: AnimatedBuilder(
                      animation: _burst,
                      builder: (context, _) {
                        final v = _burst.value;
                        final stamp = Curves.easeOutBack
                            .transform((v / 0.6).clamp(0.0, 1.0));
                        return CustomPaint(
                          painter: _BurstPainter(
                            progress: Curves.easeOut.transform(v),
                            color: t.win,
                          ),
                          child: Center(
                            child: Transform.scale(
                              scale: 0.6 + 0.4 * stamp,
                              child: Transform.rotate(
                                angle: -0.12 * stamp,
                                child: Container(
                                  width: 96,
                                  height: 96,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: t.win,
                                    borderRadius:
                                        BorderRadius.circular(kRadiusMedium),
                                  ),
                                  child: Text(
                                    'W',
                                    style:
                                        theme.textTheme.displayMedium?.copyWith(
                                      color: t.onWin,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Gap.h8,
                Text(
                  'Day $day won.',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  textAlign: TextAlign.center,
                ),
                Gap.h8,
                Text(
                  '$streakLine Every W counts.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (yearLine != null) ...[
                  Gap.h12,
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.s12,
                      vertical: AppSpace.s8,
                    ),
                    decoration: BoxDecoration(
                      color: t.win.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(kRadiusSmall),
                    ),
                    child: Text(
                      yearLine,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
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

/// Short rays that burst out from the W once, then fade.
class _BurstPainter extends CustomPainter {
  _BurstPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final c = size.center(Offset.zero);
    const rays = 12;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4
      ..color = color.withValues(alpha: (1 - progress * 0.55).clamp(0, 1));
    final inner = 52 + 10 * progress;
    final outer = inner + 14 * (1 - (progress - 0.5).abs() * 1.2).clamp(0.3, 1);
    for (var i = 0; i < rays; i++) {
      final a = (i / rays) * 2 * math.pi + math.pi / rays;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * inner, c + d * outer, paint);
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) =>
      old.progress != progress || old.color != color;
}
