import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/focus/focus_session.dart';
import 'focus_session_repository.dart';
import 'local_focus_session_repository.dart';
import 'supabase_focus_session_sync.dart';

/// A [FocusSessionRepository] that syncs active sessions to Supabase.
///
/// - The active session of this device is local. Each device reads only its
///   own session here. A session of another device (for example, the iPhone
///   session on the Mac) comes from `remoteFocusSessionProvider` and is
///   read-only. Thus the Mac never runs the end or the crew logic of a
///   session that the iPhone owns.
/// - This device publishes its session to Supabase so that the other devices
///   can show it.
/// - History is local-only (not synced to Supabase).
class SyncedFocusSessionRepository implements FocusSessionRepository {
  SyncedFocusSessionRepository({
    required SharedPreferences prefs,
    required SupabaseFocusSessionSync remoteSync,
  })  : _local = LocalFocusSessionRepository(prefs),
        _remote = remoteSync;

  final LocalFocusSessionRepository _local;
  final SupabaseFocusSessionSync _remote;

  /// Get the current platform name for source_platform metadata.
  String get _currentPlatform {
    try {
      if (Platform.isIOS) return 'iOS';
      if (Platform.isMacOS) return 'macOS';
      if (Platform.isAndroid) return 'android';
      if (Platform.isLinux) return 'linux';
      if (Platform.isWindows) return 'windows';
    } catch (_) {
      // Platform not available (web)
    }
    return 'web';
  }

  @override
  Future<FocusSession?> getActiveSession() => _local.getActiveSession();

  @override
  Future<void> saveActiveSession(FocusSession session) async {
    // Save locally first (authoritative).
    await _local.saveActiveSession(session);

    // Then sync to Supabase (best-effort, non-blocking for UX).
    // Explicitly unawaited to avoid slowing down the start flow.
    unawaited(
      _remote.saveActiveSession(
        session,
        sourcePlatform: _currentPlatform,
      ),
    );
  }

  @override
  Future<void> clearActiveSession() async {
    final local = await _local.getActiveSession();
    await _local.clearActiveSession();

    // Clear only this device's row. With no local session there is nothing
    // of ours to clear, and the row can belong to another device.
    if (local == null) return;
    await _remote.clearActiveSession(sessionId: local.id);
  }

  // History operations remain local-only.

  @override
  Future<List<FocusSession>> listHistory() => _local.listHistory();

  @override
  Future<void> appendToHistory(FocusSession session) =>
      _local.appendToHistory(session);

  @override
  Future<void> clearHistory() => _local.clearHistory();
}
