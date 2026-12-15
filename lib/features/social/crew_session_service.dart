import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../app/errors.dart' show isObjectionableContentError;
import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../data/social/social_repository.dart';
import '../../domain/focus/focus_session.dart';
import '../../domain/tasks/task.dart';
import '../../platform/restriction_engine/restriction_engine.dart';
import '../../utils/ymd_utils.dart';
import '../focus/focus_providers.dart';
import '../focus/focus_session_controller.dart';
import '../today/today_controller.dart';
import 'clown_photo_store.dart';
import 'crew_preferences.dart';

/// Returns the title of the task for the crew push, or null.
///
/// Tests override this provider. The default reads the Today data.
final crewTaskTitleReaderProvider = Provider<String? Function()>((ref) {
  return () => _todayTaskTitle(ref);
});

String? _todayTaskTitle(Ref ref) {
  try {
    final today = ref.read(todayControllerProvider(formatYmd(DateTime.now())));
    bool open(Task t) => !t.isDeleted && !t.completed;

    final focusId = (today.focusTaskId ?? '').trim();
    if (focusId.isNotEmpty) {
      for (final t in today.tasks) {
        if (t.id == focusId && open(t)) return t.title;
      }
    }
    for (final t in today.tasks) {
      if (t.type == TaskType.mustWin && open(t)) return t.title;
    }
    for (final t in today.tasks) {
      if (open(t)) return t.title;
    }
    return null;
  } catch (_) {
    return null;
  }
}

