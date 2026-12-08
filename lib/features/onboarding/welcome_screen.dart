import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            // On a short screen the content scrolls. On a tall screen the
            // spacers keep the buttons at the bottom.
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: viewport.maxHeight),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.s24,
                        AppSpace.s24,
                        AppSpace.s24,
                        AppSpace.s16,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Win the Year',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'Every day is a W or an L.',
                            style: theme.textTheme.displaySmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                              color: scheme.onSurface,
                            ),
                          ),
                          Gap.h16,
                          Text(
                            'Each morning, pick the one to three Must-Wins that decide '
                            'your day. Finish them and the day is a W. Quit a focus '
                            'session early and your friends hear about it.',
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
                          const Spacer(),
                          // Shows only on iOS with a backend, not in demo mode.
                          const AppleSignInSection(gapAfter: AppSpace.s12),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize:
                                  const Size.fromHeight(kAuthButtonHeight),
                            ),
                            onPressed: () => context.push(authPath('signup')),
                            child: const Text('Create account'),
                          ),
                          Gap.h8,
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: () => context.push(authPath('signin')),
                            child: const Text('I already have an account'),
                          ),
                        ],
                      ),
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
