import 'dart:io';

import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_repository.dart';

/// In-memory [SocialRepository] for tests.
///
/// Each method call adds one entry to [calls]. Set [offline] to make
/// each method throw a [SocketException].
class FakeSocialRepository implements SocialRepository {
  FakeSocialRepository({
    this.me,
    Map<String, Profile>? users,
    List<FriendEdge>? edges,
    List<QuitAlert>? alertList,
    Map<String, List<Reaction>>? reactionsByAlert,
    List<Profile>? matchResults,
    List<DayResult>? dayResultList,
  })  : dayResultList = dayResultList ?? [],
        users = users ?? {},
        edges = edges ?? [],
        alertList = alertList ?? [],
        reactionsByAlert = reactionsByAlert ?? {},
        matchResults = matchResults ?? [];

  Profile? me;
  Map<String, Profile> users;
  List<FriendEdge> edges;
  List<QuitAlert> alertList;
  Map<String, List<Reaction>> reactionsByAlert;
  List<Profile> matchResults;
  List<DayResult> dayResultList;

  /// Uploaded clown photos by session id.
  final Map<String, List<int>> photos = {};

  /// Set to make [uploadClownPhoto] throw a [SocketException].
  bool failUploads = false;
  String? timezone;

  final List<String> calls = [];
  bool offline = false;

  List<String>? lastStartMemberIds;
  String? lastStartTaskTitle;
  bool? lastStartHideTaskName;
  DateTime? lastStartPlannedEndAt;
  DateTime? lastEndedAt;
  CrewStake? lastStartStake;

  // Crew v2 state.
  final Map<String, ExitRequest> exitRequests = {};
  int emergencyLeft = 3;
  List<CrewStreak> streakList = [];
  List<CrewActivity> activityList = [];
  List<StakePledge> pledgeList = [];
  SocialBadgeCounts badges = SocialBadgeCounts.zero;
  List<CrewInvite> inviteList = [];
  final Map<String, CrewRsvps> rsvpsBySession = {};
  final Map<String, FriendSettings> friendSettingsById = {};
  Set<String> refereeOptOutIds = {};
  bool friendStruggles = false;

  /// The answer that [answerCrewInvite] returns. Null: built from the call.
  CrewInviteAnswer? nextAnswer;
  int _exitSeq = 0;

  /// Lets a test answer for a crew member.
  void addExitResponse(String requestId, Profile member, ExitResponseKind r) {
    final req = exitRequests[requestId]!;
    final approved =
        req.kind == ExitRequestKind.emergency && r == ExitResponseKind.release;
    exitRequests[requestId] = ExitRequest(
      id: req.id,
      kind: req.kind,
      status: approved ? ExitRequestStatus.approved : req.status,
      expiresAt: req.expiresAt,
      responses: [
        ...req.responses,
        ExitResponse(member: member, response: r, createdAt: DateTime.now()),
      ],
      sessionId: req.sessionId,
      ownerId: req.ownerId,
      reason: req.reason,
    );
  }

  void _enter(String? call) {
    if (offline) throw const SocketException('offline');
    if (call != null) calls.add(call);
  }

  @override
  Future<Profile?> myProfile() async {
    _enter(null);
    return me;
  }

  @override
  Future<Profile> claimUsername(String username, {String? displayName}) async {
    _enter('claim:$username');
    final p = Profile(
      userId: me?.userId ?? 'me',
      username: username.trim().toLowerCase(),
      displayName: displayName,
      discoverableByEmail: me?.discoverableByEmail ?? true,
    );
    me = p;
    return p;
  }

  @override
  Future<void> setDiscoverable(bool value) async {
    _enter('discoverable:$value');
    final p = me;
    if (p != null) {
      me = Profile(
        userId: p.userId,
        username: p.username,
        displayName: p.displayName,
        discoverableByEmail: value,
      );
    }
  }

  @override
  Future<List<Profile>> search(String query) async {
    _enter('search:$query');
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    return users.values
        .where(
          (p) =>
              p.username.contains(q) ||
              (p.displayName?.toLowerCase().contains(q) ?? false),
        )
        .toList();
  }

  @override
  Future<Profile?> profileByUsername(String username) async {
    _enter('profile:$username');
    return users[username.trim().toLowerCase()];
  }

  @override
  Future<List<FriendEdge>> friendEdges() async {
    _enter(null);
    return List.of(edges);
  }

  @override
  Future<void> sendRequest(String userId) async {
    _enter('request:$userId');
  }

  @override
  Future<void> respond(String friendshipId, {required bool accept}) async {
    _enter('respond:$friendshipId:$accept');
    final i = edges.indexWhere((e) => e.id == friendshipId);
    if (i < 0) return;
    if (accept) {
      edges[i] = edges[i].copyWith(status: FriendStatus.accepted);
    } else {
      edges.removeAt(i);
    }
  }

  @override
  Future<void> removeFriend(String userId) async {
    _enter('remove:$userId');
    edges.removeWhere((e) => e.other.userId == userId);
  }

