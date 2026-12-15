import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../spacing.dart';

/// How strong the call to action of an [EmptyState] is.
///
/// A screen has one primary action. When a screen shows two empty states at
/// once (for example Must-Wins and Nice-to-Dos on Today), the second one
/// uses [secondary].
enum EmptyStateEmphasis {
  /// A filled accent button.
  primary,

  /// An outlined button with the hairline.
  secondary,
}

/// Empty state display for when content is not available.
///
/// Use this to guide users toward action. Keep copy concise and operational.
///
/// Design system: Uses plain layout (no Card wrapper) to avoid component soup.
/// Add `useCard: true` only when this appears in a context requiring grouping.
///
/// The content fades in and rises 8 px when it first shows (300 ms,
/// `kMotionCurve`). With "reduce motion" on, it shows at once.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.ctaLabel,
    this.onCtaPressed,
    this.useCard = false,
    this.emphasis = EmptyStateEmphasis.primary,
    this.preview,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? ctaLabel;
  final VoidCallback? onCtaPressed;

  /// When true, wraps content in a Card. Prefer false for inline empty states.
  final bool useCard;

  /// The style of the call to action.
  final EmptyStateEmphasis emphasis;

  /// An optional picture of what the filled state looks like (for example
  /// [GhostSlots]). It shows in place of [icon].
  final Widget? preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final hasCta = ctaLabel != null && onCtaPressed != null;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        preview ?? Icon(icon, size: 22, color: scheme.onSurfaceVariant),
        Gap.h12,
        Text(title, style: theme.textTheme.titleMedium),
        Gap.h4,
        Text(
          description,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (hasCta) ...[
          Gap.h12,
          switch (emphasis) {
            EmptyStateEmphasis.primary => FilledButton(
                onPressed: onCtaPressed,
                child: Text(ctaLabel!),
              ),
            EmptyStateEmphasis.secondary => OutlinedButton.icon(
                onPressed: onCtaPressed,
                icon: const Icon(Icons.add, size: 18),
                label: Text(ctaLabel!),
              ),
          },
        ],
      ],
    );

    final Widget body = useCard
        ? Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.s16),
              child: content,
            ),
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.s16),
            child: content,
          );

    return EntranceMotion(child: body);
  }
}

/// Fades its child in and lifts it 8 px when it first builds.
///
/// It keeps the child in the semantics tree and hit tests during the
/// animation, so screen readers and taps work at once. With "reduce motion"
/// on, the child shows at once.
class EntranceMotion extends StatelessWidget {
  const EntranceMotion({
    super.key,
    required this.child,
    this.duration = kMotionMedium,
    this.offset = 8,
  });

  final Widget child;
  final Duration duration;

  /// The start distance below the end position, in logical pixels.
  final double offset;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: kMotionCurve,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        alwaysIncludeSemantics: true,
        child: Transform.translate(
          offset: Offset(0, (1 - t) * offset),
          child: child,
        ),
      ),
    );
  }
}

/// A row of empty, numbered slots with a dashed border.
///
/// It shows where items will go: "Pick 1–3 Must-Wins" shows three slots.
/// A tap on a slot calls [onTap]. The slots are decorative for screen
/// readers: the empty state's button is the action.
class GhostSlots extends StatelessWidget {
  const GhostSlots({super.key, this.count = 3, this.onTap});

  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return ExcludeSemantics(
      child: Row(
        children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) Gap.w8,
            Expanded(
              child: _GhostSlot(
                number: i + 1,
                // The first slot is the next one to fill, so it is darker.
                textColor: i == 0 ? t.ink : t.muted,
                dashColor: i == 0 ? t.muted : t.hairline,
                style: theme.textTheme.labelLarge,
                onTap: onTap,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GhostSlot extends StatelessWidget {
  const _GhostSlot({
    required this.number,
    required this.textColor,
    required this.dashColor,
    required this.style,
    required this.onTap,
  });

  final int number;
  final Color textColor;
  final Color dashColor;
  final TextStyle? style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadiusMedium),
        child: CustomPaint(
          painter: _DashedRRectPainter(color: dashColor, radius: kRadiusMedium),
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
              child: Row(
                children: [
                  Text(
                    '$number',
                    style: style?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  Icon(Icons.add, size: 18, color: textColor),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  static const double _dash = 5;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          Radius.circular(radius),
        ),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + _dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += _dash + _gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

/// @Deprecated('Use EmptyState instead')
/// Kept for backwards compatibility during migration.
typedef EmptyStateCard = EmptyState;
