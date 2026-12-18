import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/env.dart';
import '../../../app/theme.dart';
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/app_scaffold.dart';
import '../../../ui/components/section_header.dart';
import '../../../ui/spacing.dart';
import '../../share/weekly_board.dart';
import '../social_badge.dart';
import 'alert_detail_screen.dart' show alertHeaderText, clownPhotoUrlProvider;
import 'crew_avatar.dart';
import 'crew_consent_widgets.dart';
import 'crew_picker_sheet.dart' show formatStakeCents;
import 'friends_screen.dart';
import 'my_card.dart';
import 'user_profile_sheet.dart' show socialErrorMessage;

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------

/// Open sessions of friends where I am in the crew.
final crewActivityProvider =
    FutureProvider.autoDispose<List<CrewActivity>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.crewActivity();
});

final crewStreaksProvider =
    FutureProvider.autoDispose<List<CrewStreak>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.crewStreaks();
});

final stakePledgesProvider =
    FutureProvider.autoDispose<List<StakePledge>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.stakePledges();
});

/// The clock of the Crew tab. Tests override it.
final crewClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The alerts that the Crew tab shows. "See all" opens the full list.
const int crewAlertLimit = 8;

/// Returns "2nd this week" or "3rd this week" for an escalation level, or
/// null for level 1 (R14).
String? escalationLabel(int level) => switch (level) {
      2 => '2nd this week',
      >= 3 => '3rd this week',
      _ => null,
    };

/// Returns "12:05 left", "1:02:05 left" or "ending".
String countdownText(Duration left) {
  if (left <= Duration.zero) return 'ending';
  final h = left.inHours;
  final m = left.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = left.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s left' : '${left.inMinutes}:$s left';
}

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

/// The Crew tab (R6): my card, who is focusing, requests, alerts, crew
/// streaks, stakes and friends.
class CrewScreen extends ConsumerStatefulWidget {
  const CrewScreen({super.key});

  /// Called when the user opens the tab: marks the alerts as seen and loads
  /// fresh data. It never throws.
  static void onOpened(WidgetRef ref) {
    try {
      unawaited(ref.read(socialBadgeCountsProvider.notifier).markAlertsSeen());
      _invalidate(ref);
    } catch (_) {}
  }

  static void _invalidate(WidgetRef ref) {
    ref.invalidate(friendEdgesProvider);
    ref.invalidate(alertsProvider);
    ref.invalidate(crewActivityProvider);
    ref.invalidate(crewStreaksProvider);
    ref.invalidate(stakePledgesProvider);
    ref.invalidate(crewInvitesProvider);
    ref.invalidate(myCrewRsvpsProvider);
  }

  @override
  ConsumerState<CrewScreen> createState() => _CrewScreenState();
}

class _CrewScreenState extends ConsumerState<CrewScreen> {
  @override
  void initState() {
    super.initState();
    // A deep link (for example a push to /crew) opens the tab directly.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(socialBadgeCountsProvider.notifier).markAlertsSeen());
    });
  }

  Future<void> _refresh() async {
    CrewScreen._invalidate(ref);
    unawaited(ref.read(socialBadgeCountsProvider.notifier).refresh());
    try {
      await ref.read(friendEdgesProvider.future);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(socialRepositoryProvider);
    if (repo == null) return const CrewUnavailableView();

    final me = ref.watch(myProfileProvider).value;
    final edgesAsync = ref.watch(friendEdgesProvider);
    final edges = edgesAsync.value ?? const <FriendEdge>[];
    // F4: an error is not an empty list. The panel shows the retry.
    final noFriends =
        edgesAsync.hasValue && !edgesAsync.hasError && edges.isEmpty;
    final hasActivity =
        (ref.watch(crewActivityProvider).value ?? const []).isNotEmpty;

    final children = <Widget>[
      const MyCard(),
      if (me != null) ...[
        const CrewInvitesSection(),
        const MyCrewRsvpsSection(),
        const _FocusingNow(),
        WeeklyBoard(myId: me.userId, now: ref.watch(crewClockProvider)()),
        const FriendsPanel(part: FriendsPanelPart.requests),
        // "Invite your first crew member" next to someone focusing reads as
        // a contradiction. Hide it while there is crew activity.
        if (noFriends && !hasActivity) const _InviteFirst(),
        _AlertsSection(myId: me.userId),
        _StreaksSection(myId: me.userId),
        _StakesSection(myId: me.userId),
        if (noFriends) ...[
          const SectionHeader(title: 'Add friends'),
          const FriendsPanel(
            part: FriendsPanelPart.friends,
            showInvite: false,
            showEmptyText: false,
          ),
        ] else ...[
          const SectionHeader(title: 'Add friends'),
          const FriendsPanel(part: FriendsPanelPart.friends),
        ],
        const SectionHeader(title: 'Notifications'),
        const FriendStrugglesTile(),
      ],
    ];

    return AppScaffold(
      title: 'Crew',
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(AppSpace.s16),
          children: children,
        ),
      ),
      children: const [],
    );
  }
}

