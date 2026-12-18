import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/auth.dart';
import '../../../app/supabase.dart';
import '../../../data/social/social_models.dart';
import '../../../domain/focus/focus_session.dart';
import '../../../domain/focus/focus_policy.dart';
import '../../../domain/focus/focus_friction.dart';
import '../../../app/theme.dart';
import '../../../platform/restriction_engine/restriction_engine.dart'
    show NoBlockedAppsSelectedException;
import '../../../ui/app_scaffold.dart';
import '../../../ui/spacing.dart';
import '../../../ui/components/w_drop_celebration_overlay.dart';
import '../../today/today_controller.dart';
import '../../today/today_models.dart';
import '../dumb_phone_session_gate_controller.dart';
import '../focus_policy_controller.dart';
import 'focus_policy_editor_screen.dart';
import '../focus_session_controller.dart';
import '../focus_ticker_provider.dart';
import '../remote_focus_session_provider.dart';
import '../w_celebration_decider.dart';
import '../task_unlock/active_session_task_unlock_controller.dart';
import 'choose_blocked_apps_dialog.dart';
import 'companion_session_card.dart';
import 'crew_end_flow.dart';
import 'session_ended_sheet.dart';
import 'focus_block_copy.dart';
import 'widgets/hold_to_confirm_button.dart';
import 'widgets/task_unlock_picker_sheet.dart';
import '../../../ui/components/clown_cam_gate_sheet.dart';
import '../../../ui/components/shame_delay_sheet.dart';
import '../../social/crew_preferences.dart';
import '../../social/ui/crew_picker_sheet.dart';
import '../../../data/social/social_providers.dart'
    show socialRepositoryProvider;
import '../../../app/errors.dart';
import '../../../ui/components/error_state.dart';
import '../../../ui/components/fit_segments.dart';

class FocusDashboardScreen extends ConsumerStatefulWidget {
  const FocusDashboardScreen({super.key});

  @override
  ConsumerState<FocusDashboardScreen> createState() =>
      _FocusDashboardScreenState();
}

class _FocusDashboardScreenState extends ConsumerState<FocusDashboardScreen> {
  static const double _kWCelebrationChance = 0.28;
  late final WCelebrationDecider _wCelebration =
      WCelebrationDecider(chance: _kWCelebrationChance);

  bool _showW = false;

  void _maybeTriggerWCelebration({
    required AsyncValue<FocusSession?>? previous,
    required AsyncValue<FocusSession?> next,
  }) {
    final prevSession = previous?.value;
    final nextSession = next.value;
    if (prevSession == null) return;

    // Transition: active -> none (ended)
    if (prevSession.isActive && nextSession == null && !next.isLoading) {
      final now = DateTime.now();
      final shouldPlay = _wCelebration.shouldCelebrateCompletedSession(
        session: prevSession,
        now: now,
      );
      if (!shouldPlay) return;

      if (mounted) {
        setState(() => _showW = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<FocusSession?>>(
      activeFocusSessionProvider,
      (previous, next) =>
          _maybeTriggerWCelebration(previous: previous, next: next),
    );

    final active = ref.watch(activeFocusSessionProvider);
    final companion = ref.watch(companionSessionProvider).value;
    final startError = ref.watch(focusStartErrorProvider);
    final policies = ref.watch(focusPolicyListProvider);

    return AppScaffold(
      title: 'Focus',
      leading: BackButton(
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/today');
          }
        },
      ),
      actions: [
        IconButton(
          tooltip: 'Focus history',
          onPressed: () => context.go('/focus/history'),
          icon: const Icon(Icons.history),
        ),
        IconButton(
          tooltip: 'Focus policies',
          onPressed: () => context.go('/focus/policies'),
          icon: const Icon(Icons.tune),
        ),
      ],
      body: Stack(
        children: [
          ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.all(AppSpace.s16),
            children: [
              // "Start on iPhone" card: show on macOS so the user can start Focus on the iPhone from the Mac.
              // On the Mac: the iPhone session, live, while one runs.
              if (companion != null) ...[
                CompanionSessionCard(companion: companion),
                Gap.h12,
              ] else if (!kIsWeb &&
                  defaultTargetPlatform == TargetPlatform.macOS) ...[
                const RemoteStartOnIPhoneCard(),
                Gap.h12,
              ],
              Builder(
                builder: (context) {
                  final session = active.value;
                  // If we're loading but still have the previous session, treat this as
                  // "ending..." rather than a full blank loading state.
                  final isEnding = active.isLoading && session != null;

                  if (active.isLoading && session == null) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  if (active.hasError && session == null) {
                    return ErrorState(
                      title: 'Couldn’t load your focus session',
                      message: friendlyError(active.error!),
                      onRetry: () => ref.invalidate(activeFocusSessionProvider),
                    );
                  }

                  return _ActiveSessionCard(
                    session: session,
                    isEnding: isEnding,
                    error: active.hasError ? active.error : null,
                  );
                },
              ),
              Gap.h12,
              Builder(
                builder: (context) {
                  final sessionActive = active.value?.isActive == true;
                  if (!sessionActive && companion != null) {
                    // One session at a time for the account: the synced
                    // session is the iPhone's until it ends.
                    return Card(
                      key: const Key('focus_start_blocked_by_iphone'),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.s12),
                        child: Text(
                          'You can start a session here when the one on your '
                          'iPhone ends.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    );
                  }
                  if (sessionActive) return const SizedBox.shrink();
                  final startCard = policies.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => ErrorState(
                      title: 'Couldn’t load policies',
                      message: friendlyError(e),
                      onRetry: () => ref.invalidate(focusPolicyListProvider),
                    ),
                    data: (items) => _StartSessionCard(
                      policies: items,
                    ),
                  );
                  if (startError == null) return startCard;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ErrorState(
                        key: const Key('focus_start_error'),
                        title: 'Couldn’t start the focus session',
                        message: friendlyError(startError),
                      ),
                      Gap.h12,
                      startCard,
                    ],
                  );
                },
              ),
            ],
          ),
          Positioned.fill(
            child: WDropCelebrationOverlay(
              play: _showW,
              // Rain W's for 3 seconds, and let each one fall through after spawning.
              particleCount: 90,
              emitDuration: const Duration(seconds: 3),
              fallDuration: const Duration(milliseconds: 1800),
              onSpawn: null,
              onCompleted: () {
                if (!mounted) return;
                setState(() => _showW = false);
              },
            ),
          ),
        ],
      ),
      children: const [],
    );
  }
}

