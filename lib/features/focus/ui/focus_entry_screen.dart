import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/user_settings.dart';
import '../../../ui/app_scaffold.dart';
import '../../../ui/spacing.dart';
import '../restriction_permissions_provider.dart';
import 'dumb_phone_onboarding_flow.dart';
import 'focus_dashboard_screen.dart';
import 'widgets/pomodoro_timer_card.dart';
import '../../../app/errors.dart';
import '../../../ui/components/error_state.dart';

class FocusEntryScreen extends ConsumerWidget {
  const FocusEntryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perms = ref.watch(restrictionPermissionsProvider);
    final userSettings = ref.watch(userSettingsControllerProvider);
    final onboardingComplete = userSettings.dumbPhoneOnboardingComplete;

    return perms.when(
      loading: () => const AppScaffold(
        title: 'Dumb Phone Mode',
        body: Center(child: CircularProgressIndicator()),
        children: [],
      ),
      error: (e, _) => AppScaffold(
        title: 'Dumb Phone Mode',
        children: [
          ErrorState(
            title: 'Couldn’t check Screen Time access',
            message: friendlyError(e),
            onRetry: () => ref.invalidate(restrictionPermissionsProvider),
          ),
        ],
      ),
      data: (p) {
        if (!p.isSupported) {
          return AppScaffold(
            title: 'Dumb Phone Mode',
            children: [
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) ...[
                const RemoteStartOnIPhoneCard(),
                Gap.h12,
              ],
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(AppSpace.s12),
                  child: Text(
                    'This device doesn’t support app restrictions. You can use the Pomodoro timer below instead.',
                  ),
                ),
              ),
              Gap.h12,
              const PomodoroTimerCard(),
            ],
          );
        }

        // Show the new guided onboarding flow only if user hasn't completed it.
        // Once complete, go straight to dashboard (it handles permission state).
        if (!onboardingComplete) {
          return DumbPhoneOnboardingFlow(initialPermissions: p);
        }

        return const FocusDashboardScreen();
      },
    );
  }
}