// ---------------------------------------------------------------------------
// Empty state
// ---------------------------------------------------------------------------

/// Crew with no server: the demo, or a build with no backend. Every Crew
/// link (friends, alerts, invites, exit requests) lands here, with a way
/// out, instead of a form that fails only after Save.
class CrewUnavailableView extends ConsumerWidget {
  const CrewUnavailableView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(envProvider).demoMode;
    return AppScaffold(
      title: 'Crew',
      children: [
        _Hero(
          icon: Icons.groups_outlined,
          title: demo
              ? 'Crew isn’t part of the demo'
              : 'Crew can’t connect right now',
          body: demo
              ? 'Friends, focusing together and alerts need a real account '
                  'on the server. Your tasks, trackers and focus timer work '
                  'without it.'
              : 'Friends and alerts need the server. Your tasks and focus '
                  'timer still work. Check your connection, then try again.',
          actions: [
            FilledButton(
              onPressed: () => context.go('/today'),
              child: const Text('Go to Today'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: CircleAvatar(
                radius: 32,
                backgroundColor: scheme.primaryContainer,
                child: Icon(icon, size: 32, color: scheme.onPrimaryContainer),
              ),
            ),
            Gap.h16,
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Gap.h8,
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (actions.isNotEmpty) ...[Gap.h16, ...actions],
          ],
        ),
      ),
    );
  }
}

class _InviteFirst extends ConsumerWidget {
  const _InviteFirst();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(myProfileProvider).value;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s16),
      child: _Hero(
        key: const Key('crew_empty_state'),
        icon: Icons.group_add_outlined,
        title: 'Invite your first crew member',
        body: 'Focus is easier when someone is watching. Your crew gets a '
            'push if you quit early, and you cheer them on.',
        actions: [
          FilledButton.icon(
            key: const Key('crew_invite_share'),
            onPressed: me == null
                ? null
                : () async {
                    try {
                      await ref.read(shareTextProvider)(
                        inviteShareText(me.username),
                      );
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Could not open the share sheet.'),
                        ),
                      );
                    }
                  },
            icon: const Icon(Icons.ios_share, size: 18),
            label: const Text('Share invite link'),
          ),
          Gap.h8,
          Text(
            'Or find friends from your contacts or by username below.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Focusing now
// ---------------------------------------------------------------------------

class _FocusingNow extends ConsumerWidget {
  const _FocusingNow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(crewActivityProvider).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Focusing now',
          trailing: _CountPill(count: list.length),
        ),
        for (final a in list) _ActivityTile(activity: a),
      ],
    );
  }
}

class _ActivityTile extends ConsumerStatefulWidget {
  const _ActivityTile({required this.activity});

  final CrewActivity activity;

  @override
  ConsumerState<_ActivityTile> createState() => _ActivityTileState();
}

class _ActivityTileState extends ConsumerState<_ActivityTile> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.activity;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = ref.watch(crewClockProvider)();
    final left = a.plannedEndAt.difference(now);
    final title = a.taskTitle?.trim();
    // A Row, not a ListTile: the countdown and the chip can grow with a
    // large text size.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      child: Row(
        children: [
          CrewAvatar(profile: a.owner),
          Gap.w16,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.owner.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge,
                ),
                Text(
                  title == null || title.isEmpty ? 'Focusing' : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Gap.w8,
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                countdownText(left),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (a.paused) ...[
                Gap.h4,
                _Chip(
                  text: 'paused',
                  color: scheme.tertiaryContainer,
                  textColor: scheme.onTertiaryContainer,
                ),
              ],
            ],
          ),
          // R21: leave an ongoing session.
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (_) => confirmLeaveCrew(context, ref, a),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'leave', child: Text('Leave this crew')),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Alerts
// ---------------------------------------------------------------------------

class _AlertsSection extends ConsumerWidget {
  const _AlertsSection({required this.myId});

