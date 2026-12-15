import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../ui/components/section_header.dart';
import '../../../ui/spacing.dart';
import '../crew_session_service.dart';
import '../social_badge.dart';
import 'crew_avatar.dart';
import 'crew_picker_sheet.dart' show formatStakeCents;
import 'crew_screen.dart' show crewActivityProvider;
import 'user_profile_sheet.dart' show socialErrorMessage;

// Crew consent (docs/CREW_V2_SPEC.md R21 to R25): the invite, the referee
// answer, leaving a crew, the owner's view of the answers and the
// notification settings.

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------

/// Open sessions of friends that wait for my answer (R21, R22).
final crewInvitesProvider =
    FutureProvider.autoDispose<List<CrewInvite>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  return repo.crewInvites();
});

/// The answers to my running crew session, or null (R21, R22).
final myCrewRsvpsProvider =
    FutureProvider.autoDispose<CrewRsvps?>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return null;
  final id = ref.watch(crewSessionServiceProvider).activeSessionId;
  if (id == null) return null;
  return repo.crewRsvps(id);
});

/// My settings about each friend (R24).
final friendSettingsProvider =
    FutureProvider.autoDispose<Map<String, FriendSettings>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const {};
  return repo.friendSettings();
});

/// Friends who said "never make me referee" about me (R24).
final refereeOptOutsProvider =
    FutureProvider.autoDispose<Set<String>>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const {};
  return repo.refereeOptOuts();
});

/// "Tell me when friends struggle" (R25). Off by default.
final notifyFriendStrugglesProvider =
    FutureProvider.autoDispose<bool>((ref) async {
  ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return false;
  return repo.notifyFriendStruggles();
});

// ---------------------------------------------------------------------------
// Copy
// ---------------------------------------------------------------------------

/// "Sam wants you on a 50-min session".
String crewInviteTitle(CrewInvite i) =>
    '${i.owner.label} wants you on a ${i.minutes}-min session';

/// The referee question, or null when there is none.
String? crewInviteRefereeText(CrewInvite i) {
  if (!i.asksReferee) return null;
  final cents = i.stakeCents;
  final charity = i.stakeCharity;
  final stake = cents == null ? 'a stake' : 'a ${formatStakeCents(cents)} stake';
  final to = charity == null || charity.isEmpty ? '' : ' to $charity';
  return 'They want you as referee for $stake$to. If they quit, you check '
      'that they paid. Nobody moves money in the app.';
}

/// What the owner sees about the stake (R22), or null.
String? stakeStateText(CrewStakeState s) => switch (s) {
      CrewStakeState.pending => 'Stake waits for your referee.',
      CrewStakeState.live => 'Stake is on. Your referee said yes.',
      CrewStakeState.declined => 'No stake this time: your referee said no.',
      CrewStakeState.expired =>
        'No stake this time: your referee did not answer.',
      CrewStakeState.none => null,
    };

/// Friendly copy for the consent errors.
String crewConsentErrorMessage(Object e) {
  if (e is PostgrestException) {
    if (e.message.contains('session_ended')) return 'That session is over.';
    if (e.message.contains('referee_not_allowed')) {
      return 'That friend does not referee stakes. Pick someone else.';
    }
  }
  return socialErrorMessage(e, notAllowed: 'You are not on that crew.');
}

// ---------------------------------------------------------------------------
// Invites (crew member)
// ---------------------------------------------------------------------------

/// The open invites on the Crew tab. Hidden when there are none.
class CrewInvitesSection extends ConsumerWidget {
  const CrewInvitesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(crewInvitesProvider).valueOrNull ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Invites'),
        for (final i in list) CrewInviteCard(invite: i),
      ],
    );
  }
}

class CrewInviteCard extends ConsumerStatefulWidget {
  const CrewInviteCard({super.key, required this.invite});

  final CrewInvite invite;

  @override
  ConsumerState<CrewInviteCard> createState() => _CrewInviteCardState();
}

class _CrewInviteCardState extends ConsumerState<CrewInviteCard> {
  bool _busy = false;

