import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../spacing.dart';

enum Corner {
  bottomLeft,
  bottomRight,
}

class CornerNavBubbleDestination {
  const CornerNavBubbleDestination({
    required this.icon,
    required this.label,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;

  /// A count badge on the icon. Zero shows no badge.
  final int badgeCount;
}

class CornerNavBubbleBar extends StatelessWidget {
  const CornerNavBubbleBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.corner,
  });

  final List<CornerNavBubbleDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Corner corner;

  BorderRadius _borderRadius() {
    // All corners use the 12 radius of the design system.
    const inner = Radius.circular(12);
    const outer = Radius.circular(12);

    return switch (corner) {
      Corner.bottomLeft => const BorderRadius.only(
          topLeft: inner,
          topRight: inner,
          bottomRight: inner,
          bottomLeft: outer,
        ),
      Corner.bottomRight => const BorderRadius.only(
          topLeft: inner,
          topRight: inner,
          bottomLeft: inner,
          bottomRight: outer,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final destinations = this.destinations;

    // 2 columns x 3 rows (last cell unused when we have 5 destinations).
    // Sized to ensure >=44px touch targets and avoid layout thrash.
    const cell = 48.0;
    const gridSpacing = AppSpace.s8;
    const padding = AppSpace.s12;
    const columns = 2;
    const rows = 3;
    const width = padding * 2 + columns * cell + (columns - 1) * gridSpacing;
    const height = padding * 2 + rows * cell + (rows - 1) * gridSpacing;

    return Material(
      elevation: 8,
      color: scheme.surface,
      shadowColor: scheme.shadow.withOpacity(0.28),
      shape: RoundedRectangleBorder(
        borderRadius: _borderRadius(),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        height: height,
        child: Padding(
          padding: const EdgeInsets.all(padding),
          // A tab bar for screen readers, like the bottom bar. Plain rows
          // (not a grid view) so the tabs are direct children of it.
          child: Semantics(
            container: true,
            role: SemanticsRole.tabBar,
            explicitChildNodes: true,
            child: Column(
              children: [
                for (var r = 0; r < rows; r++) ...[
                  if (r > 0) const SizedBox(height: gridSpacing),
                  Row(
                    children: [
                      for (var c = 0; c < columns; c++) ...[
                        if (c > 0) const SizedBox(width: gridSpacing),
                        SizedBox.square(
                          dimension: cell,
                          child: r * columns + c < destinations.length
                              ? _CornerNavIconButton(
                                  icon: destinations[r * columns + c].icon,
                                  label: destinations[r * columns + c].label,
                                  badgeCount:
                                      destinations[r * columns + c].badgeCount,
                                  selected: r * columns + c == selectedIndex,
                                  onPressed: () => onSelected(r * columns + c),
                                )
                              : null,
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CornerNavIconButton extends StatelessWidget {
  const _CornerNavIconButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final int badgeCount;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final bg =
        selected ? scheme.primaryContainer : scheme.surfaceContainerHighest;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;

    final semanticLabel =
        badgeCount > 0 ? '$label, $badgeCount new' : label;
    return Semantics(
      container: true,
      role: SemanticsRole.tab,
      selected: selected,
      label: semanticLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: InkWell(
            onTap: () {
              // On web the hover tooltip stayed up over the new screen.
              Tooltip.dismissAllToolTips();
              onPressed();
            },
            borderRadius: BorderRadius.circular(12),
            child: Center(
              child: badgeCount > 0
                  ? Badge(
                      label: Text(badgeCount > 99 ? '99+' : '$badgeCount'),
                      child: Icon(icon, color: fg),
                    )
                  : Icon(icon, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}
