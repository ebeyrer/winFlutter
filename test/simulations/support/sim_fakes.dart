// Shared fakes for the UX simulations under test/simulations/.
//
// SimServer is a small in-memory model of the Supabase social rules that the
// app talks to. Each rule cites the live SQL so that a reader can check it:
// - send_friend_request, remove_friend, block_user, start_crew_session:
//   supabase/migrations/20261204000005_social_fixes.sql
// - end_crew_session, react_to_alert:
//   supabase/migrations/20261208000002_day_results.sql
// - detect_went_dark: supabase/migrations/20261204000004_went_dark_check_in.sql
// - settle_day_results: supabase/migrations/20261208000003_day_task_ledger.sql
//
// The server clock is injectable ([SimServer.now]) so a test can move time.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/focus/local_focus_policy_repository.dart';
import 'package:win_flutter/data/focus/local_focus_session_repository.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/data/focus/focus_policy_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_repository.dart';
import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

PostgrestException pgError(String message, String code) =>
    PostgrestException(message: message, code: code);

/// A push that the server would send.
class SimPush {
  SimPush(this.to, this.type, this.text);
  final String to;
  final String type;
  final String text;
  @override
  String toString() => '$type->$to: $text';
}

class _Friendship {
  _Friendship(this.id, this.requester, this.addressee, this.status);
  final String id;
  String requester;
  String addressee;
  FriendStatus status;
  DateTime? declinedAt;
  bool requesterCancelled = false;
}

class _CrewSession {
  _CrewSession(this.id, this.owner, this.startedAt, this.plannedEndAt,
      this.members, this.taskTitle,);
  final String id;
  final String owner;
  final DateTime startedAt;
  final DateTime plannedEndAt;
  final List<String> members;
  final String? taskTitle;
  DateTime? endedAt;
  String? endReason;
  String? alertId;

  /// Set by the auto-complete job (20261213000002_no_false_went_dark.sql).
  bool autoCompleted = false;
}

/// In-memory model of the social backend shared by several users.
class SimServer {
  SimServer({DateTime Function()? clock}) : now = clock ?? DateTime.now;

  DateTime Function() now;

  final Map<String, Profile> profiles = {}; // by user id
  final List<_Friendship> _friendships = [];
  final Set<(String, String)> _blocks = {}; // (blocker, blocked)
  final Map<String, _CrewSession> _sessions = {};
  final List<QuitAlert> _alerts = [];
  final Map<String, Map<String, Reaction>> _reactions = {};
  final List<SimPush> pushes = [];
  int _seq = 0;

  Profile addUser(String id, String username, {String? displayName}) {
    final p = Profile(
      userId: id,
      username: username,
      displayName: displayName,
      discoverableByEmail: true,
    );
    profiles[id] = p;
    return p;
  }

  SimSocialRepository repoFor(String userId) => SimSocialRepository(this, userId);

  bool _blocked(String a, String b) =>
      _blocks.contains((a, b)) || _blocks.contains((b, a));

  _Friendship? _row(String a, String b) {
    for (final f in _friendships) {
      if ((f.requester == a && f.addressee == b) ||
          (f.requester == b && f.addressee == a)) {
        return f;
      }
    }
    return null;
  }

  bool areFriends(String a, String b) =>
      _row(a, b)?.status == FriendStatus.accepted;

  String _label(String id) => profiles[id]?.label ?? id;

  // send_friend_request (social_fixes.sql:30-108).
  void sendRequest(String me, String target) {
    if (me == target) throw pgError('invalid_target', '22023');
    if (profiles[me] == null) throw pgError('profile_required', 'P0002');
    if (profiles[target] == null) throw pgError('profile_not_found', 'P0002');
    if (_blocked(me, target)) throw pgError('request_not_allowed', '42501');
    final row = _row(me, target);
    if (row == null) {
      _friendships.add(
        _Friendship('f${++_seq}', me, target, FriendStatus.pending),
      );
      pushes.add(SimPush(target, 'friend_request', '${_label(me)} wants to be friends'));
      return;
    }
    if (row.status != FriendStatus.declined) return; // pending/accepted: no-op
    if (row.requester == me) {
      row.status = FriendStatus.pending;
      row.requesterCancelled = false;
      final d = row.declinedAt;
      if (d == null || !d.isAfter(now().subtract(const Duration(days: 7)))) {
        pushes.add(SimPush(target, 'friend_request', '${_label(me)} wants to be friends'));
      }
    } else {
      row
        ..requester = me
        ..addressee = target
        ..status = FriendStatus.pending
        ..declinedAt = null;
      pushes.add(SimPush(target, 'friend_request', '${_label(me)} wants to be friends'));
    }
  }

