import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_providers.dart';
import '../../domain/focus/focus_session.dart';
import '../../platform/push/push_notification_service.dart';
import '../social/crew_session_service.dart';
import 'focus_session_controller.dart';
import 'ui/crew_exit_widgets.dart' show isPauseLimitError;

/// The result of a call pause request.
enum CallPauseResult {
  paused,

  /// The session has no pauses left (local count or server `pause_limit`).
  limit,

  /// No active crew session, or a pause runs already.
  notAllowed,

  /// The server could not be reached. The session keeps running.
  failed,
}

final crewCallPauseProvider = Provider<CrewCallPause>((ref) {
  final pauser = CrewCallPause(ref);
  ref.onDispose(pauser.dispose);
  return pauser;
});

/// Pauses a crew session for a phone call (crew v2 R16).
///
/// The server must accept the pause first: else the crew would see a quit.
/// The resume is local first. A failed server resume is tried again
/// ([resumeRetryDelays]). If all tries fail, the end report still carries
/// the pause time of the device, and the server credits no more than that.
class CrewCallPause {
  CrewCallPause(this._ref, {List<Duration>? retryDelays})
      : _retryDelays = retryDelays ?? resumeRetryDelays;

  final Ref _ref;
  final List<Duration> _retryDelays;

  /// The waits before each new try of a failed server resume.
  static const List<Duration> resumeRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  Timer? _retry;
  bool _disposed = false;

  /// The error of the last failed pause, for the copy.
  Object? lastError;

  /// True if the crew session of [sessionId] is active on this device.
  bool crewActive(String sessionId) =>
      _ref.read(crewSessionServiceProvider).activeSessionId == sessionId;

  Future<CallPauseResult> pause(FocusSession session) async {
    if (!session.isActive || session.isPaused) {
      return CallPauseResult.notAllowed;
    }
    if (session.pausesLeft <= 0) return CallPauseResult.limit;
    final repo = _ref.read(socialRepositoryProvider);
    if (repo == null || !crewActive(session.id)) {
      return CallPauseResult.notAllowed;
    }
    try {
      await repo.pauseCrewSession(session.id);
    } catch (e) {
      lastError = e;
      if (isPauseLimitError(e)) return CallPauseResult.limit;
      return CallPauseResult.failed;
    }
    final ok =
        await _ref.read(activeFocusSessionProvider.notifier).pauseForCall();
    return ok ? CallPauseResult.paused : CallPauseResult.notAllowed;
  }

  /// Resumes the session on the device, then on the server. A failed
  /// server call is tried again in the background; this method does not
  /// wait for the later tries.
  Future<void> resume(FocusSession session) async {
    _retry?.cancel();
    _retry = null;
    await _ref.read(activeFocusSessionProvider.notifier).resumeFromPause();
    if (!await _sendResume(session.id)) _scheduleRetry(session.id, 0);
  }

  /// Returns true if the server got the resume (or no server exists).
  Future<bool> _sendResume(String sessionId) async {
    final repo = _ref.read(socialRepositoryProvider);
    if (repo == null) return true;
    try {
      await repo.resumeCrewSession(sessionId);
      return true;
    } catch (e) {
      debugPrint('Crew resume failed: ${e.runtimeType}');
      return false;
    }
  }

  void _scheduleRetry(String sessionId, int attempt) {
    if (_disposed || attempt >= _retryDelays.length) return;
    _retry = Timer(_retryDelays[attempt], () async {
      _retry = null;
      if (_disposed || !_stillResumed(sessionId)) return;
      if (!await _sendResume(sessionId)) _scheduleRetry(sessionId, attempt + 1);
    });
  }

  /// True while the session of [sessionId] runs, is not paused again, and
  /// its crew session is active. Else a late resume has no use.
  bool _stillResumed(String sessionId) {
    final s = _ref.read(activeFocusSessionProvider).valueOrNull;
    return s != null &&
        s.id == sessionId &&
        s.isActive &&
        !s.isPaused &&
        crewActive(sessionId);
  }

  /// True while a failed server resume waits for its next try.
  @visibleForTesting
  bool get resumeRetryPending => _retry != null;

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _retry = null;
  }
}

final crewCallWatcherProvider = Provider<CrewCallWatcher>((ref) {
  final watcher = CrewCallWatcher(ref);
  ref.onDispose(watcher.dispose);
  return watcher;
});

/// Watches phone calls while a crew session runs (iOS CXCallObserver).
///
/// A call that becomes active pauses the session (if a pause is left). When
/// that call ends, the session resumes. A pause that the user started by
/// hand is never resumed by a call end.
class CrewCallWatcher {
  CrewCallWatcher(this._ref);

  final Ref _ref;
  StreamSubscription<bool>? _calls;
  ProviderSubscription<AsyncValue<FocusSession?>>? _sessionSub;
  bool _observing = false;

  /// The session that a call paused, or null.
  String? _autoPausedSessionId;

  void start() {
    if (_sessionSub != null) return;
    final push = _ref.read(pushNotificationServiceProvider);
    _calls = push.callStateChanges.listen((active) {
      unawaited(onCallStateChanged(active));
    });
    _sessionSub = _ref.listen<AsyncValue<FocusSession?>>(
      activeFocusSessionProvider,
      (_, next) => unawaited(_sync(next.valueOrNull)),
      fireImmediately: true,
    );
  }

  Future<void> _sync(FocusSession? session) async {
    final want = session != null && session.isActive;
    if (want == _observing) return;
    _observing = want;
    final push = _ref.read(pushNotificationServiceProvider);
    if (want) {
      final activeNow = await push.startCallObserver();
      if (activeNow) await onCallStateChanged(true);
    } else {
      _autoPausedSessionId = null;
      await push.stopCallObserver();
    }
  }

  @visibleForTesting
  Future<void> onCallStateChanged(bool active) async {
    final session = _ref.read(activeFocusSessionProvider).valueOrNull;
    if (session == null || !session.isActive) return;
    final pauser = _ref.read(crewCallPauseProvider);
    if (active) {
      if (session.isPaused || !pauser.crewActive(session.id)) return;
      final result = await pauser.pause(session);
      if (result == CallPauseResult.paused) _autoPausedSessionId = session.id;
    } else {
      if (_autoPausedSessionId != session.id || !session.isPaused) return;
      _autoPausedSessionId = null;
      await pauser.resume(session);
    }
  }

  void dispose() {
    unawaited(_calls?.cancel());
    _sessionSub?.close();
  }
}
