import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/admin.dart';
import '../../app/auth.dart';
import '../../app/env.dart';
import '../../app/errors.dart';
import '../../app/supabase.dart';
import '../../app/theme.dart';
import '../../app/user_settings.dart';
import '../../assistant/assistant_ai_consent.dart';
import 'integrations/linear_integration_sheet.dart';
import '../../app/linear_integration_controller.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/section_header.dart';
import '../../ui/spacing.dart';
import '../account/delete_account_sheet.dart';
import '../account/sign_out_service.dart';
import '../reminders/reminder_settings_tile.dart';
import '../score/share_results_tile.dart';
import '../social/ui/my_card.dart';
import '../../ui/components/fit_segments.dart';
import '../social/crew_session_service.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static String _linearStatusText(LinearIntegrationState? linear) {
    if (linear == null || !linear.hasApiKey) {
      return 'Connect your account';
    }
    final lastError = (linear.lastSyncError ?? '').trim();
    if (lastError.isNotEmpty) {
      // Show abbreviated error status
      if (lastError.contains('401') || lastError.contains('Unauthorized')) {
        return 'Sign-in failed. Tap to fix.';
      }
      if (lastError.contains('400') || lastError.contains('Bad Request')) {
        return 'Setup error. Tap to fix.';
      }
      return 'Sync failed. Tap to fix.';
    }
    // Key saved and no recent error
    if (linear.lastSyncAtMs != null) {
      return 'Connected';
    }
    return 'Key saved. Tap to test.';
  }

  Future<void> _openLinearSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const LinearIntegrationSheet(),
    );
  }

  Future<void> _openExternal(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    final opened = uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Couldn’t open the page. Try again.')),
      );
    }
  }

  Future<void> _confirmAndSignOut(
    BuildContext context, {
    required bool enabled,
    required SignOutService? service,
    bool crewActive = false,
  }) async {
    if (!enabled || service == null) return;

    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out?'),
        content: Text(
          crewActive
              // Crew v2 (F5): the crew sees the end of the session.
              ? 'Signing out ends your focus session and your crew will see '
                  "it as a quit. You'll be signed out on this device, and data "
                  'that is only on this device will be removed.'
              : "You'll be signed out on this device. Data that is only on "
                  'this device, such as your habits, will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (shouldSignOut != true) return;

    try {
      // The service signs out, clears the user data on this device and
      // resets the user state in memory.
      await service.signOut();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Signed out.')),
      );
      context.go('/auth');
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authStateProvider).value;
    final env = ref.watch(envProvider);
    final themeSettings = ref.watch(themeControllerProvider);
    final userSettings = ref.watch(userSettingsControllerProvider);
    final linear = ref.watch(linearIntegrationControllerProvider).value;
    final supabase = ref.watch(supabaseProvider);
    final client = supabase.client;
    final isAdminAsync = ref.watch(isAdminProvider);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppScaffold(
      title: 'Settings',
      leading: BackButton(
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/today');
          }
        },
      ),
      children: [
        // -- Signed-in identity --
        // Show who is signed in at the top. The account actions are at the
        // bottom of the page, away from the settings that people use often.
        Gap.h8,
        _Group(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                foregroundColor: scheme.onPrimaryContainer,
                child: const Icon(Icons.person_outline),
              ),
              title: Text(
                auth?.email ?? (auth?.isDemo == true ? 'demo@local' : '—'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                auth?.isDemo == true ? 'Demo account' : 'Signed in',
              ),
            ),
          ],
        ),

        // -- Your day --
        const SectionHeader(title: 'Your day'),
        _Group(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Progress'),
              subtitle: const Text('Streaks and your W–L record'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/settings/rollups'),
            ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Trackers'),
              subtitle:
                  const Text('Counts you log each day, like glasses of water'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/settings/trackers'),
            ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Notes'),
              subtitle: const Text('Notes, inbox and projects'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/settings/notes'),
            ),
          ],
        ),

        // -- Crew --
        const SectionHeader(title: 'Crew'),
        _Group(
          children: [
            // R4: my @username, with a tap to my card in the Crew tab.
            const MyCardSettingsTile(),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Friends'),
              subtitle: const Text('Add friends and answer requests'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/social/friends'),
            ),
            const Divider(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Alerts'),
              subtitle: const Text('Quits, lost days and reactions'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/social/alerts'),
            ),
            const Divider(),
            const ShareResultsTile(),
          ],
        ),

        ListTile(
          title: const Text('Reminders'),
          subtitle: const Text('Times and quiet days'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/settings/reminders'),
        ),

        // -- Integrations (internal tools only) --
        if (kDebugMode || isAdminAsync.value == true) ...[
          const SectionHeader(title: 'Integrations'),
          _Group(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Linear'),
                subtitle: Text(_linearStatusText(linear)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openLinearSheet(context),
              ),
            ],
          ),
        ],

        // -- Appearance Section --
        const SectionHeader(title: 'Appearance'),
        _Group(
          children: [
            Gap.h16,
            Text(
              'Mode',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
            Gap.h8,
            FitSegments(
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                ],
                selected: {themeSettings.themeMode},
                onSelectionChanged: (set) => ref
                    .read(themeControllerProvider.notifier)
                    .setThemeMode(set.first),
              ),
            ),
            Gap.h16,
            Text(
              'Color',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
            Gap.h8,
            Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              children: [
                for (final mode in AppThemeMode.values)
                  _ThemeSwatch(
                    mode: mode,
                    selected: themeSettings.palette == mode,
                    onTap: () => ref
                        .read(themeControllerProvider.notifier)
                        .setPalette(mode),
                  ),
              ],
            ),
            Gap.h16,
          ],
        ),

        // -- Help and legal --
        const SectionHeader(title: 'Help & legal'),
        _Group(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Send feedback'),
              subtitle: const Text('Report a bug or ask for a feature'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go(
                '/settings/feedback?entryPoint=${Uri.encodeComponent('settings')}',
              ),
            ),
            // Release builds always have both links (Env.missingReleaseConfig).
            if (env.privacyPolicyUrl.isNotEmpty) ...[
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Privacy policy'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => _openExternal(context, env.privacyPolicyUrl),
              ),
            ],
            if (env.termsUrl.isNotEmpty) ...[
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Terms of use'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => _openExternal(context, env.termsUrl),
              ),
            ],
          ],
        ),

        // -- Admin Section (conditional) --
        if (isAdminAsync.value == true) ...[
          const SectionHeader(title: 'Admin'),
          _Group(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Admin dashboard'),
                subtitle: const Text('Users, feedback and reports'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/settings/admin'),
              ),
            ],
          ),
        ],

        // -- Advanced --
        const SectionHeader(title: 'Advanced'),
        _Group(
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use AI for commands'),
              subtitle: const Text(
                'Sends the text of a command to OpenAI. '
                'Off: simple commands only.',
              ),
              value: ref.watch(assistantAiConsentProvider) ?? false,
              onChanged: (v) =>
                  ref.read(assistantAiConsentProvider.notifier).set(v),
            ),
            const Divider(),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Full-width layout'),
              subtitle: const Text('Reduce horizontal padding'),
              value: userSettings.disableHorizontalScreenPadding,
              onChanged: (v) => ref
                  .read(userSettingsControllerProvider.notifier)
                  .setDisableHorizontalScreenPadding(v),
            ),
            const Divider(),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('One-hand mode'),
              subtitle: const Text('Shift content for easier reach'),
              value: userSettings.oneHandModeEnabled,
              onChanged: (v) => ref
                  .read(userSettingsControllerProvider.notifier)
                  .setOneHandModeEnabled(v),
            ),
            if (userSettings.oneHandModeEnabled) ...[
              Gap.h8,
              FitSegments(
                child: SegmentedButton<OneHandModeHand>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: OneHandModeHand.left,
                      label: Text('Left hand'),
                    ),
                    ButtonSegment(
                      value: OneHandModeHand.right,
                      label: Text('Right hand'),
                    ),
                  ],
                  selected: {userSettings.oneHandModeHand},
                  onSelectionChanged: (set) => ref
                      .read(userSettingsControllerProvider.notifier)
                      .setOneHandModeHand(set.first),
                ),
              ),
            ],
            Gap.h8,
          ],
        ),

        // -- Account actions --
        // Log out and delete account go last, by convention. Delete
        // account is in its own group so that a tap on it is not an
        // accident.
        if (auth?.isDemo != true && client != null) ...[
          const SectionHeader(title: 'Account'),
          _Group(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout),
                title: const Text('Log out'),
                onTap: () => _confirmAndSignOut(
                  context,
                  enabled: auth?.isDemo != true,
                  service: ref.read(signOutServiceProvider),
                  crewActive:
                      ref.read(crewSessionServiceProvider).activeSessionId !=
                          null,
                ),
              ),
            ],
          ),
          Gap.h24,
          _Group(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text(
                  'Delete account',
                  style: TextStyle(color: scheme.error),
                ),
                onTap: () => DeleteAccountSheet.show(context),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(
              top: AppSpace.s8,
              left: AppSpace.s16,
              right: AppSpace.s16,
            ),
            child: Text(
              'This permanently removes your account and all of its data. '
              'You can’t undo it.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],

        Gap.h24,
      ],
    );
  }
}

/// A group of settings rows in one card with a hairline border.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final AppThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  String get _label => switch (mode) {
        AppThemeMode.slate => 'Slate',
        AppThemeMode.forest => 'Forest',
        AppThemeMode.sunset => 'Sunset',
        AppThemeMode.grape => 'Grape',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final seed = seedFor(mode);

    // 44px minimum height for accessibility
    return Semantics(
      button: true,
      selected: selected,
      label: 'Theme: $_label',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(kRadiusSmall),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.s12,
            vertical: AppSpace.s8,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kRadiusSmall),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: seed,
                ),
              ),
              Gap.w8,
              Text(
                _label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (selected) ...[
                Gap.w4,
                Icon(Icons.check, color: scheme.primary, size: 16),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class RemindersScreen extends StatelessWidget {
  const RemindersScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Reminders',
      actions: [
        TextButton(
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/settings');
            }
          },
          child: const Text('Done'),
        ),
      ],
      children: const [
        Text('Choose when to get a nudge.'),
        Gap.h16,
        _Group(children: [ReminderSettingsTile()]),
      ],
    );
  }
}