  Future<void> _answer({required bool accept, bool? referee}) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String message;
    try {
      final a = await repo.answerCrewInvite(
        widget.invite.sessionId,
        accept: accept,
        referee: referee,
      );
      final name = widget.invite.owner.label;
      if (a.status == CrewRsvp.declined) {
        message = 'Not tonight. $name will see that you passed.';
      } else if (referee == true && a.stakeState != CrewStakeState.live) {
        message = 'You are in. The stake was already off.';
      } else if (referee == true) {
        message = 'You are in, and you are the referee.';
      } else {
        message = 'You are in. You will hear if $name quits.';
      }
    } catch (e) {
      message = crewConsentErrorMessage(e);
    }
    ref.invalidate(crewInvitesProvider);
    ref.invalidate(crewActivityProvider);
    unawaited(ref.read(socialBadgeCountsProvider.notifier).refresh());
    if (mounted) setState(() => _busy = false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.invite;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = i.taskTitle?.trim();
    final refereeText = crewInviteRefereeText(i);
    final alreadyIn = i.status == CrewRsvp.inCrew;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: AppSpace.s8),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CrewAvatar(profile: i.owner),
                Gap.w16,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(crewInviteTitle(i), style: theme.textTheme.bodyLarge),
                      if (title != null && title.isNotEmpty)
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (refereeText != null) ...[
              Gap.h8,
              Text(refereeText, style: theme.textTheme.bodyMedium),
            ],
            Gap.h16,
            Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _answer(accept: false),
                  child: Text(alreadyIn ? 'Leave' : 'Not tonight'),
                ),
                if (i.asksReferee) ...[
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _answer(accept: true, referee: false),
                    child: Text(alreadyIn ? 'No referee' : 'In, no referee'),
                  ),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _answer(accept: true, referee: true),
                    child: Text(alreadyIn ? 'Referee it' : "I'm in + referee"),
                  ),
                ] else
                  FilledButton(
                    onPressed: _busy ? null : () => _answer(accept: true),
                    child: const Text("I'm in"),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Leave (crew member, ongoing session)
// ---------------------------------------------------------------------------

/// Asks, then leaves a friend's ongoing session. Returns true if it left.
Future<bool> confirmLeaveCrew(
  BuildContext context,
  WidgetRef ref,
  CrewActivity activity,
) async {
  final repo = ref.read(socialRepositoryProvider);
  if (repo == null) return false;
  final messenger = ScaffoldMessenger.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Leave ${activity.owner.label}\'s crew?'),
      content: const Text(
        'You will not get their exit requests or quit alert for this '
        'session, and it will not count for your streak.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Stay'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Leave'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  String message;
  var left = false;
  try {
    await repo.leaveCrew(activity.sessionId);
    message = 'You left the crew.';
    left = true;
  } catch (e) {
    message = crewConsentErrorMessage(e);
  }
  ref.invalidate(crewActivityProvider);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
  return left;
}

// ---------------------------------------------------------------------------
// The owner's view of the answers
// ---------------------------------------------------------------------------

/// "Your session": who said yes, and the stake. Hidden with no running
/// crew session.
class MyCrewRsvpsSection extends ConsumerWidget {
  const MyCrewRsvpsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rsvps = ref.watch(myCrewRsvpsProvider).valueOrNull;
    if (rsvps == null || rsvps.members.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stake = stakeStateText(rsvps.stakeState);
    final waiting = rsvps.count(CrewRsvp.invited);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Your crew',
          trailing: IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(myCrewRsvpsProvider),
          ),
        ),
        Text(
          '${rsvps.count(CrewRsvp.inCrew)} in'
          '${waiting > 0 ? ', $waiting not answered yet' : ''}. '
          'Only friends who are in get your exit requests and quit alert.',
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (stake != null) ...[
          Gap.h8,
          Text(stake, style: theme.textTheme.bodyMedium),
        ],
        for (final m in rsvps.members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CrewAvatar(profile: m.member),
            title: Text(m.member.label),
            subtitle: m.isReferee ? const Text('Referee') : null,
            trailing: Text(
              switch (m.status) {
                CrewRsvp.inCrew => 'In',
                CrewRsvp.declined => 'Not tonight',
                CrewRsvp.invited => 'Invited',
              },
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

/// The three per-friend settings (R24), for the profile sheet of a friend.
class FriendSettingsTiles extends ConsumerStatefulWidget {
  const FriendSettingsTiles({super.key, required this.friend});

  final Profile friend;

  @override
  ConsumerState<FriendSettingsTiles> createState() =>
      _FriendSettingsTilesState();
}

class _FriendSettingsTilesState extends ConsumerState<FriendSettingsTiles> {
  FriendSettings? _local;
  bool _busy = false;

  Future<void> _set(FriendSettings next) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final before = _local;
    setState(() {
      _local = next;
      _busy = true;
    });
    try {
      await repo.setFriendSettings(widget.friend.userId, next);
      ref.invalidate(friendSettingsProvider);
    } catch (e) {
      if (mounted) setState(() => _local = before);
      messenger.showSnackBar(SnackBar(content: Text(socialErrorMessage(e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(friendSettingsProvider).valueOrNull;
    final s = _local ?? all?[widget.friend.userId] ?? FriendSettings.none;
    final enabled = all != null && !_busy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mute'),
          subtitle: const Text('No notifications from them.'),
          value: s.muted,
          onChanged: enabled ? (v) => _set(s.copyWith(muted: v)) : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Only tell me if they quit'),
          subtitle: const Text('No invites or reactions from them.'),
          value: s.quitOnly,
          onChanged: enabled && !s.muted
              ? (v) => _set(s.copyWith(quitOnly: v))
              : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Never make me referee'),
          subtitle: const Text('They cannot pick you for a money stake.'),
          value: s.neverReferee,
          onChanged:
              enabled ? (v) => _set(s.copyWith(neverReferee: v)) : null,
        ),
      ],
    );
  }
}

/// "Tell me when friends struggle" (R25), for the Crew tab.
class FriendStrugglesTile extends ConsumerStatefulWidget {
  const FriendStrugglesTile({super.key});

  @override
  ConsumerState<FriendStrugglesTile> createState() =>
      _FriendStrugglesTileState();
}

class _FriendStrugglesTileState extends ConsumerState<FriendStrugglesTile> {
  bool? _local;
  bool _busy = false;

  Future<void> _set(bool value) async {
    final repo = ref.read(socialRepositoryProvider);
    if (repo == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final before = _local;
    setState(() {
      _local = value;
      _busy = true;
    });
    try {
      await repo.setNotifyFriendStruggles(value);
      ref.invalidate(notifyFriendStrugglesProvider);
    } catch (e) {
      if (mounted) setState(() => _local = before);
      messenger.showSnackBar(SnackBar(content: Text(socialErrorMessage(e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(notifyFriendStrugglesProvider);
    final value = _local ?? async.valueOrNull ?? false;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Tell me when friends struggle'),
      subtitle: const Text(
        'A friend quit 3 times this week, even if you were not on that crew.',
      ),
      value: value,
      onChanged: async.hasValue && !_busy ? _set : null,
    );
  }
}
