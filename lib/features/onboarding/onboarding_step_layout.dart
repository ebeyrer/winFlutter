import 'package:flutter/material.dart';

import '../../ui/spacing.dart';

/// The layout that every onboarding step shares: a title, an optional
/// subtitle, a body, and the actions pinned at the bottom.
///
/// The body scrolls, so the primary action shows without a scroll on an
/// iPhone SE and at large text sizes.
class OnboardingStepLayout extends StatelessWidget {
  const OnboardingStepLayout({
    super.key,
    required this.title,
    required this.body,
    required this.primary,
    this.secondary,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final Widget primary;
  final Widget? secondary;

  /// The style of the primary button of a step.
  static ButtonStyle primaryStyle() =>
      FilledButton.styleFrom(minimumSize: const Size.fromHeight(52));

  /// The style of the secondary button of a step.
  static ButtonStyle secondaryStyle() =>
      TextButton.styleFrom(minimumSize: const Size.fromHeight(48));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.s24,
        AppSpace.s24,
        AppSpace.s24,
        AppSpace.s16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                height: 1.15,
              ),
            ),
          ),
          if (subtitle != null) ...[
            Gap.h8,
            Text(
              subtitle!,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          Gap.h24,
          Expanded(child: body),
          Gap.h16,
          primary,
          if (secondary != null) ...[Gap.h8, secondary!],
        ],
      ),
    );
  }
}
