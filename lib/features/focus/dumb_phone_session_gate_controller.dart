import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_providers.dart' show socialRepositoryProvider;
import '../../domain/focus/focus_friction.dart';
import '../../domain/focus/focus_session.dart';
import '../social/crew_preferences.dart';
import 'focus_session_controller.dart';
import 'task_unlock/active_session_task_unlock_controller.dart';
import '../today/today_controller.dart';

@immutable
class DumbPhoneSessionGateState {
  const DumbPhoneSessionGateState({
    required this.sessionActive,
    required this.sessionStartedAt,
    required this.requireSelfieToEndEarly,
    this.requireSelfieExplicit,
    this.hasCrew = false,
  });

  final bool sessionActive;
  final DateTime? sessionStartedAt;

  /// The effective "photo check" value: when ON, ending a session early
  /// requires taking a selfie (camera capture + explicit confirmation).
  /// Normal timer completion still ends automatically.
  ///
  /// R3: with no explicit choice it is ON for a session with a crew and OFF
  /// for a solo session.
  final bool requireSelfieToEndEarly;

  /// The value the user set, or null if the user never set it.
  final bool? requireSelfieExplicit;

  /// True if the next (or the active) session has a crew.
  final bool hasCrew;

  DumbPhoneSessionGateState copyWith({
    bool? sessionActive,
    Object? sessionStartedAt = _unset,
    bool? requireSelfieToEndEarly,
    bool? requireSelfieExplicit,
    bool? hasCrew,
  }) {
    return DumbPhoneSessionGateState(
      sessionActive: sessionActive ?? this.sessionActive,
      sessionStartedAt: (sessionStartedAt == _unset)
          ? this.sessionStartedAt
          : sessionStartedAt as DateTime?,
      requireSelfieToEndEarly:
          requireSelfieToEndEarly ?? this.requireSelfieToEndEarly,
      requireSelfieExplicit:
          requireSelfieExplicit ?? this.requireSelfieExplicit,
      hasCrew: hasCrew ?? this.hasCrew,
    );
  }
}

/// R3: an explicit choice wins; else the photo check is on with a crew.
bool effectiveRequireSelfie({required bool? explicit, required bool hasCrew}) =>
    explicit ?? hasCrew;

const Object _unset = Object();

final dumbPhoneSessionGateControllerProvider = AsyncNotifierProvider<
    DumbPhoneSessionGateController, DumbPhoneSessionGateState>(
  DumbPhoneSessionGateController.new,
);

class DumbPhoneSessionGateController
    extends AsyncNotifier<DumbPhoneSessionGateState> {
  static const _kRequireSelfieToEndEarly =
      'settings_dumb_phone_require_selfie_to_end_early_v1';

  @override
  Future<DumbPhoneSessionGateState> build() async {
    final prefs = ref.watch(sharedPreferencesProvider);

    final session = ref.watch(activeFocusSessionProvider).valueOrNull;

    final explicit = prefs.getBool(_kRequireSelfieToEndEarly);
    final hasCrew = await _hasCrew();

    return DumbPhoneSessionGateState(
      sessionActive: session?.isActive == true,
      sessionStartedAt: session?.startedAt,
      requireSelfieToEndEarly:
          effectiveRequireSelfie(explicit: explicit, hasCrew: hasCrew),
      requireSelfieExplicit: explicit,
      hasCrew: hasCrew,
    );
  }

  /// True if the next session (the picked crew, or the last saved crew) has
  /// crew members. At start the crew session service saves the picked crew,
  /// so during a session this is the crew of the active session.
  /// Demo mode (no social repository) is always solo. It never throws.
  Future<bool> _hasCrew() async {
    try {
      if (ref.watch(socialRepositoryProvider) == null) return false;
      final pending = ref.watch(pendingCrewChoiceProvider);
      if (pending != null) return pending.memberIds.isNotEmpty;
      final saved = await ref.watch(crewPreferencesProvider).load();
      return saved.memberIds.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> setRequireSelfieToEndEarly(
    BuildContext context,
    bool enabled,
  ) async {
    if (kIsWeb && enabled) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Photo check is not supported on web.'),
          ),
        );
      }
      return;
    }

    final prefs = ref.read(sharedPreferencesProvider);
    final current = state.valueOrNull;
    final sessionActive = current?.sessionActive == true;

    if (sessionActive) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('You can change this after the current session ends.'),
          ),
        );
      }
      return;
    }

    await prefs.setBool(_kRequireSelfieToEndEarly, enabled);
    if (current != null) {
      state = AsyncData(
        current.copyWith(
          requireSelfieToEndEarly: enabled,
          requireSelfieExplicit: enabled,
        ),
      );
    } else {
      ref.invalidateSelf();
    }
  }

  Future<bool> startSession({
    required BuildContext context,
    required String policyId,
    Duration? duration,
    DateTime? endsAt,
    FocusFrictionSettings? frictionOverride,
  }) async {
    return await ref.read(activeFocusSessionProvider.notifier).startSession(
          policyId: policyId,
          duration: duration,
          endsAt: endsAt,
          frictionOverride: frictionOverride,
        );
  }

  Future<void> endSession({
    required BuildContext context,
    required FocusSessionEndReason reason,
    required Future<bool> Function(BuildContext context) ensureSelfieValidated,
  }) async {
    if (reason == FocusSessionEndReason.userEarlyExit) {
      final ok = await _ensureUnlockTasksSatisfied(context);
      if (!ok) return;
    }
    final current = state.valueOrNull;
    if (current?.requireSelfieToEndEarly == true &&
        reason == FocusSessionEndReason.userEarlyExit) {
      if (!context.mounted) return;
      final ok = await ensureSelfieValidated(context);
      if (!ok) return;
    }
    await ref
        .read(activeFocusSessionProvider.notifier)
        .endSession(reason: reason);
  }

  Future<bool> _ensureUnlockTasksSatisfied(BuildContext context) async {
    final config =
        ref.read(activeSessionTaskUnlockControllerProvider).valueOrNull;
    final requiredCount = config?.requiredCount ?? 0;
    final ymd = config?.ymd;
    if (requiredCount <= 0 || ymd == null || ymd.isEmpty) return true;

    final today = ref.read(todayControllerProvider(ymd));
    final byId = {for (final t in today.tasks) t.id: t};
    int done = 0;
    int missing = 0;
    for (final id in config!.requiredTaskIds) {
      final t = byId[id];
      if (t == null) {
        missing++;
      } else if (t.completed) {
        done++;
      }
    }

    final satisfied = done >= requiredCount &&
        missing == 0 &&
        config.requiredTaskIds.length == requiredCount;
    if (satisfied) return true;

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            missing > 0
                ? 'You have $missing missing unlock task(s). Edit your unlock tasks first.'
                : 'Complete unlock tasks to end early ($done/$requiredCount).',
          ),
          action: SnackBarAction(
            label: 'Today',
            onPressed: () => GoRouter.of(context).go('/today?ymd=$ymd'),
          ),
        ),
      );
    }
    return false;
  }
}