  final String myId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(alertsProvider).value ?? const <QuitAlert>[];
    if (all.isEmpty) return const SizedBox.shrink();
    final shown = all.take(crewAlertLimit).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Alerts',
          trailing: all.length > shown.length
              ? TextButton(
                  onPressed: () => context.push('/social/alerts'),
                  child: const Text('See all'),
                )
              : null,
        ),
        for (final a in shown)
          _AlertTile(alert: a, mine: a.owner.userId == myId),
      ],
    );
  }
}

class _AlertTile extends ConsumerWidget {
  const _AlertTile({required this.alert, required this.mine});

  final QuitAlert alert;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = ref.watch(crewClockProvider)();
    final muted = alert.kind == AlertKind.interrupted;
    final escalation = escalationLabel(alert.escalationLevel);
    final expired = alert.photoExpiredAt(now);

    final tile = ListTile(
      key: Key('crew_alert_${alert.id}'),
      contentPadding: EdgeInsets.zero,
      leading: _AlertThumb(alert: alert, expired: expired),
      title: Text(
        alertHeaderText(alert, mine: mine),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: AppSpace.s4),
        child: Wrap(
          spacing: AppSpace.s8,
          runSpacing: AppSpace.s4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(_ago(alert.createdAt, now)),
            if (mine) const Text('You'),
            if (escalation != null)
              _Chip(
                text: escalation,
                color: AppTokens.of(context).loss.withValues(alpha: 0.14),
                textColor: AppTokens.of(context).loss,
              ),
            if (muted) const _Chip(text: 'No alert sent'),
            if (expired)
              Text(
                'Photo expired',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/social/alerts/${alert.id}'),
    );
    return muted ? Opacity(opacity: 0.55, child: tile) : tile;
  }
}

class _AlertThumb extends ConsumerWidget {
  const _AlertThumb({required this.alert, required this.expired});

  final QuitAlert alert;
  final bool expired;

  static const double size = 44;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    Widget placeholder(IconData icon) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(kRadiusSmall),
          ),
          child: Icon(icon, size: 22, color: scheme.onSurfaceVariant),
        );

    final path = alert.photoPath;
    if (expired) return placeholder(Icons.hide_image_outlined);
    if (path == null) {
      return switch (alert.kind) {
        AlertKind.lostDay => placeholder(Icons.event_busy_outlined),
        AlertKind.interrupted => placeholder(Icons.power_settings_new),
        _ => CrewAvatar(profile: alert.owner, radius: size / 2),
      };
    }
    final url = ref.watch(clownPhotoUrlProvider(path)).value;
    if (url == null) return placeholder(Icons.photo_camera_outlined);
    return ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusSmall),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder(Icons.photo_camera_outlined),
      ),
    );
  }
}

String _ago(DateTime when, DateTime now) {
  final diff = now.difference(when);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}

// ---------------------------------------------------------------------------
// Streaks
// ---------------------------------------------------------------------------

class _StreaksSection extends ConsumerWidget {
  const _StreaksSection({required this.myId});

