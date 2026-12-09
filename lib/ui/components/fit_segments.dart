import 'package:flutter/material.dart';

/// Holds a [SegmentedButton] so that no label breaks inside a word.
///
/// The segments fill the full width when the labels fit. If the labels do
/// not fit (a small phone or a large text size), the row scrolls sideways.
class FitSegments extends StatelessWidget {
  const FitSegments({super.key, required this.child});

  /// The segmented button.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: child,
          ),
        );
      },
    );
  }
}
