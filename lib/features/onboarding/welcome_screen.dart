import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../ui/components/legal_links.dart';
import '../../ui/components/pinned_action_bar.dart';
import '../../ui/spacing.dart';
import '../auth/apple_sign_in_button.dart';
import 'year_grid.dart';

/// The first screen a signed-out user sees.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, this.next, DateTime? now}) : _now = now;

  /// A safe relative path to open after sign-in.
  final String? next;
  final DateTime? _now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = _now ?? DateTime.now();
    final day = YearGrid.dayOfYear(now);
    final total = YearGrid.daysInYear(now.year);
    final left = total - day;

    String authPath(String mode) => Uri(
          path: '/auth',
          queryParameters: {
            'mode': mode,
            if (next != null) 'next': next!,
          },
        ).toString();

    return Scaffold(
      // The CTAs are pinned, so they show without a scroll on a small phone.
      bottomNavigationBar: PinnedActionBar(
        showHairline: false,
        secondary: TextButton(
          style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => context.push(authPath('signin')),
          child: const Text('I already have an account'),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 432),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Shows only on iOS with a backend, not in demo mode.
                const AppleSignInSection(gapAfter: AppSpace.s12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(kAuthButtonHeight),
                  ),
                  onPressed: () => context.push(authPath('signup')),
                  child: const Text('Create account'),
                ),
                const LegalLinks(
                  agreement: 'By continuing, you agree to the Terms of use and the Privacy policy.',
                ),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.s24,
                      AppSpace.s24,
                      AppSpace.s24,
                      AppSpace.s16,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Win the Year',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpace.s32,
                            bottom: AppSpace.s24,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Every day is a W or an L.',
                                style: theme.textTheme.displaySmall?.copyWith(
                                  height: 1.05,
                                  color: scheme.onSurface,
                                ),
                              ),
                              Gap.h16,
                              Text(
                                'Each morning, pick the one to three Must-Wins '
                                'that decide your day. Finish them and the day is '
                                'a W. Quit a focus session early and your friends '
                                'hear about it.',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              Gap.h24,
                              YearGrid(today: now),
                              Gap.h8,
                              Text(
                                'Day $day of $total. $left left to win.',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