class _ActiveSessionCard extends ConsumerStatefulWidget {
  const _ActiveSessionCard({
    required this.session,
    this.isEnding = false,
    this.error,
  });

  final FocusSession? session;
  final bool isEnding;
  final Object? error;

  @override
  ConsumerState<_ActiveSessionCard> createState() => _ActiveSessionCardState();
}

class _ActiveSessionCardState extends ConsumerState<_ActiveSessionCard> {
  String? _didScheduleReconcileForSessionId;

  /// The call pause (session id + start) whose auto-resume is scheduled.
  String? _didScheduleResumeForPause;

  @override
  void didUpdateWidget(covariant _ActiveSessionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextId = widget.session?.id;
    if (nextId == null) {
      _didScheduleReconcileForSessionId = null;
      return;
    }
    if (oldWidget.session?.id != nextId) {
      _didScheduleReconcileForSessionId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (session == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s16),
        child: Text(
          'No active session',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final now = ref.watch(nowTickerProvider).value ?? DateTime.now();
    // A call pause (crew v2 R16) freezes the countdown and moves the end.
    final paused = session.isPaused;
    final plannedEndAt = session.effectivePlannedEndAt(now);
    final remaining = plannedEndAt.difference(now);
    final mmss = _formatRemaining(remaining);
    final day = ref.watch(
      todayControllerProvider(
        DateFormat('yyyy-MM-dd').format(session.startedAt),
      ),
    );
    final tasks =
        day.tasks.where((t) => t.type == TodayTaskType.mustWin && !t.isDeleted);
    final task = tasks.where((t) => t.id == day.focusTaskId).firstOrNull ??
        tasks.where((t) => !t.completed).firstOrNull;

    final totalDuration = plannedEndAt.difference(session.startedAt);
    final elapsed = now.difference(session.startedAt);
    final progress = totalDuration.inSeconds > 0
        ? (elapsed.inSeconds / totalDuration.inSeconds).clamp(0.0, 1.0)
        : 0.0;

    final policies =
        ref.watch(focusPolicyListProvider).value ?? const <FocusPolicy>[];
    FocusPolicy? policy;
    for (final p in policies) {
      if (p.id == session.policyId) {
        policy = p;
        break;
      }
    }
    final friction = policy?.friction ?? FocusFrictionSettings.defaults;
    final effectiveFriction = session.friction ?? friction;
    final gate = ref.watch(dumbPhoneSessionGateControllerProvider).value;
    final requireSelfieToEndEarly = gate?.requireSelfieToEndEarly == true;
    final unlockConfig =
        ref.watch(activeSessionTaskUnlockControllerProvider).value;
    final unlockRequiredCount = unlockConfig?.requiredCount ?? 0;
    final unlockTaskIds = unlockConfig?.requiredTaskIds ?? const <String>[];
    final unlockYmd = unlockConfig?.ymd;

    int unlockDone = 0;
    int unlockMissing = 0;
    if (unlockRequiredCount > 0 && unlockYmd != null && unlockYmd.isNotEmpty) {
      final today = ref.watch(todayControllerProvider(unlockYmd));
      final byId = <String, TodayTask>{for (final t in today.tasks) t.id: t};
      for (final id in unlockTaskIds) {
        final t = byId[id];
        if (t == null) {
          unlockMissing++;
        } else if (t.completed) {
          unlockDone++;
        }
      }
    }
    final unlockSatisfied = unlockRequiredCount <= 0
        ? true
        : (unlockDone >= unlockRequiredCount &&
            unlockMissing == 0 &&
            unlockTaskIds.length == unlockRequiredCount);

    // Ensure we auto-complete once the timer elapses.
    // IMPORTANT: Do not modify providers during build; defer to after the frame.
    // A call pause ends on its own after FocusSession.maxPause.
    final pauseKey = '${session.id}:${session.pausedAt?.toIso8601String()}';
    if (paused &&
        session.pauseElapsed(now) >= FocusSession.maxPause &&
        _didScheduleResumeForPause != pauseKey) {
      _didScheduleResumeForPause = pauseKey;
      final activeController = ref.read(activeFocusSessionProvider.notifier);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        activeController.reconcileIfExpired();
      });
    }
    if (!paused &&
        remaining <= Duration.zero &&
        _didScheduleReconcileForSessionId != session.id) {
      _didScheduleReconcileForSessionId = session.id;
      final activeController = ref.read(activeFocusSessionProvider.notifier);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Avoid using `ref` in an async/post-frame callback; the widget might be disposed.
        activeController.reconcileIfExpired();
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        Row(
          children: [
            Icon(Icons.timer_outlined, size: 20, color: scheme.primary),
            Gap.w8,
            Expanded(
              child: Text(
                paused ? 'Session Paused' : 'Session Active',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        if (widget.isEnding) ...[
          Gap.h8,
          const LinearProgressIndicator(),
          Gap.h4,
          Text(
            'Ending session…',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (!widget.isEnding && widget.error != null) ...[
          Gap.h8,
          Text(
            friendlyError(widget.error!),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        Gap.h16,

        Center(
          child: SizedBox.square(
            dimension: 220,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    value: 1 - progress,
                    strokeWidth: 10,
                    strokeCap: StrokeCap.round,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: FittedBox(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          mmss,
                          style: theme.textTheme.displayMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        Text(
                          paused
                              ? 'Paused'
                              : 'of ${totalDuration.inMinutes} minutes',
                          key: const Key('focus_remaining_label'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Gap.h16,
        if (task != null)
          Center(
            child: Text(
              task.title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
          ),
        Center(child: Text('Ends at ${DateFormat.jm().format(plannedEndAt)}')),
        Gap.h16,
        Card(
          child: ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('Dumb Phone Mode'),
            subtitle: Text(
              'App restrictions are active${policy == null ? "" : " · ${policy.name}"}. Reminders are paused.',
            ),
          ),
        ),
        Gap.h16,
        if (unlockRequiredCount > 0 && unlockYmd != null) ...[
          _UnlockToEndEarlySection(
            ymd: unlockYmd,
            requiredCount: unlockRequiredCount,
            requiredTaskIds: unlockTaskIds,
            doneCount: unlockDone,
            missingCount: unlockMissing,
            onEdit: () async {
              final result = await TaskUnlockPickerSheet.show(
                context,
                ymd: unlockYmd,
                requiredCount: unlockRequiredCount,
                initialSelectedTaskIds: unlockTaskIds,
              );
              if (result == null) return;
              try {
                await ref
                    .read(activeSessionTaskUnlockControllerProvider.notifier)
                    .updateRequiredTaskIds(requiredTaskIds: result.taskIds);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(friendlyError(e))),
                );
              }
            },
            onGoToToday: () => context.go('/today?ymd=$unlockYmd'),
            onToggleTask: (taskId) async {
              final todayController =
                  ref.read(todayControllerProvider(unlockYmd).notifier);
              final beforeDay = ref.read(todayControllerProvider(unlockYmd));
              bool wasCompleted = false;
              for (final t in beforeDay.tasks) {
                if (t.id == taskId) {
                  wasCompleted = t.completed;
                  break;
                }
              }
              await todayController.toggleTaskCompleted(taskId);
              final afterDay = ref.read(todayControllerProvider(unlockYmd));
              bool isCompleted = false;
              for (final t in afterDay.tasks) {
                if (t.id == taskId) {
                  isCompleted = t.completed;
                  break;
                }
              }
              if (!wasCompleted && isCompleted) {
                // Task completed
              }
            },
          ),
          Gap.h16,
        ],
        if (!endsAsCompleted(session, now)) ...[
          const Text(
            'Ending early with your Crew may require a clown photo and send an alert.',
          ),
          Gap.h12,
        ],
        HoldToConfirmButton(
          holdDuration:
              Duration(seconds: effectiveFriction.holdToUnlockSeconds),
          label: requireSelfieToEndEarly
              ? 'Hold, then photo check to end'
              : unlockSatisfied
                  ? 'End session early'
                  : 'Complete tasks to end early',
          icon: Icons.stop_circle,
          enabled: !widget.isEnding && unlockSatisfied,
          busyLabel: 'Ending…',
          onConfirmed: () async {
            // Capture the controller before any await; `ref` can't be used after dispose.
            final gateController =
                ref.read(dumbPhoneSessionGateControllerProvider.notifier);

            final activeController =
                ref.read(activeFocusSessionProvider.notifier);

            // F15: with less than 60 s left the session is done. End it
            // as completed: no talk-down, no photo check, no alert.
            if (endsAsCompleted(session, DateTime.now())) {
              await activeController.endSession(
                reason: FocusSessionEndReason.completed,
              );
              return;
            }

            // Crew v2 (R8, R17): the crew gets a chance to talk the user
            // down first. With no crew (or offline) this goes straight on.
            List<Profile>? crew;
            try {
              crew = await activeCrewProfiles(ref, session.id)
                  .timeout(const Duration(seconds: 5));
            } catch (_) {
              crew = null;
            }
            if (!context.mounted) return;
            final crewGate = await runCrewEndGate(
              context,
              ref,
              session,
              crew: crew,
              crewLoaded: true,
            );
            if (crewGate != CrewEndGate.proceed) return;

            // Apply the configured "unlock delay" as a baseline.
            // (Android also enforces this delay on the native blocking screen.)
            if (effectiveFriction.unlockDelaySeconds > 0) {
              if (!context.mounted) return;
              final completed = await ShameDelaySheet.show(
                context,
                delaySeconds: effectiveFriction.unlockDelaySeconds,
              );
              if (!completed) return;
            }

            Future<bool> ensureSelfieValidated(BuildContext ctx) async {
              if (!requireSelfieToEndEarly) return true;
              if (kIsWeb) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Photo check is not supported on web.'),
                    ),
                  );
                }
                return false;
              }
              // Round the minutes that are left up, so 30 s shows as 1 min.
              final left =
                  session.plannedEndAt.difference(DateTime.now()).inSeconds;
              return await ClownCamGateSheet.show(
                ctx,
                sessionId: session.id,
                minutesLeft: left > 0 ? (left / 60).ceil() : null,
              );
            }

            if (!context.mounted) return;
            await gateController.endSession(
              context: context,
              reason: FocusSessionEndReason.userEarlyExit,
              ensureSelfieValidated: ensureSelfieValidated,
            );

            if (!context.mounted) return;
            final stillActive =
                ref.read(activeFocusSessionProvider).value?.isActive == true;
            // F24: say what happened.
            if (!stillActive) {
              await showSessionEndedSheet(
                context,
                kind: crew != null
                    ? SessionEndedKind.earlyWithCrew
                    : SessionEndedKind.solo,
                crew: crew ?? const [],
              );
            }
          },
        ),
        Gap.h8,
        Text(
          requireSelfieToEndEarly
              ? 'Hold ${effectiveFriction.holdToUnlockSeconds}s → wait ${effectiveFriction.unlockDelaySeconds}s → photo check'
              : unlockRequiredCount > 0
                  ? 'Complete tasks → hold ${effectiveFriction.holdToUnlockSeconds}s → wait ${effectiveFriction.unlockDelaySeconds}s'
                  : 'Hold ${effectiveFriction.holdToUnlockSeconds}s → wait ${effectiveFriction.unlockDelaySeconds}s',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        CrewSessionTools(
          session: session,
          now: now,
          enabled: !widget.isEnding,
        ),
      ],
    );
  }

  static String _formatRemaining(Duration d) {
    if (d.isNegative) return '0:00';
    final m = d.inMinutes;
    final s = d.inSeconds - (m * 60);
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _StartSessionCard extends ConsumerStatefulWidget {
  const _StartSessionCard({
    required this.policies,
  });

  final List<FocusPolicy> policies;

  @override
  ConsumerState<_StartSessionCard> createState() => _StartSessionCardState();
}

class _StartSessionCardState extends ConsumerState<_StartSessionCard> {
  String? _policyId;
  double _minutes = 25;
  _StartSessionMode _mode = _StartSessionMode.duration;
  TimeOfDay? _endTime;
  _SessionPreset _preset = _SessionPreset.two;

  @override
  void initState() {
    super.initState();
    _policyId = widget.policies.isEmpty ? null : widget.policies.first.id;
  }

  DateTime? _endAtForToday({required DateTime now}) {
    final t = _endTime;
    if (t == null) return null;
    return DateTime(now.year, now.month, now.day, t.hour, t.minute);
  }

  @override
  Widget build(BuildContext context) {
    final policies = widget.policies;
    final startState = ref.watch(activeFocusSessionProvider);
    final gateAsync = ref.watch(dumbPhoneSessionGateControllerProvider);
    final gate = gateAsync.value;
    final requireSelfieToEndEarly = gate?.requireSelfieToEndEarly == true;
    final sessionActive = gate?.sessionActive == true;
    final now = DateTime.now();
    final sessionDay = DateFormat('yyyy-MM-dd').format(now);
    final plan = ref.watch(todayControllerProvider(sessionDay));
    final choices = plan.tasks
        .where(
          (t) =>
              !t.isDeleted && t.type == TodayTaskType.mustWin && !t.completed,
        )
        .toList();
    final endAt = _endAtForToday(now: now);
    final endAtIsValid = endAt != null && endAt.isAfter(now);
    final endAtDurationMinutes = endAt?.difference(now).inMinutes;
    final missingPolicySelection = policies.isEmpty || _policyId == null;
    final startDisabled = startState.isLoading ||
        (!missingPolicySelection &&
            _mode == _StartSessionMode.endAt &&
            (!endAtIsValid));
    FocusPolicy? selected;
    if (_policyId != null) {
      for (final p in policies) {
        if (p.id == _policyId) {
          selected = p;
          break;
        }
      }
    }

    final presetFriction = _SessionPreset.frictionFor(_preset);
    final requiredUnlockCount = _SessionPreset.requiredUnlockTaskCount(_preset);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    // With no policy, the session options have no effect. Show one clear
    // action that opens the new-policy editor directly.
    if (policies.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Start a session',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          Gap.h8,
          Text(
            'You set the rules once, then the session can start. '
            '${FocusBlockCopy.whatIsBlocked}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          Gap.h16,
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => createAndOpenFocusPolicy(
                context,
                ref,
                fromDashboard: true,
              ),
              icon: const Icon(Icons.add, size: 18),
              label: const Text(kStartFocusSessionLabel),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Start a session',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Gap.h12,
        if (choices.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Must-Win'),
            value: choices
                    .where((t) => t.id == plan.focusTaskId)
                    .firstOrNull
                    ?.id ??
                choices.first.id,
            items: [
              for (final t in choices)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) => ref
                .read(todayControllerProvider(sessionDay).notifier)
                .setFocusTaskId(id),
          ),
          Gap.h12,
        ],
        if (policies.isEmpty)
          Text(
            'Tap $kStartFocusSessionLabel to get started',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          )
        else
          DropdownButtonFormField<String>(
            value: _policyId,
            items: [
              for (final p in policies)
                DropdownMenuItem(
                  value: p.id,
                  child: Text(p.name),
                ),
            ],
            onChanged: (v) => setState(() => _policyId = v),
            decoration: const InputDecoration(labelText: 'Policy'),
          ),
        Gap.h16,
        FitSegments(
          child: SegmentedButton<_StartSessionMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: _StartSessionMode.duration,
                label: Text('Duration'),
              ),
              ButtonSegment(
                value: _StartSessionMode.endAt,
                label: Text('End at'),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (set) {
              if (set.isEmpty) return;
              setState(() => _mode = set.first);
            },
          ),
        ),
        Gap.h12,
        if (_mode == _StartSessionMode.duration) ...[
          Text(
            '${_minutes.toInt()} minutes',
            style: theme.textTheme.bodyMedium,
          ),
          Slider(
            value: _minutes,
            min: 5,
            max: 180,
            divisions: 35,
            label: '${_minutes.toInt()} min',
            onChanged: (v) => setState(() => _minutes = v),
          ),
        ] else ...[
          OutlinedButton.icon(
            onPressed: startState.isLoading
                ? null
                : () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: _endTime ??
                          TimeOfDay.fromDateTime(
                            now.add(const Duration(minutes: 60)),
                          ),
                    );
                    if (picked == null) return;
                    if (!mounted) return;
                    setState(() => _endTime = picked);
                  },
            icon: const Icon(Icons.schedule, size: 18),
            label: Text(
              _endTime == null
                  ? 'Pick end time'
                  : 'End at ${_endTime!.format(context)}',
            ),
          ),
          if (_endTime != null && !endAtIsValid) ...[
            Gap.h8,
            Text(
              'End time must be in the future',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (_endTime != null &&
              endAtIsValid &&
              endAtDurationMinutes != null) ...[
            Gap.h8,
            Text(
              'Duration: $endAtDurationMinutes min',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
        Gap.h16,
        Text(
          'Tasks to complete before ending early',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
        Gap.h8,
        FitSegments(
          child: SegmentedButton<_SessionPreset>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _SessionPreset.zero, label: Text('0')),
              ButtonSegment(value: _SessionPreset.one, label: Text('1')),
              ButtonSegment(value: _SessionPreset.two, label: Text('2')),
              ButtonSegment(value: _SessionPreset.three, label: Text('3')),
            ],
            selected: {_preset},
            onSelectionChanged: (set) {
              if (set.isEmpty) return;
              setState(() => _preset = set.first);
            },
          ),
        ),
        if (requiredUnlockCount > 0) ...[
          Gap.h4,
          Text(
            'Complete $requiredUnlockCount task${requiredUnlockCount == 1 ? '' : 's'} to unlock early exit',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        // R13: the main button below says "Start solo" or "Start with crew",
        // so the crew row needs no second start button.
        const CrewRow(),
        Gap.h8,
        // This setting was in Settings before. It writes the same stored
        // value as before. (Today shows this session itself, so there is
        // no separate 25-minute timer to start any more.)
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Photo check to end early'),
          subtitle: Text(
            kIsWeb
                ? 'Not supported on web'
                : sessionActive
                    ? 'You can change this after the session'
                    : gate?.requireSelfieExplicit == null
                        ? 'Take a clown photo before you can quit. '
                            'On by default when you focus with a crew.'
                        : 'Take a clown photo before you can quit',
          ),
          value: !kIsWeb && requireSelfieToEndEarly,
          onChanged: (kIsWeb || sessionActive || gateAsync.isLoading)
              ? null
              : (v) => ref
                  .read(dumbPhoneSessionGateControllerProvider.notifier)
                  .setRequireSelfieToEndEarly(context, v),
        ),
        Gap.h8,
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: startDisabled
                    ? null
                    : policies.isEmpty || _policyId == null
                        ? () => createAndOpenFocusPolicy(
                              context,
                              ref,
                              fromDashboard: true,
                            )
                        : () => _start(
                              selected: selected,
                              presetFriction: presetFriction,
                              requiredUnlockCount: requiredUnlockCount,
                            ),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(
                  policies.isEmpty
                      ? kStartFocusSessionLabel
                      : _startLabel(
                          hasSocial:
                              ref.watch(socialRepositoryProvider) != null,
                          crewIds: ref
                              .watch(effectiveCrewProvider)
                              .value
                              ?.choice
                              .memberIds,
                        ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// The label of the start button (R13). Without social (demo mode) or
  /// while the crew loads, it stays "Start session".
  static String _startLabel({
    required bool hasSocial,
    required List<String>? crewIds,
  }) {
    if (!hasSocial || crewIds == null) return 'Start session';
    return crewIds.isEmpty ? 'Start solo' : 'Start with crew';
  }

  /// Starts the session. With [solo], the session has no crew (R13).
  Future<void> _start({
    required FocusPolicy? selected,
    required FocusFrictionSettings presetFriction,
    required int requiredUnlockCount,
    bool solo = false,
  }) async {
    final now = DateTime.now();
    final policy = selected;
    if (policy == null) return;
    // R3: the photo check default follows the crew. "Start solo" has none.
    final gate = ref.read(dumbPhoneSessionGateControllerProvider).value;
    final requireSelfieToEndEarly = gate == null
        ? false
        : effectiveRequireSelfie(
            explicit: gate.requireSelfieExplicit,
            hasCrew: !solo && gate.hasCrew,
          );
    final ymd = DateFormat('yyyy-MM-dd').format(now);

    final computedEndsAt = _mode == _StartSessionMode.duration
        ? now.add(Duration(minutes: _minutes.toInt()))
        : _endAtForToday(now: now)!;
    final computedDuration = _mode == _StartSessionMode.duration
        ? Duration(minutes: _minutes.toInt())
        : computedEndsAt.difference(now);

    final ok = await _confirmStart(
      context: context,
      policy: policy,
      endsAt: computedEndsAt,
      duration: computedDuration,
      friction: presetFriction,
      requiredUnlockTaskCount: requiredUnlockCount,
      requireSelfieToEndEarly: requireSelfieToEndEarly,
    );
    if (!ok) return;
    if (!mounted) return;

    List<String> unlockTaskIds = const [];
    if (requiredUnlockCount > 0) {
      final picked = await TaskUnlockPickerSheet.show(
        context,
        ymd: ymd,
        requiredCount: requiredUnlockCount,
        initialSelectedTaskIds: const [],
      );
      if (picked == null) return;
      unlockTaskIds = picked.taskIds;
    }

    final gateController = ref.read(
      dumbPhoneSessionGateControllerProvider.notifier,
    );

    if (!mounted) return;
    final started = await gateController.startSession(
      context: context,
      policyId: policy.id,
      duration: _mode == _StartSessionMode.duration
          ? Duration(minutes: _minutes.toInt())
          : null,
      endsAt: _mode == _StartSessionMode.endAt ? computedEndsAt : null,
      frictionOverride: presetFriction,
    );
    if (!started) {
      final error = ref.read(focusStartErrorProvider);
      if (error is NoBlockedAppsSelectedException && mounted) {
        await showChooseBlockedAppsDialog(context, ref);
      }
      return;
    }
    if (!mounted) return;

    final session = ref.read(activeFocusSessionProvider).value;
    if (session != null && session.isActive) {
      final unlockController = ref.read(
        activeSessionTaskUnlockControllerProvider.notifier,
      );
      if (requiredUnlockCount > 0) {
        if (!mounted) return;
        await unlockController.safeSetForActiveSession(
          context: context,
          session: session,
          ymd: ymd,
          requiredCount: requiredUnlockCount,
          requiredTaskIds: unlockTaskIds,
        );
      } else {
        await unlockController.clear();
      }
    }

    if (!mounted) return;
    await ref
        .read(todayControllerProvider(ymd).notifier)
        .enableFocusModeAndSelectDefaultTask();
    if (!mounted) return;
    // The active session replaces the setup form here.
  }

  static Future<bool> _confirmStart({
    required BuildContext context,
    required FocusPolicy policy,
    required DateTime endsAt,
    required Duration duration,
    required FocusFrictionSettings friction,
    required int requiredUnlockTaskCount,
    required bool requireSelfieToEndEarly,
  }) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Start Focus?'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Policy: ${policy.name}'),
                  Text(
                    '${duration.inMinutes} minutes, ends at ${DateFormat.jm().format(endsAt)}',
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '${FocusBlockCopy.whatIsBlocked} The block stays on until '
                    'the session ends.',
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'To end early',
                    style: Theme.of(ctx).textTheme.titleSmall,
                  ),
                  Gap.h4,
                  Text(
                    'Hold to end session early (${friction.holdToUnlockSeconds}s hold, then ${friction.unlockDelaySeconds}s delay).',
                  ),
                  if (requiredUnlockTaskCount > 0) ...[
                    Gap.h4,
                    Text(
                      'You must complete $requiredUnlockTaskCount selected task${requiredUnlockTaskCount > 1 ? "s" : ""} first.',
                    ),
                  ],
                  if (requireSelfieToEndEarly) ...[
                    Gap.h4,
                    const Text(
                      'A photo check is required to end early.',
                    ),
                  ],
                  Gap.h16,
                  Text(
                    'Good luck.',
                    style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: Theme.of(ctx).colorScheme.primary,
                        ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Start'),
              ),
            ],
          ),
        ) ??
        false;
    return ok;
  }
}

class RemoteStartOnIPhoneCard extends ConsumerStatefulWidget {
  const RemoteStartOnIPhoneCard({super.key});

  @override
  ConsumerState<RemoteStartOnIPhoneCard> createState() =>
      _RemoteStartOnIPhoneCardState();
}

class _RemoteStartOnIPhoneCardState
    extends ConsumerState<RemoteStartOnIPhoneCard> {
  int _minutes = 25;
  String? _policyId;
  bool _sending = false;
  int? _iosDeviceCount;
  Object? _loadError;

  String? _lastCommandId;
  String? _lastCommandStatus; // pending|processing|completed|failed|expired
  DateTime? _lastCommandCreatedAt;
  Timer? _commandPollTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevices());
  }

  @override
  void dispose() {
    _commandPollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    final client = ref.read(supabaseProvider).client;
    final auth = ref.read(authStateProvider).value;
    if (client == null || auth == null || !auth.isSignedIn || auth.isDemo) {
      if (!mounted) return;
      setState(() {
        _iosDeviceCount = null;
        _loadError = null;
      });
      return;
    }

    try {
      final rows = await client
          .from('user_devices')
          .select('id')
          .eq('platform', 'ios')
          .eq('push_provider', 'apns');
      if (!mounted) return;
      setState(() {
        _iosDeviceCount = (rows as List).length;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _iosDeviceCount = null;
        _loadError = e;
      });
    }
  }

  String? _requireUserId(SupabaseClient client) {
    final uid = client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) return null;
    return uid;
  }

  Future<void> _sendCommand({required String command}) async {
    final client = ref.read(supabaseProvider).client;
    final auth = ref.read(authStateProvider).value;
    if (client == null || auth == null || !auth.isSignedIn || auth.isDemo) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              command == 'stop'
                  ? 'Sign in to stop Focus on your iPhone.'
                  : 'Sign in to start Focus on your iPhone.',
            ),
          ),
        );
      }
      return;
    }

    final uid = _requireUserId(client);
    if (uid == null) return;

    setState(() => _sending = true);
    try {
      final insertPayload = <String, Object?>{
        'user_id': uid,
        'command': command,
        'source_platform': 'macos',
        'target_platform': 'ios',
      };

      // The crew of the session: the crew row choice, or solo. Null keeps
      // the iPhone's last crew (no social account, or still loading).
      CrewChoice? crew;
      if (command == 'start') {
        insertPayload['duration_minutes'] = _minutes;
        crew = ref.read(effectiveCrewProvider).value?.choice;
        if (ref.read(socialRepositoryProvider) != null && crew != null) {
          insertPayload['crew'] = crewChoiceToWire(crew);
        }
      }

      final effectivePolicyId = _policyId?.trim();
      if (effectivePolicyId != null && effectivePolicyId.isNotEmpty) {
        insertPayload['policy_id'] = effectivePolicyId;
      }

      final inserted = await client
          .from('remote_focus_commands')
          .insert(insertPayload)
          .select('id, status, command, error_message, created_at')
          .single();

      if (crew != null && insertPayload.containsKey('crew')) {
        // Keep the crew for next time, as a local start does.
        await ref.read(crewPreferencesProvider).save(crew);
        ref.read(pendingCrewChoiceProvider.notifier).state = null;
      }

      final id = (inserted['id'] as String?)?.trim();
      final status = (inserted['status'] as String?)?.trim();
      final createdAtRaw = inserted['created_at'] as String?;

      if (mounted) {
        setState(() {
          _lastCommandId = id;
          _lastCommandStatus = status;
          _lastCommandCreatedAt = createdAtRaw != null
              ? DateTime.tryParse(createdAtRaw)?.toLocal()
              : null;
        });
      }

      if (id != null && id.isNotEmpty) {
        _startPollingCommandStatus(id);
      }

      await _loadDevices();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              command == 'stop'
                  ? 'Sent “Stop Focus” to iPhone (waiting for device)…'
                  : 'Sent “Start Focus” to iPhone (waiting for device)…',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendStartCommand() async {
    await _sendCommand(command: 'start');
  }

  void _startPollingCommandStatus(String id) {
    _commandPollTimer?.cancel();
    // Poll fairly frequently so the macOS UI feels responsive after sending,
    // but stop automatically once the command is done.
    _commandPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollCommandStatusOnce(id));
    });
    // Also run once immediately.
    unawaited(_pollCommandStatusOnce(id));
  }