  // respond_friend_request (social_graph.sql:352-401).
  void respond(String me, String friendshipId, bool accept) {
    final row = _friendships.where((f) => f.id == friendshipId).firstOrNull;
    if (row == null || row.addressee != me) throw pgError('not_allowed', '42501');
    if (row.status != FriendStatus.pending) throw pgError('not_pending', '22023');
    if (accept) {
      row.status = FriendStatus.accepted;
    } else {
      row
        ..status = FriendStatus.declined
        ..declinedAt = now();
    }
  }

  // remove_friend (social_fixes.sql:119-156). Crew rows are not touched.
  void removeFriend(String me, String other) {
    final row = _row(me, other);
    if (row == null) return;
    if (row.status == FriendStatus.pending && row.declinedAt != null) {
      row.status = FriendStatus.declined;
    }
    if (row.status == FriendStatus.declined) {
      if (row.requester == me) row.requesterCancelled = true;
      return;
    }
    _friendships.remove(row);
  }

  void block(String me, String other) {
    _blocks.add((me, other));
    final row = _row(me, other);
    if (row == null) return;
    if (row.status == FriendStatus.pending && row.declinedAt != null) {
      row.status = FriendStatus.declined;
    } else if (row.status != FriendStatus.declined) {
      _friendships.remove(row);
    }
  }

  /// The rows the client reads from `friendships` with RLS, as
  /// SupabaseSocialRepository.friendEdges() maps them.
  List<FriendEdge> edgesFor(String me) {
    final out = <FriendEdge>[];
    for (final f in _friendships) {
      if (f.requester != me && f.addressee != me) continue;
      final incoming = f.addressee == me;
      final other = incoming ? f.requester : f.addressee;
      if (f.status == FriendStatus.declined) {
        // The client hides declined requests I received, and the ones that I
        // cancelled. It shows a declined request that I sent as pending.
        if (incoming || f.requesterCancelled) continue;
        out.add(FriendEdge(
            id: f.id, other: profiles[other]!, status: FriendStatus.pending,
            incoming: false,),);
        continue;
      }
      out.add(FriendEdge(
          id: f.id, other: profiles[other]!, status: f.status, incoming: incoming,),);
    }
    return out;
  }

  // start_crew_session (social_fixes.sql:217-323).
  void startCrew(String me, String sessionId, DateTime plannedEndAt,
      List<String> members, String? title,) {
    if (_sessions.containsKey(sessionId)) {
      if (_sessions[sessionId]!.owner != me) throw pgError('not_allowed', '42501');
      return;
    }
    if (!plannedEndAt.isAfter(now())) throw pgError('invalid_planned_end', '22023');
    final ids = members.toSet().toList();
    if (ids.isEmpty) throw pgError('empty_crew', '22023');
    if (ids.contains(me)) throw pgError('invalid_member', '22023');
    for (final m in ids) {
      if (!areFriends(me, m) || _blocked(me, m)) {
        throw pgError('member_not_allowed', '42501');
      }
    }
    _sessions[sessionId] =
        _CrewSession(sessionId, me, now(), plannedEndAt, ids, title);
  }

