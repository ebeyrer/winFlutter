import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../spacing.dart';

/// A placeholder block for content that loads.
///
/// The block pulses slowly. If "reduce motion" is on, it does not move.
class SkeletonBlock extends StatefulWidget {
  const SkeletonBlock({super.key, this.height = 16, this.width});

  final double height;
  final double? width;

  @override
  State<SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<SkeletonBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _controller.stop();
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Container(
          height: widget.height,
          width: widget.width,
          decoration: BoxDecoration(
            color: Color.lerp(t.raised, t.hairline, _controller.value),
            borderRadius: BorderRadius.circular(kRadiusSmall),
          ),
        ),
      ),
    );
  }
}

/// A loading placeholder for a list: some rows of skeleton blocks.
class SkeletonList extends StatelessWidget {
  const SkeletonList({super.key, this.rows = 3});

  final int rows;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows; i++) ...[
            if (i > 0) Gap.h16,
            const SkeletonBlock(height: 16),
            Gap.h8,
            SkeletonBlock(height: 12, width: i.isEven ? 160 : 220),
          ],
        ],
      ),
    );
  }
}