  @override
  Future<void> block(String userId) async {
    _enter('block:$userId');
    edges.removeWhere((e) => e.other.userId == userId);
  }

  @override
  Future<void> unblock(String userId) async {
    _enter('unblock:$userId');
  }

  @override
  Future<void> report(
    String userId,
    String reason, {
    String? alertId,
    String? photoPath,
  }) async {
    _enter(
      alertId == null
          ? 'report:$userId:$reason'
          : 'report:$userId:$reason:$alertId:${photoPath ?? ''}',
    );
  }

  /// Texts that [isContentAllowed] rejects (lowercase substrings).
  final Set<String> blockedContent = {};

  @override
  Future<bool> isContentAllowed(String text) async {
    final t = text.toLowerCase();
    return !blockedContent.any(t.contains);
  }

  @override
  Future<List<Profile>> matchContacts(List<String> normalizedEmails) async {
    _enter('match:${normalizedEmails.length}');
    return List.of(matchResults);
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
    _enter('start:$sessionId');
    lastStartStake = stake;
    lastStartMemberIds = List.of(memberIds);
    lastStartTaskTitle = taskTitle;
    lastStartHideTaskName = hideTaskName;
    lastStartPlannedEndAt = plannedEndAt;
  }

  /// The pausedSeconds of the last endCrewSession call.
  int? lastPausedSeconds;

  @override
  Future<void> heartbeat(String sessionId) async {
    _enter('heartbeat:$sessionId');
  }

