import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/design_system.dart';

/// The round check at the start of a task row.
///
/// When it turns on, the circle fills, the tick draws itself and the circle
/// gives a short pop. Off, it is an empty ring. With "reduce motion" on, it
/// changes at once.
///
/// The tap target is 44 x 44. Screen readers hear a checkbox named
/// [semanticLabel], with its checked state.
class CompletionCheck extends StatefulWidget {
  const CompletionCheck({
    super.key,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.emphasized = false,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;

  /// A Must-Win: the empty ring is in the accent colour, not muted ink.
  final bool emphasized;

  /// The size of the drawn circle. The tap target stays 44.
  static const double diameter = 26;

  static const Duration fillDuration = Duration(milliseconds: 320);

  @override
  State<CompletionCheck> createState() => _CompletionCheckState();
}

class _CompletionCheckState extends State<CompletionCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: CompletionCheck.fillDuration,
    value: widget.value ? 1 : 0,
  );

  @override
  void didUpdateWidget(CompletionCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _controller.value = widget.value ? 1 : 0;
    } else if (widget.value) {
      _controller.forward(from: 0);
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppTokens.of(context);
    final ring = widget.emphasized ? scheme.primary : tokens.muted;
    final enabled = widget.onChanged != null;

    return Semantics(
      container: true,
      checked: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
      excludeSemantics: true,
      child: InkResponse(
        onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
        radius: DesignAccessibility.minTapTarget / 2,
        child: SizedBox.square(
          dimension: DesignAccessibility.minTapTarget,
          child: Center(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                // A short pop while filling: 1 -> 1.15 -> 1.
                final pop = _controller.isAnimating &&
                        _controller.status == AnimationStatus.forward
                    ? 1 + 0.15 * Curves.easeOut.transform(1 - (2 * t - 1).abs())
                    : 1.0;
                return Transform.scale(
                  scale: pop,
                  child: CustomPaint(
                    size: const Size.square(CompletionCheck.diameter),
                    painter: _CheckPainter(
                      progress: t,
                      ring: ring,
                      fill: scheme.primary,
                      tick: scheme.onPrimary,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter({
    required this.progress,
    required this.ring,
    required this.fill,
    required this.tick,
  });

  /// 0: an empty ring. 1: a filled circle with the full tick.
  final double progress;
  final Color ring;
  final Color fill;
  final Color tick;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2;

    // The fill grows over the first half; the tick draws over the second.
    final fillT = Curves.easeOutCubic.transform((progress * 2).clamp(0.0, 1.0));
    final tickT =
        Curves.easeOutCubic.transform(((progress - 0.35) / 0.65).clamp(0, 1));

    if (fillT < 1) {
      canvas.drawCircle(
        center,
        radius - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Color.lerp(ring, fill, fillT)!,
      );
    }
    if (fillT > 0) {
      canvas.drawCircle(center, radius * fillT, Paint()..color = fill);
    }
    if (tickT > 0) {
      final path = Path()
        ..moveTo(size.width * 0.28, size.height * 0.52)
        ..lineTo(size.width * 0.44, size.height * 0.67)
        ..lineTo(size.width * 0.73, size.height * 0.36);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * tickT),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = tick,
      );
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) =>
      old.progress != progress ||
      old.ring != ring ||
      old.fill != fill ||
      old.tick != tick;
}
