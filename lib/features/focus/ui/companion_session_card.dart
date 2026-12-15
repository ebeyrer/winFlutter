import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/auth.dart';
import '../../../app/errors.dart';
import '../../../app/supabase.dart';
import '../../../data/focus/remote_focus_command_repository.dart';
import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/spacing.dart';
import '../../social/ui/crew_avatar.dart';
import '../../social/ui/crew_picker_sheet.dart' show formatStakeCents;
import '../focus_ticker_provider.dart';
import '../remote_focus_session_provider.dart';

/// Sends a stop command to the iPhone. Tests override it.
///
/// Returns normally when the command is saved; the iPhone runs it later.
final companionStopSenderProvider =
    Provider<Future<void> Function()>((ref) {
  return () async {
    final client = ref.read(supabaseProvider).client;
    final auth = ref.read(authStateProvider).valueOrNull;
    final uid = client?.auth.currentUser?.id;
    if (client == null ||
        auth == null ||
        !auth.isSignedIn ||
        auth.isDemo ||
        uid == null) {
      throw StateError('Sign in to stop Focus on your iPhone.');
    }
    await RemoteFocusCommandRepository(client)
        .send(userId: uid, command: 'stop');
  };
});

/// "Focus is running on your iPhone": the iPhone session, live, on the Mac.
///
/// It is read-only. A solo session can be stopped from here. A crew session
/// ends only on the iPhone, so that the crew sees how it ends (the
/// talk-down and the clown cam run there).
class CompanionSessionCard extends ConsumerStatefulWidget {
  const CompanionSessionCard({super.key, required this.companion});

  final CompanionSession companion;

  @override
  ConsumerState<CompanionSessionCard> createState() =>
      _CompanionSessionCardState();
}

class _CompanionSessionCardState extends ConsumerState<CompanionSessionCard> {
  bool _stopping = false;
  bool _stopSent = false;

  Future<void> _stop() async {
    setState(() => _stopping = true);
    try {
      await ref.read(companionStopSenderProvider)();
      if (!mounted) return;
      setState(() => _stopSent = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sent “Stop Focus” to your iPhone.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = widget.companion;
    final crew = c.crew;
    final now = ref.watch(nowTickerProvider).valueOrNull ?? DateTime.now();

    // During a call pause the time stops; the iPhone moves the end later.
    final pausedAt = crew?.pausedAt;
    final remaining =
        c.session.plannedEndAt.difference(pausedAt ?? now);
    final friends = ref.watch(acceptedFriendsProvider).valueOrNull;

    return Card(
      key: const Key('companion_session_card'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.phone_iphone, color: scheme.primary),
                Gap.w8,
                Expanded(
                  child: Text(
                    'Focus is running on your ${c.session.platformLabel}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            Gap.h12,
            Text(
              c.isPaused
                  ? 'Paused for a call'
                  : '${formatCompanionRemaining(remaining)} left',
              key: const Key('companion_session_remaining'),
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (c.isPaused)
              Text(
                '${formatCompanionRemaining(remaining)} left when the call ends',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            if (crew != null && !crew.hideTaskName && crew.taskTitle != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.s8),
                child: Text(
                  crew.taskTitle!,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            Gap.h12,
            if (c.isCrew)
              _CrewLine(crew: crew!, friends: friends)
            else
              Text(
                'Solo session',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            Gap.h12,
            if (c.isCrew)
              Text(
                'Crew sessions end on your iPhone, so your crew sees how '
                'it ends.',
                key: const Key('companion_session_crew_note'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              OutlinedButton.icon(
                key: const Key('companion_session_stop'),
                onPressed: _stopping || _stopSent ? null : _stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(
                  _stopSent
                      ? 'Waiting for your iPhone…'
                      : (_stopping ? 'Sending…' : 'Stop on iPhone'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CrewLine extends StatelessWidget {
  const _CrewLine({required this.crew, required this.friends});

  final OwnCrewSession crew;
  final List<Profile>? friends;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byId = {for (final f in friends ?? const <Profile>[]) f.userId: f};
    final members = [
      for (final id in crew.memberIds)
        if (byId[id] case final p?) p,
    ];
    final text = companionCrewText(crew.memberIds, friends ?? const []);
    return Row(
      key: const Key('companion_session_crew'),
      children: [
        if (members.isNotEmpty) ...[
          CrewAvatarStack(profiles: members),
          Gap.w12,
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: theme.textTheme.bodyLarge),
              if (crew.hasStake)
                Text(
                  '${formatStakeCents(crew.stakeCents!)} to '
                  '${crew.stakeCharity} if you quit',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// "Alex and Sam will know if you quit." with friend names, or a count when
/// a member is not a known friend.
String companionCrewText(List<String> memberIds, List<Profile> friends) {
  final byId = {for (final f in friends) f.userId: f};
  final labels = [
    for (final id in memberIds)
      if (byId[id] != null) byId[id]!.label,
  ];
  final n = memberIds.length;
  if (labels.length == n && n > 0) {
    final names = n == 1
        ? labels.first
        : '${labels.sublist(0, n - 1).join(', ')} and ${labels.last}';
    return '$names will know if you quit.';
  }
  return n == 1
      ? '1 friend will know if you quit.'
      : '$n friends will know if you quit.';
}

/// "1:05:09" or "24:59". Negative times show as "0:00".
String formatCompanionRemaining(Duration d) {
  if (d.isNegative) return '0:00';
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$s';
  return '$m:$s';
}