  // end_crew_session (day_results.sql:553-630). [endedAt] is device time.
  QuitAlert? endCrew(String me, String sessionId, String reason,
      DateTime? endedAt,) {
    final s = _sessions[sessionId];
    if (s == null || s.owner != me) throw pgError('session_not_found', 'P0002');
    // A late early-exit report opens an auto-completed session again
    // (no_false_went_dark.sql, wrapper of end_crew_session).
    if (s.autoCompleted &&
        reason == 'early_exit' &&
        endedAt != null &&
        s.alertId == null &&
        now().isBefore(s.plannedEndAt.add(const Duration(days: 1))) &&
        endedAt.isBefore(s.plannedEndAt.subtract(const Duration(seconds: 60)))) {
      s
        ..endedAt = null
        ..endReason = null
        ..autoCompleted = false;
    }
    if (s.endedAt != null) return null;
    var end = endedAt ?? now();
    if (end.isAfter(now())) end = now();
    if (end.isBefore(s.startedAt)) end = s.startedAt;
    var r = reason;
    final nearEnd =
        !end.isBefore(s.plannedEndAt.subtract(const Duration(seconds: 60)));
    if ((r == 'completed' || r == 'interrupted' || r == 'approved_exit') &&
        nearEnd) {
      r = 'completed';
    } else if (r == 'completed') {
      r = 'early_exit';
    }
    // crew_v2.sql: the first interruption in 7 days makes no push; a second
    // counts as an early exit. approved_exit is modelled as a clean end.
    if (r == 'interrupted') {
      final again = _sessions.values.any((o) =>
          o.owner == me &&
          o.id != s.id &&
          o.endReason == 'interrupted' &&
          o.endedAt != null &&
          o.endedAt!.isAfter(now().subtract(const Duration(days: 7))));
      if (again) r = 'early_exit';
    }
    s
      ..endedAt = end
      ..endReason = r;
    if (r != 'early_exit' || s.alertId != null) return null;
    final left = s.plannedEndAt.difference(end).inSeconds;
    final alert = QuitAlert(
      id: 'alert${++_seq}',
      sessionId: s.id,
      owner: profiles[me]!,
      kind: AlertKind.earlyExit,
      minutesLeft: left <= 0 ? 0 : (left / 60).ceil(),
      minutesIn: end.difference(s.startedAt).inMinutes,
      taskTitle: s.taskTitle,
      createdAt: now(),
    );
    s.alertId = alert.id;
    _alerts.add(alert);
    for (final m in s.members) {
      if (_blocked(me, m)) continue; // withoutBlocked (index.ts:226)
      pushes.add(SimPush(m, 'quit_alert', '${_label(me)} quit early'));
    }
    return alert;
  }

  /// detect_went_dark (20261213000002_no_false_went_dark.sql), run once.
  /// 30 min after the planned end, an open session with no report ends as
  /// completed at the planned end. No alert and no push.
  void runWentDarkJob() {
    for (final s in _sessions.values) {
      if (s.endedAt != null || s.alertId != null) continue;
      if (now().isBefore(s.plannedEndAt.add(const Duration(minutes: 30)))) continue;
      s
        ..endedAt = s.plannedEndAt
        ..endReason = 'completed'
        ..autoCompleted = true;
    }
  }

  bool isOpen(String sessionId) =>
      _sessions.containsKey(sessionId) && _sessions[sessionId]!.endedAt == null;
  String? endReasonOf(String sessionId) => _sessions[sessionId]?.endReason;
  List<String> crewOf(String sessionId) => _sessions[sessionId]?.members ?? const [];

  bool _isCrewMember(String me, _CrewSession s) =>
      s.members.contains(me) && !_blocked(me, s.owner);

  List<QuitAlert> alertsFor(String me) => [
        for (final a in _alerts)
          if (a.owner.userId == me ||
              (a.sessionId != null &&
                  _sessions[a.sessionId] != null &&
                  _isCrewMember(me, _sessions[a.sessionId]!)))
            a,
      ];

