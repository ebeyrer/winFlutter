import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/focus/supabase_focus_session_sync.dart';
import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../data/social/social_repository.dart';
import 'focus_providers.dart';
import 'focus_session_controller.dart';

/// A focus session that another device (the iPhone) runs, as the Mac sees it.
///
/// It is read-only on the Mac. The Mac never ends it or reports it to the
/// crew; it can only send a stop command to the iPhone.
class CompanionSession {
  const CompanionSession({required this.session, this.crew});

  final RemoteFocusSession session;

  /// The crew of the session, or null for a solo session (or if the crew
  /// could not be read).
  final OwnCrewSession? crew;

  bool get isCrew => crew != null && crew!.memberIds.isNotEmpty;
  bool get isPaused => crew?.isPaused ?? false;
}

/// True on the platforms that show the session of another device.
///
/// Only the Mac for now. Tests override it.
final companionPlatformProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS,
);

/// How often the Mac polls while the iPhone runs a session, and while it
/// does not. Tests override it.
final companionPollIntervalsProvider = Provider<
    ({Duration active, Duration idle})>(
  (ref) => (
    active: const Duration(seconds: 5),
    idle: const Duration(seconds: 15),
  ),
);

/// The session that the iPhone runs, polled from Supabase, or null.
///
/// It polls only when:
/// - the platform is the Mac ([companionPlatformProvider]),
/// - the user is signed in (the sync is available),
/// - and this device runs no session of its own.
///
/// It never throws. A failed poll gives null, so the UI never shows a stale
/// session.
final companionSessionProvider =
    StreamProvider<CompanionSession?>((ref) async* {
  if (!ref.watch(companionPlatformProvider)) {
    yield null;
    return;
  }

  final sync = ref.watch(supabaseFocusSessionSyncProvider);
  if (sync == null) {
    yield null;
    return;
  }

  // This device is the source of its own session. Then there is nothing to
  // show from another device.
  final localSession = ref.watch(activeFocusSessionProvider).valueOrNull;
  if (localSession != null && localSession.isActive) {
    yield null;
    return;
  }

  final social = ref.watch(socialRepositoryProvider);
  final intervals = ref.watch(companionPollIntervalsProvider);

  var disposed = false;
  Timer? timer;
  Completer<void>? waiting;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
    if (waiting?.isCompleted == false) waiting!.complete();
  });

  CompanionSession? last;
  var first = true;
  while (!disposed) {
    final next = await fetchCompanionSession(sync, social);
    if (disposed) return;
    if (first || !_same(last, next)) {
      first = false;
      last = next;
      yield next;
    }

    final wait = Completer<void>();
    waiting = wait;
    timer = Timer(next == null ? intervals.idle : intervals.active, () {
      if (!wait.isCompleted) wait.complete();
    });
    await wait.future;
  }
});

/// Reads the session of another device and its crew. It never throws.
@visibleForTesting
Future<CompanionSession?> fetchCompanionSession(
  SupabaseFocusSessionSync sync,
  SocialRepository? social,
) async {
  RemoteFocusSession? remote;
  try {
    remote = await sync.getActiveSession();
  } catch (e) {
    debugPrint('[companionSession] Poll error: $e');
    return null;
  }
  if (remote == null || !remote.isActive) return null;
  // A Mac row with no local Mac session is stale (for example, after a
  // crash). It is not a session of another device.
  if (remote.sourcePlatform.toLowerCase() == 'macos') return null;

  OwnCrewSession? crew;
  if (social != null) {
    try {
      crew = await social.myCrewSession(remote.sessionId);
      if (crew?.endedAt != null) crew = null;
    } catch (e) {
      debugPrint('[companionSession] Crew read error: $e');
    }
  }
  return CompanionSession(session: remote, crew: crew);
}

bool _same(CompanionSession? a, CompanionSession? b) {
  if (a == null || b == null) return a == null && b == null;
  final ca = a.crew;
  final cb = b.crew;
  return a.session.sessionId == b.session.sessionId &&
      a.session.plannedEndAt == b.session.plannedEndAt &&
      a.session.emergencyUnlocksUsed == b.session.emergencyUnlocksUsed &&
      (ca == null) == (cb == null) &&
      ca?.pausedAt == cb?.pausedAt &&
      ca?.plannedEndAt == cb?.plannedEndAt &&
      listEquals(ca?.memberIds, cb?.memberIds);
}
