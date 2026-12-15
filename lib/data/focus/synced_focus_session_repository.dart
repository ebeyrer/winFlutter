import 'dart:async' show TimeoutException, unawaited;
import 'dart:io' show Platform;

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/focus/focus_session.dart';
import '../../sync/outbox.dart';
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
/// - The remote save goes through a durable [Outbox]: it is stored before
///   the send, sent again with backoff when it fails, and sent at the next
///   app start if the app was killed first.
/// - History is local-only (not synced to Supabase).
class SyncedFocusSessionRepository implements FocusSessionRepository {
  SyncedFocusSessionRepository({
    required SharedPreferences prefs,
    required SupabaseFocusSessionSync remoteSync,
    Outbox? outbox,
  })  : _local = LocalFocusSessionRepository(prefs),
        _remote = remoteSync,
        _outbox = outbox ?? Outbox(prefs) {
    _outbox.register(saveKind, _deliverSave);
    // Send the writes that a previous run could not send. An app start is a
    // new chance, so the backoff of the last run does not apply.
    unawaited(_outbox.drain(force: true));
  }

  /// The outbox kind of a remote save of the active session.
  static const String saveKind = 'focus_session.save';

  /// The idempotency key of the remote save of [sessionId]. Saves of one
  /// session replace each other in the outbox (the latest wins).
  static String saveKey(String sessionId) => '$saveKind:$sessionId';

  /// The longest wait in [clearActiveSession] for a save in flight.
  static const Duration _idleTimeout = Duration(seconds: 10);

  final LocalFocusSessionRepository _local;
  final SupabaseFocusSessionSync _remote;
  final Outbox _outbox;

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

    // Then store the remote save in the outbox, so that it survives a
    // failure or an app kill. The send does not block the start flow; a
    // failed send stays queued and is retried.
    await _outbox.enqueue(
      kind: saveKind,
      key: saveKey(session.id),
      payload: {
        'session': session.toJson(),
        'sourcePlatform': _currentPlatform,
      },
    );
    unawaited(_outbox.drain());
  }

  /// Sends the remote saves that are still queued now, also those in
  /// backoff (for example on app resume). It never throws.
  Future<OutboxDrainResult> flushPendingWrites() => _outbox.drain(force: true);

  /// Stops the outbox retry timer. Queued writes stay stored and are sent by
  /// the next repository.
  void dispose() => _outbox.dispose();

  Future<void> _deliverSave(Map<String, Object?> payload) async {
    final raw = payload['session'];
    if (raw is! Map) return; // A bad entry: nothing to send.
    final session = FocusSession.fromJson(raw.cast<String, Object?>());
    // Publish only the session that is still active on this device. An
    // ended session was cleared already; sending it would show it again.
    final local = await _local.getActiveSession();
    if (local == null || local.id != session.id) return;
    await _remote.saveActiveSession(
      session,
      sourcePlatform:
          (payload['sourcePlatform'] as String?) ?? _currentPlatform,
    );
  }

  @override
  Future<void> clearActiveSession() async {
    final local = await _local.getActiveSession();
    await _local.clearActiveSession();

    // Clear only this device's row. With no local session there is nothing
    // of ours to clear, and the row can belong to another device.
    if (local == null) return;
    // A queued save must not publish the session again after the delete.
    await _outbox.remove(saveKey(local.id));
    try {
      await _outbox.idle.timeout(_idleTimeout);
    } on TimeoutException {
      // A hung send must not block the end of the session. The delete
      // still runs.
    }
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