  // react_to_alert (day_results.sql:318-354).
  void react(String me, String alertId, ReactionKey key) {
    final a = _alerts.where((x) => x.id == alertId).firstOrNull;
    if (a == null) throw pgError('not_allowed', '42501');
    final s = a.sessionId == null ? null : _sessions[a.sessionId];
    final allowed = s != null && _isCrewMember(me, s);
    if (!allowed) throw pgError('not_allowed', '42501');
    final byReactor = _reactions.putIfAbsent(alertId, () => {});
    if (byReactor[me]?.key == key) return;
    byReactor[me] = Reaction(
        alertId: alertId, reactor: profiles[me]!, key: key, createdAt: now(),);
    if (!_blocked(me, a.owner.userId)) {
      pushes.add(SimPush(a.owner.userId, 'reaction',
          '${_label(me)} reacted to your quit: ${key.label}',),);
    }
  }

  /// reactions_select_owner_or_reactor (crew_sessions.sql:185-198).
  List<Reaction> reactionsFor(String me, String alertId) {
    final a = _alerts.where((x) => x.id == alertId).firstOrNull;
    final all = _reactions[alertId]?.values.toList() ?? const <Reaction>[];
    if (a == null) return const [];
    if (a.owner.userId == me) return all;
    return [for (final r in all) if (r.reactor.userId == me) r];
  }

  /// delete_my_account (apple_siwa_tokens.sql:50-151): the open session
  /// disappears with no alert.
  void deleteAccount(String me) {
    _sessions.removeWhere((_, s) => s.owner == me);
    _alerts.removeWhere((a) => a.owner.userId == me);
    _friendships.removeWhere((f) => f.requester == me || f.addressee == me);
    _blocks.removeWhere((b) => b.$1 == me || b.$2 == me);
    profiles.remove(me);
  }
}

/// The SocialRepository of one signed-in user on [SimServer].
class SimSocialRepository implements SocialRepository {
  SimSocialRepository(this.server, this.me);

  final SimServer server;
  final String me;
  bool offline = false;
  final List<String> calls = [];

  /// Network delay for the crew end call, to open race windows.
  Duration endLatency = Duration.zero;

  void _net(String call) {
    if (offline) throw const SocketException('offline');
    calls.add(call);
  }

  @override
  Future<Profile?> myProfile() async {
    _net('myProfile');
    return server.profiles[me];
  }

  @override
  Future<Profile> claimUsername(String username, {String? displayName}) async {
    _net('claim');
    return server.addUser(me, username.toLowerCase(), displayName: displayName);
  }

  @override
  Future<void> setDiscoverable(bool value) async => _net('discoverable');

  @override
  Future<List<Profile>> search(String query) async {
    _net('search');
    final q = query.toLowerCase();
    return [
      for (final p in server.profiles.values)
        if (p.userId != me && p.username.contains(q)) p,
    ];
  }

  @override
  Future<Profile?> profileByUsername(String username) async {
    _net('profile:$username');
    for (final p in server.profiles.values) {
      if (p.username == username.toLowerCase()) return p;
    }
    return null;
  }

  @override
  Future<List<FriendEdge>> friendEdges() async {
    _net('edges');
    return server.edgesFor(me);
  }

  @override
  Future<void> sendRequest(String userId) async {
    _net('request:$userId');
    server.sendRequest(me, userId);
  }

  @override
  Future<void> respond(String friendshipId, {required bool accept}) async {
    _net('respond');
    server.respond(me, friendshipId, accept);
  }

  @override
  Future<void> removeFriend(String userId) async {
    _net('remove:$userId');
    server.removeFriend(me, userId);
  }

  @override
  Future<void> block(String userId) async {
    _net('block:$userId');
    server.block(me, userId);
  }

  @override
  Future<void> unblock(String userId) async => _net('unblock');

  @override
  Future<void> report(
    String userId,
    String reason, {
    String? alertId,
    String? photoPath,
  }) async =>
      _net('report');

  @override
  Future<bool> isContentAllowed(String text) async {
    _net('isContentAllowed');
    return true;
  }

  @override
  Future<List<Profile>> matchContacts(List<String> normalizedEmails) async {
    _net('match');
    return const [];
  }