  Future<void> _pollCommandStatusOnce(String id) async {
    if (!mounted) return;
    final client = ref.read(supabaseProvider).client;
    final auth = ref.read(authStateProvider).value;
    if (client == null || auth == null || !auth.isSignedIn || auth.isDemo) {
      _commandPollTimer?.cancel();
      return;
    }

    try {
      final row = await client
          .from('remote_focus_commands')
          .select('status, command, error_message, created_at')
          .eq('id', id)
          .maybeSingle();
      if (row == null || !mounted) return;

      final nextStatus = (row['status'] as String?)?.trim();
      final nextCommand = (row['command'] as String?)?.trim();
      final createdAtRaw = row['created_at'] as String?;
      final nextCreatedAt = createdAtRaw != null
          ? DateTime.tryParse(createdAtRaw)?.toLocal()
          : null;

      final prevStatus = _lastCommandStatus;
      setState(() {
        _lastCommandId = id;
        _lastCommandStatus = nextStatus;
        _lastCommandCreatedAt = nextCreatedAt;
      });

      final done = nextStatus == 'completed' ||
          nextStatus == 'failed' ||
          nextStatus == 'expired';
      if (done) {
        _commandPollTimer?.cancel();

        // Only notify on terminal transitions to avoid snackbar spam.
        if (prevStatus != nextStatus && mounted) {
          final msg = switch (nextStatus) {
            'completed' => nextCommand == 'stop'
                ? 'iPhone stopped Focus.'
                : 'iPhone started Focus.',
            'failed' => _failureText(row['error_message']),
            'expired' => 'The iPhone did not answer in time. Try again.',
            _ => null,
          };
          if (msg != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(msg)),
            );
          }
        }
      }
    } catch (_) {
      // Ignore polling errors; keep polling for a bit.
    }
  }

  static String _failureText(Object? error) {
    final text = error is String ? error.trim() : '';
    if (text.isEmpty) return 'The iPhone could not run the request.';
    return 'The iPhone could not run the request: $text';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final policies = ref.watch(focusPolicyListProvider);
    final policyItems = policies.value ?? const <FocusPolicy>[];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Start on iPhone',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Gap.h8,
            Text(
              'Sends a silent push to your iPhone so it can start Focus.\n'
              'Your iPhone must have completed Focus onboarding at least once.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            Gap.h12,
            Row(
              children: [
                SizedBox(
                  width: 140,
                  child: DropdownButtonFormField<int>(
                    value: _minutes,
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 min')),
                      DropdownMenuItem(value: 25, child: Text('25 min')),
                      DropdownMenuItem(value: 45, child: Text('45 min')),
                      DropdownMenuItem(value: 60, child: Text('60 min')),
                    ],
                    onChanged: _sending
                        ? null
                        : (v) => setState(() => _minutes = v ?? 25),
                    decoration: const InputDecoration(labelText: 'Duration'),
                  ),
                ),
                Gap.w12,
                FilledButton.icon(
                  onPressed: _sending ? null : _sendStartCommand,
                  icon: const Icon(Icons.send),
                  label: Text(_sending ? 'Sending…' : 'Start on iPhone'),
                ),
              ],
            ),
            // The crew for the iPhone session (the same choice as a local
            // start). The start button sends it.
            const CrewRow(),
            Gap.h8,
            DropdownButtonFormField<String?>(
              value: _policyId,
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Auto (use iPhone default)'),
                ),
                ...policyItems.map(
                  (p) => DropdownMenuItem<String?>(
                    value: p.id,
                    child: Text(p.name),
                  ),
                ),
              ],
              onChanged: _sending
                  ? null
                  : (v) => setState(() {
                        _policyId = v;
                      }),
              decoration: const InputDecoration(
                labelText: 'Policy (optional)',
                helperText: 'Settings are saved on this device only.',
              ),
            ),
            Gap.h8,
            if (_lastCommandId != null && _lastCommandId!.isNotEmpty)
              Text(
                [
                  if (_lastCommandCreatedAt != null)
                    'Last sent ${DateFormat.jm().format(_lastCommandCreatedAt!)}'
                  else
                    'Last sent',
                  if (_commandStatusLabel(_lastCommandStatus) != null)
                    _commandStatusLabel(_lastCommandStatus)!,
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            if (_loadError != null)
              Text(
                'Could not check your devices. Try again.',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              )
            else if (_iosDeviceCount != null)
              Text(
                _iosDeviceCount == 0
                    ? 'No iPhone found. Open Win the Year on your iPhone once.'
                    : _iosDeviceCount == 1
                        ? '1 iPhone connected'
                        : '$_iosDeviceCount iPhones connected',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _StartSessionMode {
  duration,
  endAt,
}

enum _SessionPreset {
  zero,
  one,
  two,
  three;

  static FocusFrictionSettings frictionFor(_SessionPreset preset) {
    // Use normal friction settings for all presets, with task count being the differentiator.
    return FocusFrictionSettings.defaults;
  }

  static int requiredUnlockTaskCount(_SessionPreset preset) {
    return switch (preset) {
      _SessionPreset.zero => 0,
      _SessionPreset.one => 1,
      _SessionPreset.two => 2,
      _SessionPreset.three => 3,
    };
  }
}

class _UnlockToEndEarlySection extends ConsumerWidget {
  const _UnlockToEndEarlySection({
    required this.ymd,
    required this.requiredCount,
    required this.requiredTaskIds,
    required this.doneCount,
    required this.missingCount,
    required this.onEdit,
    required this.onGoToToday,
    required this.onToggleTask,
  });

  final String ymd;
  final int requiredCount;
  final List<String> requiredTaskIds;
  final int doneCount;
  final int missingCount;
  final VoidCallback onEdit;
  final VoidCallback onGoToToday;
  final Future<void> Function(String taskId) onToggleTask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = ref.watch(todayControllerProvider(ymd));
    final byId = <String, TodayTask>{for (final t in today.tasks) t.id: t};

    final remaining = (requiredCount - doneCount).clamp(0, requiredCount);
    final blocked = remaining > 0 ||
        missingCount > 0 ||
        requiredTaskIds.length != requiredCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Gap.h8,
        Row(
          children: [
            Expanded(
              child: Text(
                'Tasks to unlock ($doneCount/$requiredCount)',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: onEdit,
              child: const Text('Edit'),
            ),
          ],
        ),
        if (missingCount > 0) ...[
          Gap.h4,
          Text(
            '$missingCount task${missingCount == 1 ? '' : 's'} missing',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        Gap.h8,
        for (final id in requiredTaskIds)
          Builder(
            builder: (context) {
              final t = byId[id];
              if (t == null) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 20, color: scheme.error),
                      Gap.w8,
                      Text(
                        'Missing task',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                        ),
                      ),
                    ],
                  ),
                );
              }
              return InkWell(
                onTap: () => onToggleTask(t.id),
                borderRadius: BorderRadius.circular(kRadiusSmall),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpace.s8,
                    horizontal: AppSpace.s4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        t.completed
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: t.completed
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      Gap.w8,
                      Expanded(
                        child: Text(
                          t.title,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            decoration:
                                t.completed ? TextDecoration.lineThrough : null,
                            color: t.completed ? scheme.onSurfaceVariant : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        if (blocked) ...[
          Gap.h12,
          FilledButton(
            onPressed: onGoToToday,
            child: const Text('Go to Today'),
          ),
        ],
      ],
    );
  }
}

/// Returns a short label for the status of a remote command, or null when
/// the status has no label.
String? _commandStatusLabel(String? status) {
  return switch (status) {
    'pending' => 'Waiting',
    'completed' => 'Done',
    'failed' => 'Failed',
    'expired' => 'Expired',
    _ => null,
  };
}
