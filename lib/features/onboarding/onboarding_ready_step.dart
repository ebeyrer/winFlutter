import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth.dart';
import '../../app/theme.dart';
import '../../data/social/social_providers.dart';
import '../../ui/spacing.dart';
import '../../utils/ymd_utils.dart';
import '../auth/apple_sign_in.dart';
import '../score/share_results_tile.dart';
import '../today/controllers/today_habits_controller.dart';
import '../today/controllers/today_tasks_controller.dart';
import '../today/today_models.dart';
import 'onboarding_step_layout.dart';
import 'onboarding_store.dart';

/// The username copy for a user with an email address that friends know.
const String kFriendsStepUsernameText =
    'Pick a username so your friends can find you. You can also do '
    'this later from Settings.';

/// The username copy for a user with an Apple "Hide My Email" address.
///
/// The contact match cannot find this user. The copy does not promise it.
const String kFriendsStepRelayUsernameText =
    'You signed in with Hide My Email, so friends can’t find you from '
    'their contacts. A username is how they find you.';

/// The username copy of the ready step for the user with [email].
String friendsStepUsernameCopy(String? email) => isAppleRelayEmail(email)
    ? kFriendsStepRelayUsernameText
    : kFriendsStepUsernameText;

/// The summary line for [count] Must-Wins on today.
String readyMustWinsLine(int count) => switch (count) {
      0 => 'No Must-Wins yet. Add them on Today.',
      1 => '1 Must-Win on today',
      _ => '$count Must-Wins on today',
    };

/// The last onboarding step: what is set up, and the crew.
///
/// It reads the live state, so it is right after a reload too.
class OnboardingReadyStep extends ConsumerWidget {
  const OnboardingReadyStep({
    super.key,
    required this.onUsername,
    required this.onDone,
  });

  final VoidCallback onUsername;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ymd = formatYmd(DateTime.now());
    final mustWins = ref
        .watch(todayTasksControllerProvider(ymd))
        .tasks
        .where((t) => t.type == TodayTaskType.mustWin)
        .length;
    final habits = ref.watch(todayHabitsControllerProvider(ymd)).habits;
    final store = ref.read(onboardingStoreProvider);
    final reminder = store.reminderTime;
    final reminderLabel = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: reminder.hour, minute: reminder.minute),
    );
    final hasCrew = ref.watch(socialRepositoryProvider) != null;
    final usernameCopy = friendsStepUsernameCopy(
      ref.watch(authStateProvider).value?.email,
    );
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return OnboardingStepLayout(
      title: 'You’re set for today',
      subtitle: 'Finish your Must-Wins and today is a W.',
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          _SummaryRow(
            icon: Icons.flag_outlined,
            text: readyMustWinsLine(mustWins),
            done: mustWins > 0,
          ),
          _SummaryRow(
            icon: Icons.repeat_rounded,
            text: habits.isEmpty
                ? 'No habit yet. Add one on Today.'
                : 'Habit: ${habits.first.name}',
            done: habits.isNotEmpty,
          ),
          _SummaryRow(
            icon: Icons.notifications_none_rounded,
            text: store.reminderEnabled
                ? 'Planning reminder at $reminderLabel'
                : 'No planning reminder',
            done: store.reminderEnabled,
          ),
          if (hasCrew) ...[
            Gap.h24,
            Semantics(
              header: true,
              child: Text(
                'Your crew',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Gap.h4,
            Text(
              'Before a focus session, you pick a crew from your friends. '
              'If you end the session early, each person in the crew gets a '
              'push alert with your clown photo.',
              style: muted,
            ),
            Gap.h8,
            const ShareResultsTile(
              key: Key('friends_step_share_switch'),
              subtitle: 'Off by default. If you turn it on, friends get an '
                  'alert when a day ends with an open Must-Win. You can '
                  'change this in Settings.',
            ),
            Gap.h8,
            Text(
              usernameCopy,
              key: const Key('friends_step_username_text'),
              style: muted,
            ),
            Gap.h12,
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                ),
                onPressed: onUsername,
                child: const Text('Choose a username'),
              ),
            ),
          ],
        ],
      ),
      primary: FilledButton(
        key: const Key('onboarding_start_today'),
        style: OnboardingStepLayout.primaryStyle(),
        onPressed: onDone,
        child: const Text('Start today'),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.icon,
    required this.text,
    required this.done,
  });

  final IconData icon;
  final String text;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AppTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: done ? t.win : t.raised,
                borderRadius: BorderRadius.circular(kRadiusMedium),
              ),
              child: Icon(
                done ? Icons.check_rounded : icon,
                size: 20,
                color: done ? t.onWin : t.muted,
              ),
            ),
          ),
          Gap.w12,
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: done ? t.ink : t.muted,
                fontWeight: done ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