  @override
  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  }) async {
    _net('start:$sessionId');
    server.startCrew(
        me,
        sessionId,
        plannedEndAt.add(server.now().difference(DateTime.now())),
        memberIds,
        hideTaskName ? null : taskTitle,);
  }

  @override
  Future<void> heartbeat(String sessionId) async => _net('heartbeat');

  @override
  Future<void> endCrewSession(String sessionId,
      {required bool completed,
      DateTime? endedAt,
      CrewEndReason? reason,
      int? pausedSeconds,}) async {
    if (endLatency > Duration.zero) await Future<void>.delayed(endLatency);
    final wire = reason?.wire ?? (completed ? 'completed' : 'early_exit');
    _net('end:$sessionId:${completed ? 'completed' : 'early'}');
    // The app sends p_client_now = DateTime.now(); the server shifts the
    // end by (server now - client now) (day_results.sql:594-597).
    final corrected =
        endedAt?.add(server.now().difference(DateTime.now()));
    server.endCrew(me, sessionId, wire, corrected);
  }

  @override
  Future<List<QuitAlert>> alerts() async {
    _net('alerts');
    return server.alertsFor(me);
  }

  @override
  Future<QuitAlert?> alert(String id) async {
    _net('alert');
    return server.alertsFor(me).where((a) => a.id == id).firstOrNull;
  }

  @override
  Future<List<Reaction>> reactions(String alertId) async {
    _net('reactions');
    return server.reactionsFor(me, alertId);
  }

  @override
  Future<void> react(String alertId, ReactionKey key) async {
    _net('react:${key.wire}');
    server.react(me, alertId, key);
  }

  @override
  Future<void> uploadClownPhoto(String sessionId, List<int> bytes) async =>
      _net('upload');

  @override
  Future<String?> attachAlertPhoto(String sessionId) async {
    _net('attach');
    return null;
  }

  @override
  Future<String?> clownPhotoUrl(String path) async => null;

  @override
  Future<void> setTimezone(String timezone) async => _net('tz:$timezone');

  @override
  Future<bool> shareDayResults() async => true;

  @override
  Future<void> setShareDayResults(bool value) async {}

  @override
  Future<List<DayResult>> dayResults(List<String> userIds,
          {required DateTime since,}) async =>
      const [];

  @override
  Future<List<DayLedgerEntry>> myDayTaskLedger({required DateTime date}) async =>
      const [];

  // Crew v2: not used by the app on this commit.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A restriction engine that records calls.
class SimEngine implements RestrictionEngine {
  final List<String> calls = [];
  Object? startError;
  bool authorized = true;

  @override
  Future<void> endSession() async => calls.add('end');

  @override
  Future<void> setCardRequired({required bool required}) async {}

  @override
  Future<RestrictionPermissions> getPermissions() async => RestrictionPermissions(
        isSupported: true,
        isAuthorized: authorized,
        needsOnboarding: !authorized,
        platformDetails: 'sim',
      );

  @override
  Future<void> requestPermissions() async {}

  @override
  Future<void> configureApps() async {}

  @override
  Future<void> syncShieldConfig({
    required String? topTaskTitle,
    required DateTime? sessionEndsAt,
    required bool isSessionActive,
  }) async {}

  @override
  Future<void> startEmergencyException({required Duration duration}) async {}

  @override
  Future<void> startSession({
    required DateTime endsAt,
    required List<AppIdentifier> allowedApps,
    required FocusFrictionSettings friction,
  }) async {
    if (startError case final e?) throw e;
    calls.add('start');
  }
}

/// Records the local notifications as iOS would hold them: by id.
class SimNotifications extends NotificationService {
  SimNotifications({this.granted = true});

  bool granted;
  int permissionRequests = 0;
  final Map<int, String> pending = {};
  int dailyScheduleCalls = 0;

  @override
  Future<void> init({required void Function(String route) onDeepLink}) async {}

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return granted;
  }

  @override
  Future<bool> isPermitted() async => granted;

  @override
  Future<void> cancel(int notificationId) async => pending.remove(notificationId);

  @override
  Future<void> scheduleFocusSessionComplete({
    required int notificationId,
    required DateTime endsAt,
    required String title,
    required String body,
    required String route,
  }) async =>
      pending[notificationId] = title;

  @override
  Future<bool> scheduleDailyReminder({
    required int hour,
    required int minute,
  }) async {
    dailyScheduleCalls++;
    if (!granted) return false;
    pending[morningPromptNotificationId] = 'reminder $hour:$minute';
    return true;
  }

  @override
  Future<void> cancelDailyReminder() async =>
      pending.remove(morningPromptNotificationId);
}

