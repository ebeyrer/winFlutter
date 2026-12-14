import 'package:flutter/material.dart';

/// A [ChoiceChip] in a group where exactly one is selected.
///
/// A plain chip reads as a checkbox on web ("checked"), which suggests the
/// user can pick several. This one reads as a radio button: one of a group,
/// selected or not.
class SingleSelectChip extends StatelessWidget {
  const SingleSelectChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: selected,
      label: label,
      onTap: onSelected,
      excludeSemantics: true,
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onSelected(),
      ),
    );
  }
}
