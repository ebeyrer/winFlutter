import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/focus/focus_policy_repository.dart';
import '../../data/focus/focus_session_repository.dart';
import '../../domain/focus/focus_friction.dart';
import '../../domain/focus/focus_session.dart';
import '../../domain/tasks/task.dart';
import '../../platform/notifications/notification_service.dart';
import '../../platform/restriction_engine/restriction_engine.dart';
import 'focus_providers.dart';
import '../today/today_controller.dart';
import '../../utils/ymd_utils.dart';
import '../social/crew_session_service.dart';

/// The error of the last failed start, or null.
///
/// A failed start is not a load failure. The active session stays null, so
/// the dashboard still shows the start card, with this error above it.
final focusStartErrorProvider = StateProvider<Object?>((ref) => null);

final activeFocusSessionProvider =
    AsyncNotifierProvider<ActiveFocusSessionController, FocusSession?>(
  ActiveFocusSessionController.new,
);

final focusSessionHistoryProvider =
    AsyncNotifierProvider<FocusSessionHistoryController, List<FocusSession>>(
  FocusSessionHistoryController.new,
);

class ActiveFocusSessionController extends AsyncNotifier<FocusSession?> {
  FocusSessionRepository get _sessions =>
      ref.read(focusSessionRepositoryProvider);
  FocusPolicyRepository get _policies =>
      ref.read(focusPolicyRepositoryProvider);
  RestrictionEngine get _engine => ref.read(restrictionEngineProvider);

