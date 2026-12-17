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

/// A loading placeholder shaped like a `TaskListCard` of `TaskListRow`s:
/// a checkbox, a title line and a metadata line per row.
///
/// It uses the same card and row padding as the real list, so rows do not
/// jump when the tasks arrive.
class SkeletonTaskList extends StatelessWidget {
  const SkeletonTaskList({super.key, this.rows = 4});

  final int rows;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
          child: Column(
            children: [
              for (var i = 0; i < rows; i++) _SkeletonTaskRow(index: i),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkeletonTaskRow extends StatelessWidget {
  const _SkeletonTaskRow({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    // Vary the line widths a little, so the rows do not look stamped.
    final titleFactor = const [0.7, 0.5, 0.85, 0.6][index % 4];
    final metaWidth = const [140.0, 180.0, 120.0, 160.0][index % 4];
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.s12,
        vertical: AppSpace.s8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Same box as the real row's padded checkbox (48 x 48 tap target).
          const Padding(
            padding: EdgeInsets.only(top: AppSpace.s4),
            child: SizedBox.square(
              dimension: 48,
              child: Center(child: SkeletonBlock(height: 18, width: 18)),
            ),
          ),
          Gap.w12,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpace.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FractionallySizedBox(
                    widthFactor: titleFactor,
                    child: const SkeletonBlock(height: 16),
                  ),
                  Gap.h8,
                  SkeletonBlock(height: 12, width: metaWidth),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
