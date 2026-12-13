import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../domain/focus/focus_session.dart';
import '../../../ui/spacing.dart';
import '../../social/crew_session_service.dart';
import '../crew_call_pause.dart';
import '../focus_session_controller.dart';
import 'crew_exit_widgets.dart';
import 'emergency_exit_sheet.dart';
import 'session_ended_sheet.dart';
import 'talk_down_sheet.dart';

/// What the "end early" flow does after the crew step.
enum CrewEndGate {
  /// No crew, the request failed, or the window ended: run the old flow
  /// (shame delay, photo check).
  proceed,

  /// The user stays.
  cancel,

  /// The crew excused the user and the session ended (approved exit).
  ended,
}

/// An end by hand with less than this left counts as completed (F15): no
/// talk-down, no photo check, no alert.
const Duration completedGrace = Duration(seconds: 60);

/// True if an end of [session] at [now] counts as completed.
bool endsAsCompleted(FocusSession session, DateTime now) =>
    session.effectivePlannedEndAt(now).difference(now) < completedGrace;

/// The crew of the focus session [sessionId], or null with no crew session.
///
/// A crew member that is not a known friend shows as "Crew member".
Future<List<Profile>?> activeCrewProfiles(
  WidgetRef ref,
  String sessionId,
) async {
  final service = ref.read(crewSessionServiceProvider);
  final ids = await service.startedCrew(sessionId);
  if (ids == null) return null;
  var friends = const <Profile>[];
  try {
    friends = await ref
        .read(acceptedFriendsProvider.future)
        .timeout(const Duration(seconds: 3));
  } catch (_) {
    // The sheet still works with placeholders.
  }
  final byId = {for (final f in friends) f.userId: f};
  return [
    for (final id in ids)
      byId[id] ??
          Profile(
            userId: id,
            username: 'crew',
            displayName: 'Crew member',
            discoverableByEmail: false,
          ),
  ];
}

/// The crew step of "Hold to end early" (R8 talk-down, R17 emergency).
///
/// It never traps the user: with no crew, no repository, or a failed
/// request, it returns [CrewEndGate.proceed].
Future<CrewEndGate> runCrewEndGate(
  BuildContext context,
  WidgetRef ref,
  FocusSession session, {
  List<Profile>? crew,
  bool crewLoaded = false,
}) async {
  final repo = ref.read(socialRepositoryProvider);
  if (repo == null) return CrewEndGate.proceed;
  if (!crewLoaded) {
    try {
      crew = await activeCrewProfiles(ref, session.id)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return CrewEndGate.proceed;
    }
  }
  if (crew == null) return CrewEndGate.proceed;
  if (!context.mounted) return CrewEndGate.cancel;

  final outcome = await TalkDownSheet.show(
    context,
    repository: repo,
    sessionId: session.id,
    crew: crew,
    plannedEndAt: session.effectivePlannedEndAt(DateTime.now()),
  );
  switch (outcome) {
    case TalkDownOutcome.stay:
      return CrewEndGate.cancel;
    case TalkDownOutcome.endAnyway:
    case TalkDownOutcome.fallback:
      return CrewEndGate.proceed;
    case TalkDownOutcome.emergency:
      if (!context.mounted) return CrewEndGate.cancel;
      final ended = await runEmergencyExit(context, ref, session);
      return ended ? CrewEndGate.ended : CrewEndGate.cancel;
  }
}

/// Asks the crew to excuse the user (R17). On approval it ends the focus
/// session as [FocusSessionEndReason.approvedExit]: the crew session ends as
/// `approved_exit` (no alert, no streak reset, no stake).
///
/// Returns true if the session ended.
Future<bool> runEmergencyExit(
  BuildContext context,
  WidgetRef ref,
  FocusSession session,
) async {
  final repo = ref.read(socialRepositoryProvider);
  if (repo == null) return false;
  // Read the controller before the await: the widget can go away.
  final controller = ref.read(activeFocusSessionProvider.notifier);
  final approved = await EmergencyExitSheet.show(
    context,
    repository: repo,
    sessionId: session.id,
  );
  if (!approved) return false;
  await controller.endSession(reason: FocusSessionEndReason.approvedExit);
  if (context.mounted) {
    await showSessionEndedSheet(context, kind: SessionEndedKind.excused);
  }
  return true;
}

/// The crew tools under the "end early" button: the call pause (R16) and
/// the emergency exit (R17). It shows nothing without a crew session.
class CrewSessionTools extends ConsumerWidget {
  const CrewSessionTools({
    super.key,
    required this.session,
    required this.now,
    this.enabled = true,
  });

  final FocusSession session;
  final DateTime now;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pauser = ref.watch(crewCallPauseProvider);
    if (!pauser.crewActive(session.id)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Future<void> pause() async {
      final messenger = ScaffoldMessenger.of(context);
      final result = await pauser.pause(session);
      final text = switch (result) {
        CallPauseResult.paused => null,
        CallPauseResult.limit => 'No call pauses left in this session.',
        CallPauseResult.notAllowed => 'You can’t pause right now.',
        CallPauseResult.failed => pauser.lastError == null
            ? 'Couldn’t pause. Check your connection and try again.'
            : crewExitErrorMessage(pauser.lastError!),
      };
      if (text != null) {
        messenger.showSnackBar(SnackBar(content: Text(text)));
      }
    }

    final left = session.pausesLeft;
    final Widget pauseRow;
    if (session.isPaused) {
      final remaining = FocusSession.maxPause - session.pauseElapsed(now);
      final m = remaining.inMinutes;
      final s = (remaining.inSeconds % 60).toString().padLeft(2, '0');
      pauseRow = Container(
        key: const Key('crew_pause_active'),
        padding: const EdgeInsets.all(AppSpace.s12),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(Icons.phone_paused, color: scheme.onSecondaryContainer),
            Gap.w12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Paused for a call',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Resumes on its own in $m:$s',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            Gap.w8,
            FilledButton(
              key: const Key('crew_resume'),
              onPressed: enabled ? () => pauser.resume(session) : null,
              child: const Text('Resume'),
            ),
          ],
        ),
      );
    } else {
      pauseRow = Row(
        children: [
          OutlinedButton.icon(
            key: const Key('crew_pause'),
            onPressed: enabled && left > 0 ? pause : null,
            icon: const Icon(Icons.phone_in_talk_outlined, size: 18),
            label: const Text('Pause for a call'),
          ),
          Gap.w12,
          Expanded(
            child: Text(
              left <= 0
                  ? 'No call pauses left'
                  : '$left of ${FocusSession.maxPauses} left · 10 min each',
              key: const Key('crew_pauses_left'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Gap.h16,
        pauseRow,
        Gap.h4,
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('crew_emergency'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            ),
            onPressed: enabled
                ? () => unawaited(runEmergencyExit(context, ref, session))
                : null,
            icon: const Icon(Icons.health_and_safety_outlined, size: 18),
            label: const Text('Emergency? Ask your crew to excuse you'),
          ),
        ),
      ],
    );
  }
}
