import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/info_banner.dart';
import '../../ui/spacing.dart';

/// The command that runs the app with local data and no backend.
const String kDemoRunCommand = 'flutter run --dart-define=DEMO_MODE=true';

/// Shown when the build has no backend configuration.
///
/// A release build must always have the configuration. If one does not, the
/// user sees a plain message and never the developer steps. A debug build
/// shows the two ways to start: the demo, or a connected backend.
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) {
      return const AppScaffold(
        title: '',
        children: [
          InfoBanner(
            title: 'Win the Year can’t start',
            tone: InfoBannerTone.warning,
            message: 'Update the app from the App Store, then open it again.',
          ),
        ],
      );
    }
    final theme = Theme.of(context);
    return AppScaffold(
      title: 'Choose how to run',
      children: [
        Text(
          'This debug build has no backend configured. Pick one of the two '
          'ways below, then restart the app.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Gap.h24,
        const _Option(
          number: 1,
          title: 'Try the demo',
          body: 'Local data on this device. No account and no server. '
              'Crew features are off.',
          code: kDemoRunCommand,
        ),
        Gap.h16,
        const _Option(
          number: 2,
          title: 'Connect Supabase',
          body: 'Copy assets/env.example to assets/env, then set '
              'SUPABASE_URL and SUPABASE_ANON_KEY.',
          code: 'cp assets/env.example assets/env',
        ),
        Gap.h16,
        Text(
          'See README.md for the full setup.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.number,
    required this.title,
    required this.body,
    required this.code,
  });

  final int number;
  final String title;
  final String body;
  final String code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(kRadiusMedium),
        border: Border.all(color: t.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.accentSoft,
                  borderRadius: BorderRadius.circular(kRadiusSmall),
                ),
                child: Text(
                  '$number',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            Gap.w12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Gap.h4,
                  Text(
                    body,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Gap.h12,
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.s12,
                      vertical: AppSpace.s8,
                    ),
                    decoration: BoxDecoration(
                      color: t.raised,
                      borderRadius: BorderRadius.circular(kRadiusSmall),
                    ),
                    child: SelectableText(
                      code,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: t.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
