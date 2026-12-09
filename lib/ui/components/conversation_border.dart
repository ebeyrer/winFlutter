import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../spacing.dart';

/// Animated ring that shows that the app listens to the user.
///
/// - When [active] is false, the widget shows [child] with no ring.
/// - When [active] is true, the widget paints a solid accent ring around
///   [child]. The stroke width and the opacity of the ring change with
///   [level] (0..1).
class ConversationBorder extends StatefulWidget {
  const ConversationBorder({
    super.key,
    required this.child,
    required this.active,
    required this.level,
  });

  final Widget child;
  final bool active;

  /// Normalized activity level in the range 0..1.
  final double level;

  @override
  State<ConversationBorder> createState() => _ConversationBorderState();
}

class _ConversationBorderState extends State<ConversationBorder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  static const double _outerPadding = AppSpace.s4;
  static const double _minStroke = 2;
  static const double _maxStroke = 4;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (widget.active) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant ConversationBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.active && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep the same padding in the two states. If the padding changes, the
    // FAB moves when the listening state changes.
    return Padding(
      padding: const EdgeInsets.all(_outerPadding),
      child: widget.active
          ? AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) {
                final accent = Theme.of(context).colorScheme.primary;

                // Some platforms send few sound level values. A slow pulse
                // shows that the app listens when the level does not change.
                final inputLevel = widget.level.clamp(0.0, 1.0);
                final baseline =
                    0.15 + Curves.easeInOut.transform(_pulse.value) * 0.25;
                final level = math.max(inputLevel, baseline);

                return CustomPaint(
                  // The ring is a foreground paint, so it shows on the FAB.
                  foregroundPainter: _ConversationBorderPainter(
                    color: accent.withValues(alpha: 0.45 + level * 0.55),
                    strokeWidth:
                        _minStroke + level * (_maxStroke - _minStroke),
                    // Keep the path stable when the stroke width changes.
                    baseInset: _maxStroke / 2,
                  ),
                  child: widget.child,
                );
              },
            )
          : widget.child,
    );
  }
}

class _ConversationBorderPainter extends CustomPainter {
  const _ConversationBorderPainter({
    required this.color,
    required this.strokeWidth,
    required this.baseInset,
  });

  final Color color;
  final double strokeWidth;
  final double baseInset;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // The ring follows the stadium shape of the extended FAB.
    final inner = (Offset.zero & size).deflate(baseInset);
    final radius = inner.height / 2;
    final rrect = RRect.fromRectAndRadius(inner, Radius.circular(radius));

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = color;
    canvas.drawRRect(rrect, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _ConversationBorderPainter oldDelegate) {
    return color != oldDelegate.color ||
        strokeWidth != oldDelegate.strokeWidth ||
        baseInset != oldDelegate.baseInset;
  }
}