  @override
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
  }) async {
    lastPausedSeconds = pausedSeconds;
    final tag = switch (reason) {
      null => completed ? 'completed' : 'early',
      CrewEndReason.completed => 'completed',
      CrewEndReason.earlyExit => 'early',
      CrewEndReason.approvedExit => 'approved',
      CrewEndReason.interrupted => 'interrupted',
    };
    _enter('end:$sessionId:$tag');
    lastEndedAt = endedAt;
  }

  @override
  Future<List<QuitAlert>> alerts() async {
    _enter(null);
    final list = List.of(alertList)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<QuitAlert?> alert(String id) async {
    _enter(null);
    for (final a in alertList) {
      if (a.id == id) return a;
    }
    return null;
  }

  @override
  Future<List<Reaction>> reactions(String alertId) async {
    _enter(null);
    return List.of(reactionsByAlert[alertId] ?? const []);
  }

  @override
  Future<void> react(String alertId, ReactionKey key) async {
    _enter('react:$alertId:${key.wire}');
    final self = me;
    if (self == null) return;
    final list = reactionsByAlert.putIfAbsent(alertId, () => []);
    list.removeWhere((r) => r.reactor.userId == self.userId);
    list.add(
      Reaction(
        alertId: alertId,
        reactor: self,
        key: key,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> uploadClownPhoto(String sessionId, List<int> bytes) async {
    _enter('upload:$sessionId');
    if (failUploads) throw const SocketException('upload failed');
    photos[sessionId] = bytes;
  }

  @override
  Future<String?> attachAlertPhoto(String sessionId) async {
    _enter('attach:$sessionId');
    return photos.containsKey(sessionId) ? 'alert-$sessionId' : null;
  }

  @override
  Future<String?> clownPhotoUrl(String path) async {
    _enter('photoUrl:$path');
    return null;
  }

  @override
  Future<void> setTimezone(String timezone) async {
    _enter('tz:$timezone');
    this.timezone = timezone;
  }

  // The server default: sharing is opt-in.
  bool share = false;

  @override
  Future<bool> shareDayResults() async {
    _enter(null);
    return share;
  }

  @override
  Future<void> setShareDayResults(bool value) async {
    _enter('share:$value');
    share = value;
  }

  @override
  Future<List<DayResult>> dayResults(
    List<String> userIds, {
    required DateTime since,
  }) async {
    _enter(null);
    final ids = userIds.toSet();
    return [
      for (final r in dayResultList)
        if (ids.contains(r.userId) && !r.date.isBefore(since)) r,
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// The ledger rows of the signed-in user.
  List<DayLedgerEntry> ledger = [];

  @override
  Future<List<DayLedgerEntry>> myDayTaskLedger({required DateTime date}) async {
    _enter(null);
    final d = DateTime(date.year, date.month, date.day);
    return [for (final e in ledger) if (e.date == d) e];
  }

  // -------------------------------------------------------------------------
  // Crew v2
  // -------------------------------------------------------------------------

  @override
  Future<ExitRequest> requestExit(String sessionId, ExitRequestKind kind,
      {String? reason}) async {
    _enter('requestExit:$sessionId:${kind.wire}');
    if (kind == ExitRequestKind.emergency && emergencyLeft <= 0) {
      throw StateError('emergency_limit');
    }
    final id = 'exit-${++_exitSeq}';
    final req = ExitRequest(
      id: id,
      kind: kind,
      status: ExitRequestStatus.pending,
      expiresAt: DateTime.now().add(kind == ExitRequestKind.emergency
          ? const Duration(minutes: 5)
          : const Duration(seconds: 60)),
      sessionId: sessionId,
      ownerId: me?.userId,
      reason: reason,
    );
    exitRequests[id] = req;
    return req;
  }

  @override
  Future<ExitRequest> respondExitRequest(
      String requestId, ExitResponseKind response) async {
    _enter('respondExit:$requestId:${response.wire}');
    final me = this.me;
    if (me != null) addExitResponse(requestId, me, response);
    return exitRequests[requestId]!;
  }

  @override
  Future<void> withdrawExitRequest(String requestId) async {
    _enter('withdrawExit:$requestId');
    final req = exitRequests[requestId];
    if (req == null) return;
    exitRequests[requestId] = ExitRequest(
      id: req.id,
      kind: req.kind,
      status: ExitRequestStatus.withdrawn,
      expiresAt: req.expiresAt,
      responses: req.responses,
      sessionId: req.sessionId,
      ownerId: req.ownerId,
      reason: req.reason,
    );
  }

  @override
  Future<ExitRequest?> exitRequestStatus(String requestId) async {
    _enter(null);
    return exitRequests[requestId];
  }

  @override
  Future<int> emergencyExitsLeft() async {
    _enter(null);
    return emergencyLeft;
  }

  @override
  Future<void> pauseCrewSession(String sessionId) async {
    _enter('pause:$sessionId');
  }

  @override
  Future<void> resumeCrewSession(String sessionId) async {
    _enter('resume:$sessionId');
  }

  @override
  Future<List<CrewStreak>> crewStreaks() async {
    _enter(null);
    return List.of(streakList);
  }

  @override
  Future<List<CrewActivity>> crewActivity() async {
    _enter(null);
    return List.of(activityList);
  }

  /// The crew sessions that [myCrewSession] returns, by session id.
  final Map<String, OwnCrewSession> ownCrewSessions = {};

  @override
  Future<OwnCrewSession?> myCrewSession(String sessionId) async {
    _enter(null);
    return ownCrewSessions[sessionId];
  }

  @override
  Future<List<StakePledge>> stakePledges() async {
    _enter(null);
    return List.of(pledgeList);
  }

  @override
  Future<void> markStakePaid(String pledgeId) async =>
      _enter('stakePaid:$pledgeId');

  @override
  Future<void> confirmStakePaid(String pledgeId) async =>
      _enter('stakeConfirm:$pledgeId');

  @override
  Future<void> forgiveStake(String pledgeId) async =>
      _enter('stakeForgive:$pledgeId');

  @override
  Future<SocialBadgeCounts> badgeCounts() async {
    _enter(null);
    return badges;
  }

  @override
  Future<void> markAlertsSeen() async {
    _enter('markAlertsSeen');
    badges = SocialBadgeCounts(
      incomingRequests: badges.incomingRequests,
      openExitRequests: badges.openExitRequests,
      crewInvites: badges.crewInvites,
    );
  }

  @override
  Future<List<CrewInvite>> crewInvites() async {
    _enter(null);
    return List.of(inviteList);
  }

  @override
  Future<CrewInviteAnswer> answerCrewInvite(
    String sessionId, {
    required bool accept,
    bool? referee,
  }) async {
    _enter('answerInvite:$sessionId:$accept:$referee');
    inviteList = [
      for (final i in inviteList)
        if (i.sessionId != sessionId) i,
    ];
    return nextAnswer ??
        CrewInviteAnswer(
          status: accept ? CrewRsvp.inCrew : CrewRsvp.declined,
          isReferee: referee != null,
          stakeState: referee == null
              ? CrewStakeState.none
              : (accept && referee
                  ? CrewStakeState.live
                  : CrewStakeState.declined),
        );
  }

  @override
  Future<void> leaveCrew(String sessionId) async {
    _enter('leaveCrew:$sessionId');
    activityList = [
      for (final a in activityList)
        if (a.sessionId != sessionId) a,
    ];
  }

  @override
  Future<CrewRsvps?> crewRsvps(String sessionId) async {
    _enter(null);
    return rsvpsBySession[sessionId];
  }

  @override
  Future<Map<String, FriendSettings>> friendSettings() async {
    _enter(null);
    return Map.of(friendSettingsById);
  }

  @override
  Future<void> setFriendSettings(
    String friendId,
    FriendSettings settings,
  ) async {
    _enter('friendSettings:$friendId:${settings.muted}:'
        '${settings.quitOnly}:${settings.neverReferee}');
    if (settings == FriendSettings.none) {
      friendSettingsById.remove(friendId);
    } else {
      friendSettingsById[friendId] = settings;
    }
  }

  @override
  Future<Set<String>> refereeOptOuts() async {
    _enter(null);
    return Set.of(refereeOptOutIds);
  }

  @override
  Future<bool> notifyFriendStruggles() async {
    _enter(null);
    return friendStruggles;
  }

  @override
  Future<void> setNotifyFriendStruggles(bool value) async {
    _enter('friendStruggles:$value');
    friendStruggles = value;
  }
}
