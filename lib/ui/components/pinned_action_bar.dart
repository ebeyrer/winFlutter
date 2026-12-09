import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../spacing.dart';

/// A bar that holds the primary action at the bottom of the screen.
///
/// Use it for the main CTA of a screen, so that the CTA shows without a
/// scroll on a small phone (iPhone SE). The bar has the screen color and a
/// hairline on top. Put it in `Scaffold.bottomNavigationBar` or in
/// `AppScaffold.bottomAction`.
class PinnedActionBar extends StatelessWidget {
  const PinnedActionBar({
    super.key,
    required this.child,
    this.secondary,
    this.showHairline = true,
  });

  /// The primary action. Usually a full-width [FilledButton] or [PrimaryCTA].
  final Widget child;

  /// An optional action below the primary action (for example, "Skip").
  final Widget? secondary;

  final bool showHairline;

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.paper,
        border: showHairline
            ? Border(top: BorderSide(color: t.hairline))
            : null,
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: AppSpace.s8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.s16,
            AppSpace.s12,
            AppSpace.s16,
            AppSpace.s4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              child,
              if (secondary != null) ...[
                Gap.h4,
                secondary!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