  final String myId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = [...?ref.watch(crewStreaksProvider).value]
      ..sort((a, b) => b.current.compareTo(a.current));
    if (list.isEmpty) return const SizedBox.shrink();
    final now = ref.watch(crewClockProvider)();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Crew streaks'),
        for (final s in list)
          ListTile(
            key: Key('crew_streak_${s.friend.userId}'),
            contentPadding: EdgeInsets.zero,
            leading: CrewAvatar(profile: s.friend),
            title: Text(
              s.friend.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(_streakSubtitle(s, myId, now)),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.local_fire_department,
                  size: 22,
                  semanticLabel: 'streak',
                  color: s.current > 0
                      ? const Color(0xFFF2711C)
                      : scheme.onSurfaceVariant,
                ),
                Gap.w4,
                Text(
                  '${s.current}',
                  key: Key('crew_streak_count_${s.friend.userId}'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: s.current > 0 ? null : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// "Best 12" or "Best 12 · broken by @sam".
String _streakSubtitle(CrewStreak s, String myId, DateTime now) {
  final parts = ['Best ${s.best}'];
  final broken = s.brokenAt;
  if (broken != null && now.difference(broken) <= const Duration(days: 7)) {
    final by = s.brokenById;
    if (by == myId) {
      parts.add('broken by you');
    } else if (by == s.friend.userId) {
      parts.add('broken by @${s.friend.username}');
    } else {
      parts.add('broken');
    }
  }
  return parts.join(' · ');
}

// ---------------------------------------------------------------------------
// Stakes
// ---------------------------------------------------------------------------

class _StakesSection extends ConsumerWidget {
  const _StakesSection({required this.myId});

  final String myId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(stakePledgesProvider).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Stakes'),
        for (final p in list) _PledgeTile(pledge: p, myId: myId),
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.s4),
          child: Text(
            'Honor system. Win the Year never moves money.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    );
  }
}

class _PledgeTile extends ConsumerWidget {
  const _PledgeTile({required this.pledge, required this.myId});

  final StakePledge pledge;
  final String myId;

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    String message;
    try {
      await action();
      message = done;
    } catch (e) {
      message = socialErrorMessage(e);
    }
    ref.invalidate(stakePledgesProvider);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(socialRepositoryProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = pledge;
    final amount = formatStakeCents(p.amountCents);
    final owner = p.ownerId == myId;
    final ownerName =
        p.ownerUsername == null ? 'Your friend' : '@${p.ownerUsername}';
    final refereeName =
        p.refereeUsername == null ? 'your referee' : '@${p.refereeUsername}';

    final String title;
    final String subtitle;
    final List<Widget> actions = [];
    switch (p.status) {
      case StakeStatus.owed:
        title = owner
            ? 'You owe $amount to ${p.charity}'
            : '$ownerName owes $amount to ${p.charity}';
        subtitle = owner
            ? 'Pay the charity, then tap "I paid". $refereeName checks.'
            : 'You are the referee. Not paid yet.';
        if (owner) {
          actions.add(
            FilledButton(
              key: Key('stake_paid_${p.id}'),
              onPressed: repo == null
                  ? null
                  : () => _act(
                        context,
                        ref,
                        () => repo.markStakePaid(p.id),
                        'Marked as paid. $refereeName will confirm.',
                      ),
              child: const Text('I paid'),
            ),
          );
        } else {
          actions.add(
            OutlinedButton(
              key: Key('stake_forgive_${p.id}'),
              onPressed: repo == null
                  ? null
                  : () => _act(
                        context,
                        ref,
                        () => repo.forgiveStake(p.id),
                        'Forgiven.',
                      ),
              child: const Text('Forgive'),
            ),
          );
        }
      case StakeStatus.paidClaimed:
        title = owner
            ? 'You paid $amount to ${p.charity}'
            : '$ownerName says they paid $amount to ${p.charity}';
        subtitle = owner
            ? 'Waiting for $refereeName to confirm.'
            : 'Check and confirm.';
        if (!owner) {
          actions
            ..add(
              FilledButton(
                key: Key('stake_confirm_${p.id}'),
                onPressed: repo == null
                    ? null
                    : () => _act(
                          context,
                          ref,
                          () => repo.confirmStakePaid(p.id),
                          'Confirmed.',
                        ),
                child: const Text('Confirm paid'),
              ),
            )
            ..add(
              OutlinedButton(
                key: Key('stake_forgive_${p.id}'),
                onPressed: repo == null
                    ? null
                    : () => _act(
                          context,
                          ref,
                          () => repo.forgiveStake(p.id),
                          'Forgiven.',
                        ),
                child: const Text('Forgive'),
              ),
            );
        }
      case StakeStatus.confirmed:
        title = owner
            ? 'You paid $amount to ${p.charity}'
            : '$ownerName paid $amount to ${p.charity}';
        subtitle = 'Confirmed';
      case StakeStatus.forgiven:
        title = owner
            ? '$amount to ${p.charity}: forgiven'
            : '$ownerName: $amount to ${p.charity}, forgiven';
        subtitle = 'Forgiven';
    }

    final settled =
        p.status == StakeStatus.confirmed || p.status == StakeStatus.forgiven;
    return Card(
      key: Key('stake_${p.id}'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  settled
                      ? Icons.check_circle_outline
                      : Icons.volunteer_activism_outlined,
                  color: settled ? scheme.onSurfaceVariant : scheme.primary,
                ),
                Gap.w12,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: settled ? scheme.onSurfaceVariant : null,
                        ),
                      ),
                      Gap.h4,
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (actions.isNotEmpty) ...[
              Gap.h12,
              Wrap(
                alignment: WrapAlignment.end,
                spacing: AppSpace.s8,
                runSpacing: AppSpace.s8,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Small pieces
// ---------------------------------------------------------------------------

class _Chip extends StatelessWidget {
  const _Chip({required this.text, this.color, this.textColor});

  final String text;
  final Color? color;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.s8,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: color ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(kRadiusSmall),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: textColor ?? scheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Chip(
      text: '$count',
      color: scheme.primaryContainer,
      textColor: scheme.onPrimaryContainer,
    );
  }
}