class MemPolicyRepo implements FocusPolicyRepository {
  final Map<String, FocusPolicy> byId = {};

  @override
  Future<void> deletePolicy(String id) async => byId.remove(id);

  @override
  Future<FocusPolicy?> getPolicy(String id) async => byId[id];

  @override
  Future<List<FocusPolicy>> listPolicies() async => byId.values.toList();

  @override
  Future<void> upsertPolicy(FocusPolicy policy) async => byId[policy.id] = policy;
}

FocusPolicy simPolicy({FocusFrictionSettings? friction}) => FocusPolicy(
      id: 'p1',
      name: 'Work',
      allowedApps: const [AppIdentifier(platform: AppPlatform.ios, id: 'a')],
      friction: friction ?? FocusFrictionSettings.defaults,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

/// A ProviderContainer with the real focus controller and the real crew
/// service, on fakes. Re-create it with the same [prefs] to simulate an app
/// kill and relaunch.
class SimDevice {
  SimDevice._(this.container, this.prefs, this.engine, this.notifications);

  final ProviderContainer container;
  final SharedPreferences prefs;
  final SimEngine engine;
  final SimNotifications notifications;

  static Future<SimDevice> boot({
    required SharedPreferences prefs,
    required String? userId,
    required SocialRepository? repo,
    SimEngine? engine,
    SimNotifications? notifications,
    ClownPhotoStore? photoStore,
    String? taskTitle = 'Write the essay',
  }) async {
    final policies = LocalFocusPolicyRepository(prefs);
    if ((await policies.listPolicies()).isEmpty) {
      await policies.upsertPolicy(simPolicy());
    }
    final e = engine ?? SimEngine();
    final n = notifications ?? SimNotifications();
    final store = photoStore ??
        ClownPhotoStore(
            directory: () async =>
                Directory.systemTemp.createTempSync('sim_device_photos'),);
    final c = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      socialUserIdProvider.overrideWithValue(userId),
      socialRepositoryProvider.overrideWithValue(repo),
      restrictionEngineProvider.overrideWithValue(e),
      focusPolicyRepositoryProvider.overrideWithValue(policies),
      focusSessionRepositoryProvider
          .overrideWithValue(LocalFocusSessionRepository(prefs)),
      notificationServiceProvider.overrideWithValue(n),
      crewTaskTitleReaderProvider.overrideWithValue(() => taskTitle),
      clownPhotoStoreProvider.overrideWithValue(store),
    ],);
    await c.read(activeFocusSessionProvider.future);
    return SimDevice._(c, prefs, e, n);
  }

  ActiveFocusSessionController get focus =>
      container.read(activeFocusSessionProvider.notifier);
  FocusSession? get session => container.read(activeFocusSessionProvider).valueOrNull;
  CrewSessionService get crew => container.read(crewSessionServiceProvider);

  Future<FocusSession> start({
    Duration duration = const Duration(minutes: 25),
    List<String> crew = const [],
  }) async {
    if (crew.isNotEmpty) {
      container.read(pendingCrewChoiceProvider.notifier).state =
          CrewChoice(memberIds: crew, hideTaskName: false);
    }
    final ok = await focus.startSession(policyId: 'p1', duration: duration);
    if (!ok) throw StateError('start failed: ${container.read(focusStartErrorProvider)}');
    final s = session!;
    await this.crew.startedCrew(s.id);
    return s;
  }

  Future<void> endEarly() =>
      focus.endSession(reason: FocusSessionEndReason.userEarlyExit);

  /// Lets unawaited crew calls finish.
  Future<void> drain() async {
    // The crew end reads the photo store (file IO), so wait in real time.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  void kill() => container.dispose();
}