final crewSessionServiceProvider = Provider<CrewSessionService>((ref) {
  // A user change makes a new service with the keys of the new user.
  final service = CrewSessionService(
    prefs: ref.watch(sharedPreferencesProvider),
    userId: ref.watch(socialUserIdProvider),
    repository: () => ref.read(socialRepositoryProvider),
    crewPreferences: () => ref.read(crewPreferencesProvider),
    takePendingChoice: () {
      final choice = ref.read(pendingCrewChoiceProvider);
      if (choice != null) {
        ref.read(pendingCrewChoiceProvider.notifier).state = null;
      }
      return choice;
    },
    taskTitle: () => ref.read(crewTaskTitleReaderProvider)(),
    engine: () => ref.read(restrictionEngineProvider),
    endFocusSessionEarly: () async {
      // Read the controller lazily. This prevents a provider cycle.
      await ref.read(activeFocusSessionProvider.future);
      await ref
          .read(activeFocusSessionProvider.notifier)
          .endSession(reason: FocusSessionEndReason.userEarlyExit);
    },
    photoStore: ref.read(clownPhotoStoreProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Returns the text of the local notification after a remote start.
///
/// It uses the friend labels. If a member is not a known friend, it uses a
/// count of the crew members.
String crewStartNotificationBody(
  List<String> memberIds,
  List<Profile> friends,
) {
  final byId = {for (final f in friends) f.userId: f};
  final labels = [
    for (final id in memberIds)
      if (byId[id] != null) byId[id]!.label,
  ];
  if (labels.length == memberIds.length && labels.isNotEmpty) {
    return 'Crew: ${labels.join(', ')} will know if you quit.';
  }
  final n = memberIds.length;
  return 'Crew: $n ${n == 1 ? 'friend' : 'friends'} will know if you quit.';
}

/// Reports the crew session of a focus session to the server.
///
/// The server alerts the crew when the user quits early.
/// No method of this class throws. A failure never stops a focus session.
class CrewSessionService {
  CrewSessionService({
    required SharedPreferences prefs,
    String? userId,
    required SocialRepository? Function() repository,
    required CrewPreferences Function() crewPreferences,
    required CrewChoice? Function() takePendingChoice,
    required String? Function() taskTitle,
    required RestrictionEngine Function() engine,
    required Future<void> Function() endFocusSessionEarly,
    ClownPhotoStore? photoStore,
  })  : _prefs = prefs,
        _photoStore = photoStore ?? ClownPhotoStore(),
        _repository = repository,
        _crewPreferences = crewPreferences,
        _takePendingChoice = takePendingChoice,
        _taskTitle = taskTitle,
        _engine = engine,
        _endFocusSessionEarly = endFocusSessionEarly,
        _activeKey = userScopedKey(activeSessionKey, userId),
        _pendingEndsKey = userScopedKey(pendingEndsKey, userId),
        _screenTimeKey = userScopedKey(screenTimeAtStartKey, userId),
        _pendingPhotosKey = userScopedKey(pendingPhotosKey, userId) {
    _activeId = _getString(_activeKey);
  }

  /// The base keys. The service adds the user id (see [userScopedKey]).
  /// Thus the queue of user A is sent only when user A is signed in.
  /// With no user id, the service does not read or write these values.
  static const String activeSessionKey = 'social.activeCrewSession';
  static const String pendingEndsKey = 'social.pendingEnds';

  /// The sessions with a clown photo that the server does not have yet.
  static const String pendingPhotosKey = 'social.pendingPhotos';

  /// The maximum time for one photo upload before the end goes out.
  /// After this time the end goes out with no photo, and a later resume
  /// sends the photo.
  static const Duration photoUploadTimeout = Duration(seconds: 15);

  /// True if Screen Time was authorized when the active crew session started.
  /// Only then does a revoke end the session early.
  static const String screenTimeAtStartKey = 'social.crewScreenTimeAtStart';
  static const Duration heartbeatInterval = Duration(minutes: 5);

  /// The service drops a queued end that is older than this.
  static const Duration pendingEndMaxAge = Duration(days: 7);

  final SharedPreferences _prefs;
  final SocialRepository? Function() _repository;
  final CrewPreferences Function() _crewPreferences;
  final CrewChoice? Function() _takePendingChoice;
  final String? Function() _taskTitle;
  final RestrictionEngine Function() _engine;
  final Future<void> Function() _endFocusSessionEarly;
  final String? _activeKey;
  final String? _pendingEndsKey;
  final String? _screenTimeKey;
  final String? _pendingPhotosKey;
  final ClownPhotoStore _photoStore;

  /// The focus session id of the crew session that the server accepted.
  String? _activeId;
  List<String> _activeMemberIds = const [];

  /// False if the service does not know whether the server saved the start.
  bool _activeConfirmed = true;
  Timer? _heartbeat;

  String? _startingId;
  Future<void>? _starting;
  bool _flushing = false;

  /// The focus session id of the active crew session, or null.
  String? get activeSessionId => _activeId;

  // A null key means that no user is signed in. Then these helpers do not
  // read or write. Thus the data of one user never goes to a shared key.
  String? _getString(String? key) => key == null ? null : _prefs.getString(key);

  bool? _getBool(String? key) => key == null ? null : _prefs.getBool(key);

  Future<void> _setString(String? key, String value) async {
    if (key != null) await _prefs.setString(key, value);
  }

  Future<void> _setBool(String? key, bool value) async {
    if (key != null) await _prefs.setBool(key, value);
  }

  Future<void> _remove(String? key) async {
    if (key != null) await _prefs.remove(key);
  }

  Future<void> onSessionStarted(FocusSession s, {String? taskTitle}) {
    final future = _start(s, taskTitle);
    _startingId = s.id;
    _starting = future;
    return future;
  }

  Future<void> _start(FocusSession s, String? taskTitle) async {
    try {
      // Always clear the pending choice, also when no repository exists.
      final pending = _takePendingChoice();
      final repo = _repository();
      if (repo == null) return;

      final prefs = _crewPreferences();
      var choice = pending ?? await prefs.load();
      if (pending != null) await prefs.save(pending);
      if (choice.memberIds.isEmpty) return;

      final title = taskTitle ?? _taskTitle();
      Future<void> start(CrewChoice c) => repo.startCrewSession(
            sessionId: s.id,
            plannedEndAt: s.plannedEndAt,
            memberIds: c.memberIds,
            taskTitle: title,
            hideTaskName: c.hideTaskName,
            stake: c.stake,
          );

      var confirmed = true;
      try {
        await start(choice);
      } catch (e) {
        if (isObjectionableContentError(e) && choice.stake != null) {
          // The content filter rejected the stake charity (guideline 1.2).
          // Start the crew without the stake, so the crew still knows.
          debugPrint('Crew stake rejected by the content filter.');
          choice = CrewChoice(
            memberIds: choice.memberIds,
            hideTaskName: choice.hideTaskName,
          );
          await prefs.save(choice);
          try {
            await start(choice);
          } catch (e) {
            debugPrint('Crew session start failed: ${_describe(e)}');
            return;
          }
        } else if (!_isMemberNotAllowed(e)) {
          if (_isServerRejection(e)) {
            // The server rejected the start and saved nothing.
            debugPrint('Crew session start failed: ${_describe(e)}');
            return;
          }
          // The result is not known (for example, a timeout). The server can
          // have saved the session. start_crew_session is idempotent, thus
          // send it again one time.
          try {
            await start(choice);
          } catch (e) {
            if (_isServerRejection(e)) {
              debugPrint('Crew session start failed: ${_describe(e)}');
              return;
            }
            // The result is still not known. Keep the session, so that the
            // end goes to the server. If the server has no session, it
            // rejects the end with P0002, and the service drops the end.
            debugPrint('Crew session start not confirmed: ${_describe(e)}');
            confirmed = false;
          }
        } else {
          // A saved member is no longer an accepted friend (or a block exists).
          // Keep only the accepted friends, save that crew and try once more.
          try {
            final edges = await repo.friendEdges();
            final friends = {
              for (final edge in edges)
                if (edge.status == FriendStatus.accepted) edge.other.userId,
            };
            // withMembers drops the stake if its referee left the crew.
            choice = choice.withMembers(
              List.unmodifiable(choice.memberIds.where(friends.contains)),
            );
            await prefs.save(choice);
            if (choice.memberIds.isEmpty) return;
            await start(choice);
          } catch (e) {
            debugPrint('Crew session start failed: ${_describe(e)}');
            return;
          }
        }
      }

      _activeId = s.id;
      _activeMemberIds = List.unmodifiable(choice.memberIds);
      _activeConfirmed = confirmed;
      await _setString(_activeKey, s.id);
      await _setBool(
        _screenTimeKey,
        await _screenTimeAuthorized() == true,
      );
      _startHeartbeat();
    } catch (e) {
      debugPrint('Crew session start failed: ${_describe(e)}');
    }
  }

  /// Returns the crew member ids if the crew session of [sessionId] started.
  ///
  /// It waits for a start that is in progress. It returns null if the
  /// server did not confirm the start.
  Future<List<String>?> startedCrew(String sessionId) async {
    if (_startingId == sessionId) await _starting;
    if (_activeId != sessionId || !_activeConfirmed) return null;
    return _activeMemberIds;
  }

  Future<void> onSessionEnded(FocusSession s, FocusSessionEndReason r) async {
    if (_startingId == s.id) await _starting;
    await _end(
      s.id,
      reason: crewEndReasonFor(r),
      // The call pause time that this device saw (crew v2 R16). The server
      // credits at most this much, also when a resume call failed.
      pausedSeconds: s.totalPausedSecondsAt(DateTime.now()),
    );
  }

  /// Maps the end of a focus session to the end of its crew session.
  ///
  /// Only a user choice to quit is an early exit. A blocking failure is not
  /// the fault of the user: the server counts it as an interruption (R15).
  static CrewEndReason crewEndReasonFor(FocusSessionEndReason r) {
    return switch (r) {
      FocusSessionEndReason.completed => CrewEndReason.completed,
      FocusSessionEndReason.userEarlyExit => CrewEndReason.earlyExit,
      FocusSessionEndReason.emergencyException => CrewEndReason.earlyExit,
      FocusSessionEndReason.engineFailure => CrewEndReason.interrupted,
      FocusSessionEndReason.approvedExit => CrewEndReason.approvedExit,
    };
  }

  /// Ends the active crew session when no local focus session exists (for
  /// example, the app crashed or the local session was lost).
  ///
  /// It sends 'interrupted' (R15). The server decides: an end after the
  /// planned end counts as completed; else the first interruption in 7 days
  /// makes a feed-only alert, and a second one counts as an early exit.
  /// It does nothing if no crew session is active.
  Future<void> endOrphanedSession() async {
    final id = _activeId;
    if (id == null) return;
    await _end(id, reason: CrewEndReason.interrupted);
  }

  Future<void> _end(
    String id, {
    required CrewEndReason reason,
    int? pausedSeconds,
  }) async {
    final completed = reason == CrewEndReason.completed;
    // Only an early exit sends a clown photo. Other ends delete it.
    final sendsPhoto = reason == CrewEndReason.earlyExit;
    try {
      // Check and clear in one synchronous step. Thus a second call for the
      // same session does nothing.
      if (_activeId == null || _activeId != id) {
        // No crew session: no person gets the photo. Delete it.
        if (!completed && _activeId == null) await _discardPhoto(id);
        return;
      }
      // The real end time. A later retry sends this time, not its own time.
      final endedAt = DateTime.now().toUtc();
      _activeId = null;
      _activeMemberIds = const [];
      _activeConfirmed = true;
      _heartbeat?.cancel();
      _heartbeat = null;
      await _remove(_activeKey);
      await _remove(_screenTimeKey);

      if (!completed && !sendsPhoto) await _discardPhoto(id);

      final repo = _repository();
      if (repo == null) {
        if (sendsPhoto) await _queuePhotoIfPresent(id);
        await _enqueueEnd(id, reason, endedAt, pausedSeconds);
        return;
      }
      // Send the photo before the end. Then the alert has the photo when
      // the push goes out.
      if (sendsPhoto) await _sendPhoto(repo, id, attach: false);
      try {
        await repo.endCrewSession(
          id,
          completed: completed,
          endedAt: endedAt,
          reason: reason,
          pausedSeconds: pausedSeconds,
        );
      } catch (e) {
        if (_isPermanentEndError(e)) {
          debugPrint('Crew session end rejected: ${_describe(e)}');
          return;
        }
        await _enqueueEnd(id, reason, endedAt, pausedSeconds);
      }
    } catch (e) {
      debugPrint('Crew session end failed: ${_describe(e)}');
    }
  }

  /// Sends the queued ends and photos of this user. Sign-out calls it while
  /// the user is still signed in; bootstrap calls it after each sign-in, so
  /// that an end queued before a sign-out reaches the server.
  Future<void> flushPendingEnds() async {
    try {
      await _flushPendingEnds();
    } catch (e) {
      debugPrint('Crew pending ends flush failed: ${_describe(e)}');
    }
  }

  /// Call this once when the app starts.
  Future<void> onAppStarted() => _resume(checkScreenTime: false);

  /// Call this each time the app comes back to the foreground.
  Future<void> onAppResumed() => _resume(checkScreenTime: true);

  Future<void> _resume({required bool checkScreenTime}) async {
    try {
      await _flushPendingEnds();

      final id = _activeId;
      if (id == null) return;
      if (_heartbeat == null) _startHeartbeat();
      await _sendHeartbeat();

      if (checkScreenTime && await _screenTimeRevoked()) {
        await _endFocusSessionEarly();
      }
    } catch (e) {
      debugPrint('Crew session resume failed: ${_describe(e)}');
    }
  }

  /// True only if Screen Time was authorized when the crew session started
  /// and it is not authorized now.
  ///
  /// A session can start with no Screen Time authorization. Such a session
  /// must not end on each resume.
  Future<bool> _screenTimeRevoked() async {
    if (_getBool(_screenTimeKey) != true) return false;
    return await _screenTimeAuthorized() == false;
  }

  /// Returns the Screen Time authorization, or null if this platform has no
  /// Screen Time or the read fails.
  Future<bool?> _screenTimeAuthorized() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    try {
      final permissions = await _engine().getPermissions();
      if (!permissions.isSupported) return null;
      return permissions.isAuthorized;
    } catch (_) {
      return null;
    }
  }

  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(heartbeatInterval, (_) {
      unawaited(_sendHeartbeat());
    });
  }

  Future<void> _sendHeartbeat() async {
    final id = _activeId;
    final repo = _repository();
    if (id == null || repo == null) return;
    try {
      await repo.heartbeat(id);
    } catch (_) {
      // Ignore. The next tick tries again.
    }
  }

  List<_PendingEnd> _readPendingEnds() {
    final raw = _getString(_pendingEndsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<Object?>;
      return [
        for (final item in list)
          if (item is Map<String, Object?> && item['id'] is String)
            _PendingEnd(
              item['id']! as String,
              _PendingEnd.reasonFromJson(item),
              // An entry with no time (or a bad time) counts as new.
              DateTime.tryParse(item['queuedAt'] as String? ?? '') ??
                  DateTime.now().toUtc(),
              (item['pausedSeconds'] as num?)?.toInt(),
            ),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _writePendingEnds(List<_PendingEnd> ends) async {
    if (ends.isEmpty) {
      await _remove(_pendingEndsKey);
      return;
    }
    await _setString(
      _pendingEndsKey,
      jsonEncode([
        for (final e in ends)
          {
            'id': e.id,
            // An older app version reads only 'completed'.
            'completed': e.reason == CrewEndReason.completed,
            'reason': e.reason.wire,
            'queuedAt': e.queuedAt.toUtc().toIso8601String(),
            if (e.pausedSeconds != null) 'pausedSeconds': e.pausedSeconds,
          },
      ]),
    );
  }

  Future<void> _enqueueEnd(
    String id,
    CrewEndReason reason,
    DateTime endedAt,
    int? pausedSeconds,
  ) async {
    final ends = _readPendingEnds()..removeWhere((e) => e.id == id);
    ends.add(_PendingEnd(id, reason, endedAt.toUtc(), pausedSeconds));
    await _writePendingEnds(ends);
  }

  Future<void> _flushPendingEnds() async {
    if (_flushing) return;
    final repo = _repository();
    if (repo == null) return;
    _flushing = true;
    try {
      // Photos first. If the end of a session is still in the queue, the end
      // attaches the photo. Else attach it now.
      final queuedEnds = {for (final e in _readPendingEnds()) e.id};
      for (final id in _readPendingPhotos().keys) {
        await _sendPhoto(repo, id, attach: !queuedEnds.contains(id));
      }
      for (final end in _readPendingEnds()) {
        final expired =
            DateTime.now().toUtc().difference(end.queuedAt) > pendingEndMaxAge;
        if (!expired) {
          try {
            await repo.endCrewSession(
              end.id,
              completed: end.reason == CrewEndReason.completed,
              endedAt: end.queuedAt,
              reason: end.reason,
              pausedSeconds: end.pausedSeconds,
            );
          } catch (e) {
            // Keep the end for the next try, unless a retry cannot succeed.
            if (!_isPermanentEndError(e)) continue;
          }
        }
        final rest = _readPendingEnds()..removeWhere((x) => x.id == end.id);
        await _writePendingEnds(rest);
      }
    } finally {
      _flushing = false;
    }
  }

  Map<String, DateTime> _readPendingPhotos() {
    final raw = _getString(_pendingPhotosKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, Object?>;
      return {
        for (final e in map.entries)
          e.key: DateTime.tryParse(e.value as String? ?? '') ??
              DateTime.now().toUtc(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _writePendingPhotos(Map<String, DateTime> photos) async {
    if (photos.isEmpty) {
      await _remove(_pendingPhotosKey);
      return;
    }
    await _setString(
      _pendingPhotosKey,
      jsonEncode({
        for (final e in photos.entries) e.key: e.value.toUtc().toIso8601String(),
      }),
    );
  }

  Future<void> _queuePhotoIfPresent(String id) async {
    try {
      if (await _photoStore.pending(id) == null) return;
      final photos = _readPendingPhotos();
      photos.putIfAbsent(id, () => DateTime.now().toUtc());
      await _writePendingPhotos(photos);
    } catch (e) {
      debugPrint('Clown photo queue failed: ${_describe(e)}');
    }
  }

  Future<void> _discardPhoto(String id) async {
    try {
      await _photoStore.clear(id);
      final photos = _readPendingPhotos()..remove(id);
      await _writePendingPhotos(photos);
    } catch (_) {
      // Ignore. A stale file does no harm.
    }
  }

  /// Uploads the photo of session [id] if one waits on this device.
  ///
  /// If [attach] is true, it also attaches the photo to the alert that
  /// exists. A failed upload stays in the queue for the next resume, for
  /// [pendingEndMaxAge] at most.
  Future<void> _sendPhoto(
    SocialRepository repo,
    String id, {
    required bool attach,
  }) async {
    final queuedAt = _readPendingPhotos()[id];
    if (queuedAt != null &&
        DateTime.now().toUtc().difference(queuedAt) > pendingEndMaxAge) {
      await _discardPhoto(id);
      return;
    }
    Uint8List? bytes;
    try {
      bytes = await _photoStore.pending(id);
    } catch (_) {
      bytes = null;
    }
    if (bytes == null) {
      final photos = _readPendingPhotos()..remove(id);
      await _writePendingPhotos(photos);
      return;
    }
    try {
      await repo.uploadClownPhoto(id, bytes).timeout(photoUploadTimeout);
      if (attach) await repo.attachAlertPhoto(id);
      await _discardPhoto(id);
    } catch (e) {
      debugPrint('Clown photo upload failed: ${_describe(e)}');
      await _queuePhotoIfPresent(id);
    }
  }

  void dispose() {
    _heartbeat?.cancel();
    _heartbeat = null;
  }

  /// True only for the errors that end_crew_session raises on purpose and
  /// that a retry cannot fix:
  /// - P0002 session_not_found
  /// - 22023 invalid_reason
  ///
  /// All other errors are false. Examples: a network error, an expired token
  /// (PGRST301, PGRST303), 42501 not_authenticated, and transient codes.
  static bool _isPermanentEndError(Object e) {
    if (e is! PostgrestException) return false;
    return e.code == 'P0002' || e.code == '22023';
  }

  /// True if start_crew_session rejected a member (not an accepted friend,
  /// or a block exists).
  static bool _isMemberNotAllowed(Object e) {
    return e is PostgrestException &&
        e.code == '42501' &&
        e.message.contains('member_not_allowed');
  }

  /// True if the server answered with an error. Then it saved nothing.
  ///
  /// A network error, a timeout or an HTTP 5xx status from the gateway is
  /// false: the server can have saved the change.
  static bool _isServerRejection(Object e) {
    if (e is! PostgrestException) return false;
    return !RegExp(r'^5\d\d$').hasMatch(e.code ?? '');
  }

  /// Describes an error with no personal data.
  static String _describe(Object e) {
    if (e is PostgrestException) return 'PostgrestException(${e.code})';
    return e.runtimeType.toString();
  }
}

class _PendingEnd {
  const _PendingEnd(this.id, this.reason, this.queuedAt, this.pausedSeconds);

  final String id;
  final CrewEndReason reason;

  /// Reads the reason of a queued end. An entry of an older app version has
  /// only 'completed' (true: completed, else an early exit).
  static CrewEndReason reasonFromJson(Map<String, Object?> item) {
    final wire = item['reason'];
    for (final r in CrewEndReason.values) {
      if (r.wire == wire) return r;
    }
    return item['completed'] == true
        ? CrewEndReason.completed
        : CrewEndReason.earlyExit;
  }

  /// The time (UTC) of the end. The service sends it as the end time, and
  /// it uses it for the maximum age of the queue.
  final DateTime queuedAt;

  /// The call pause time that the device measured, or null (unknown).
  final int? pausedSeconds;
}