  String? _topTaskTitleForShield() {
    try {
      final ymd = formatYmd(DateTime.now());
      final today = ref.read(todayControllerProvider(ymd));

      final focusId = (today.focusTaskId ?? '').trim();
      if (focusId.isNotEmpty) {
        for (final t in today.tasks) {
          if (t.id == focusId && !t.isDeleted && !t.completed) {
            return t.title;
          }
        }
      }

      // Prefer the next incomplete Must-Win.
      for (final t in today.tasks) {
        if (t.type == TaskType.mustWin && !t.isDeleted && !t.completed) {
          return t.title;
        }
      }

      // Fallback: any incomplete task.
      for (final t in today.tasks) {
        if (!t.isDeleted && !t.completed) return t.title;
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<FocusSession?> build() async {
    final active = await _sessions.getActiveSession();
    return active;
  }

  Future<void> reconcileIfExpired() async {
    final active = state.valueOrNull;
    if (active == null || !active.isActive) return;
    if (DateTime.now().isBefore(active.plannedEndAt)) return;
    await endSession(reason: FocusSessionEndReason.completed);
  }

  /// Returns true if the session started successfully.
  ///
  /// This allows UI flows (like post-start navigation) to remain predictable:
  /// no navigation on failure or cancel.
  Future<bool> startSession({
    required String policyId,
    Duration? duration,
    DateTime? endsAt,
    FocusFrictionSettings? frictionOverride,
  }) async {
    final hasDuration = duration != null;
    final hasEndsAt = endsAt != null;
    if (hasDuration == hasEndsAt) {
      // Must provide exactly one.
      throw ArgumentError(
        'Provide exactly one of duration or endsAt.',
      );
    }

    final active = state.valueOrNull;
    if (active != null && active.isActive) return false;

    ref.read(focusStartErrorProvider.notifier).state = null;
    state = const AsyncLoading();
    try {
      final policy = await _policies.getPolicy(policyId);
      if (policy == null) {
        throw StateError('Policy not found');
      }

      final effectiveFriction = frictionOverride ?? policy.friction;
      final now = DateTime.now();
      final plannedEndAt = endsAt ?? now.add(duration!);
      if (!plannedEndAt.isAfter(now)) {
        throw StateError('End time must be in the future.');
      }
      final id = '${now.microsecondsSinceEpoch}_${Random().nextInt(1 << 20)}';
      final session = FocusSession(
        id: id,
        policyId: policy.id,
        startedAt: now,
        plannedEndAt: plannedEndAt,
        status: FocusSessionStatus.active,
        friction: effectiveFriction,
        emergencyUnlocksUsed: 0,
      );

      try {
        await _engine.syncShieldConfig(
          topTaskTitle: _topTaskTitleForShield(),
          sessionEndsAt: session.plannedEndAt,
          isSessionActive: true,
        );
      } catch (_) {
        // ignore: optional, best-effort
      }

      await _engine.startSession(
        endsAt: session.plannedEndAt,
        allowedApps: policy.allowedApps,
        friction: effectiveFriction,
      );

      await _sessions.saveActiveSession(session);
      state = AsyncData(session);
      _crewSessionStarted(session);

      // Schedule a local notification when the dumb phone session ends.
      final notificationService = ref.read(notificationServiceProvider);
      await notificationService.scheduleFocusSessionComplete(
        notificationId: notificationIdForFocusSession(session.id),
        endsAt: session.plannedEndAt,
        title: 'Dumb Phone session complete',
        body: 'Your focus session has ended. Open the app to continue.',
        route: '/focus',
      );

      return true;
    } catch (e) {
      // Best-effort: clear any stale shield state if we failed to start.
      try {
        await _engine.syncShieldConfig(
          topTaskTitle: null,
          sessionEndsAt: null,
          isSessionActive: false,
        );
      } catch (_) {
        // ignore
      }
      // iOS refuses a session with no blocked apps. Tell the user what to do.
      final noApps = e is NoBlockedAppsSelectedException ||
          (e is PlatformException && e.code == 'NO_SELECTION');
      ref.read(focusStartErrorProvider.notifier).state =
          noApps ? const NoBlockedAppsSelectedException() : e;
      state = const AsyncData(null);
      return false;
    }
  }

  Future<void> endSession({required FocusSessionEndReason reason}) async {
    final active = state.valueOrNull;
    if (active == null) {
      // A crew session can still be active (for example, after a crash).
      _crewOrphanEnded();
      // Best-effort: still clear platform restrictions.
      await _engine.endSession();
      try {
        await _engine.syncShieldConfig(
          topTaskTitle: null,
          sessionEndsAt: null,
          isSessionActive: false,
        );
      } catch (_) {
        // ignore: optional, best-effort
      }
      await _sessions.clearActiveSession();
      state = const AsyncData(null);
      return;
    }

    _crewSessionEnded(active, reason);

    // Cancel the "session complete" notification if they ended early.
    // ignore: unawaited_futures
    await ref.read(notificationServiceProvider).cancel(
          notificationIdForFocusSession(active.id),
        );

    // Preserve the previous session while we perform the slow platform cleanup,
    // so the UI can show "Ending..." instead of blank-loading the whole card.
    state = const AsyncLoading<FocusSession?>().copyWithPrevious(state);
    state = await AsyncValue.guard(() async {
      await _engine.endSession();
      try {
        await _engine.syncShieldConfig(
          topTaskTitle: null,
          sessionEndsAt: null,
          isSessionActive: false,
        );
      } catch (_) {
        // ignore: optional, best-effort
      }

      final ended = FocusSession(
        id: active.id,
        policyId: active.policyId,
        startedAt: active.startedAt,
        plannedEndAt: active.plannedEndAt,
        status: FocusSessionStatus.ended,
        friction: active.friction,
        endedAt: DateTime.now(),
        endReason: reason,
        emergencyUnlocksUsed: active.emergencyUnlocksUsed,
      );
      await _sessions.clearActiveSession();
      await _sessions.appendToHistory(ended);

      // Refresh history controller opportunistically.
      ref.invalidate(focusSessionHistoryProvider);
      return null;
    });
  }

  Future<void> emergencyException({
    required Duration duration,
    required int maxPerSession,
  }) async {
    final active = state.valueOrNull;
    if (active == null || !active.isActive) return;
    if (active.emergencyUnlocksUsed >= maxPerSession) {
      throw StateError('No emergency exceptions remaining for this session');
    }

    await _engine.startEmergencyException(duration: duration);
    final updated = FocusSession(
      id: active.id,
      policyId: active.policyId,
      startedAt: active.startedAt,
      plannedEndAt: active.plannedEndAt,
      status: active.status,
      endedAt: active.endedAt,
      endReason: active.endReason,
      emergencyUnlocksUsed: active.emergencyUnlocksUsed + 1,
    );
    await _sessions.saveActiveSession(updated);
    state = AsyncData(updated);
  }

  /// The focus session id for which the crew end was already reported.
  String? _crewEndedSessionId;

  /// Reports the start to the crew service. It never blocks or fails the
  /// focus session.
  void _crewSessionStarted(FocusSession session) {
    try {
      unawaited(ref.read(crewSessionServiceProvider).onSessionStarted(session));
    } catch (_) {
      // Ignore. The crew session is optional.
    }
  }

  /// Ends a crew session that has no local focus session. It never blocks
  /// or fails the end.
  void _crewOrphanEnded() {
    try {
      unawaited(ref.read(crewSessionServiceProvider).endOrphanedSession());
    } catch (_) {
      // Ignore. The crew session is optional.
    }
  }

  /// Reports the end to the crew service once for each focus session.
  ///
  /// A UI tap and a remote stop can both call [endSession]. Only the first
  /// call reports the end.
  void _crewSessionEnded(FocusSession session, FocusSessionEndReason reason) {
    if (_crewEndedSessionId == session.id) return;
    _crewEndedSessionId = session.id;
    try {
      unawaited(
        ref.read(crewSessionServiceProvider).onSessionEnded(session, reason),
      );
    } catch (_) {
      // Ignore. The crew session is optional.
    }
  }
}

class FocusSessionHistoryController extends AsyncNotifier<List<FocusSession>> {
  FocusSessionRepository get _repo => ref.read(focusSessionRepositoryProvider);

  @override
  Future<List<FocusSession>> build() async {
    return _repo.listHistory();
  }

  Future<void> clear() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _repo.clearHistory();
      return const <FocusSession>[];
    });
  }
}
