import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../spacing.dart';

enum ReachabilityFabSide { start, end }

@immutable
class ReachabilityFabAction {
  const ReachabilityFabAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isPrimary = false,
    this.label,
    this.semanticLabel,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Primary action is rendered as an extended FAB (icon + label).
  final bool isPrimary;

  /// Required when [isPrimary] is true.
  final String? label;

  final String? semanticLabel;
}

/// A small “thumb zone” cluster of FABs at the bottom end of the screen.
///
/// The screen scaffold puts it above the bottom nav bar. Do not add the nav
/// bar height again: the body of a screen inside the nav shell already
/// ends above the bar.
///
/// Use this on detail/editor screens so key actions are reachable on large
/// phones without hand gymnastics.
class ReachabilityFabCluster extends StatelessWidget {
  const ReachabilityFabCluster({
    super.key,
    required this.actions,
    this.side = ReachabilityFabSide.end,
  });

  /// Include exactly 0–1 primary action; any remaining actions become small FABs.
  final List<ReachabilityFabAction> actions;

  final ReachabilityFabSide side;

  /// The height of the cluster: small FABs (40) with a 12 gap, then the
  /// primary FAB (56). A scroll view uses it to keep its last item clear.
  double get height {
    final secondary = actions.where((a) => !a.isPrimary).length;
    final hasPrimary = actions.any((a) => a.isPrimary);
    return secondary * (40 + AppSpace.s12) + (hasPrimary ? 56 : -AppSpace.s12);
  }

  @override
  Widget build(BuildContext context) {
    final primary = actions.where((a) => a.isPrimary).toList(growable: false);
    final secondary =
        actions.where((a) => !a.isPrimary).toList(growable: false);

    assert(
      primary.length <= 1,
      'Only one primary ReachabilityFabAction allowed',
    );
    assert(
      primary.isEmpty || (primary.first.label?.trim().isNotEmpty == true),
      'Primary ReachabilityFabAction must have a non-empty label',
    );

    final alignment = switch (side) {
      ReachabilityFabSide.start => Alignment.bottomLeft,
      ReachabilityFabSide.end => Alignment.bottomRight,
    };

    return SafeArea(
      top: false,
      child: Align(
        alignment: alignment,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: switch (side) {
            ReachabilityFabSide.start => CrossAxisAlignment.start,
            ReachabilityFabSide.end => CrossAxisAlignment.end,
          },
          children: [
            for (final a in secondary) ...[
              _SmallFab(action: a),
              Gap.h12,
            ],
            if (primary.isNotEmpty) _PrimaryFab(action: primary.first),
          ],
        ),
      ),
    );
  }
}

class _PrimaryFab extends StatelessWidget {
  const _PrimaryFab({required this.action});

  final ReachabilityFabAction action;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: action.semanticLabel ?? action.tooltip,
      child: FloatingActionButton.extended(
        onPressed: action.onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                action.onPressed?.call();
              },
        icon: Icon(action.icon),
        label: Text(action.label ?? ''),
        tooltip: action.tooltip,
      ),
    );
  }
}

class _SmallFab extends StatelessWidget {
  const _SmallFab({required this.action});

  final ReachabilityFabAction action;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: action.semanticLabel ?? action.tooltip,
      child: FloatingActionButton.small(
        heroTag: null, // allow multiple on the same route
        onPressed: action.onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                action.onPressed?.call();
              },
        tooltip: action.tooltip,
        child: Icon(action.icon),
      ),
    );
  }
}
