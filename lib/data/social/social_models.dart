// Models for friends, crews, quit alerts and reactions.

final RegExp _usernameRegex = RegExp(r'^[a-z0-9_]{3,20}$');

/// Returns true if [s] is a valid username (3-20 characters, a-z, 0-9, _).
bool isValidUsername(String s) => _usernameRegex.hasMatch(s);

class Profile {
  const Profile({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.discoverableByEmail,
  });

  final String userId;
  final String username;
  final String? displayName;
  final bool discoverableByEmail;

  /// The name that the UI and the push messages show.
  String get label => displayName ?? '@$username';

  /// "@sam" when [label] is a display name, else null. A UI that shows
  /// [label] and this line never shows the handle twice.
  String? get handleLine {
    final name = displayName?.trim();
    return name == null || name.isEmpty ? null : '@$username';
  }

  factory Profile.fromJson(Map<String, dynamic> json) {
    return Profile(
      userId: json['user_id'] as String,
      username: json['username'] as String,
      displayName: json['display_name'] as String?,
      discoverableByEmail: (json['discoverable_by_email'] as bool?) ?? true,
    );
  }
}

enum FriendStatus { pending, accepted, declined }

class FriendEdge {
  const FriendEdge({
    required this.id,
    required this.other,
    required this.status,
    required this.incoming,
  });

  final String id;
  final Profile other;
  final FriendStatus status;

  /// True if the other user sent the request to me.
  final bool incoming;

  FriendEdge copyWith({FriendStatus? status}) => FriendEdge(
        id: id,
        other: other,
        status: status ?? this.status,
        incoming: incoming,
      );
}

enum AlertKind {
  earlyExit('early_exit'),
  wentDark('went_dark'),
  lostDay('lost_day'),

  /// A crash or a lost session (R15). Feed only, no push.
  interrupted('interrupted');

  const AlertKind(this.wire);

  final String wire;

  static AlertKind fromWire(String value) {
    return AlertKind.values.firstWhere(
      (k) => k.wire == value,
      orElse: () => throw ArgumentError('Unknown alert kind: $value'),
    );
  }
}

enum ReactionKey {
  clown('clown', 'Clown'),
  sadTrophy('sad_trophy', 'Sad trophy'),
  weak('weak', 'Weak'),
  facepalm('facepalm', 'Facepalm'),
  snail('snail', 'Snail'),
  yawn('yawn', 'Yawn'),
  skull('skull', 'Skull'),
  tryAgain('try_again', 'Try again');

  const ReactionKey(this.wire, this.label);

  final String wire;
  final String label;

  String get assetPath => 'assets/reactions/$wire.png';

  static ReactionKey fromWire(String value) {
    return ReactionKey.values.firstWhere(
      (k) => k.wire == value,
      orElse: () => throw ArgumentError('Unknown reaction key: $value'),
    );
  }
}

class QuitAlert {
  const QuitAlert({
    required this.id,
    required this.sessionId,
    required this.owner,
    required this.kind,
    required this.minutesLeft,
    required this.minutesIn,
    required this.taskTitle,
    required this.createdAt,
    this.day,
    this.mustWinsTotal,
    this.mustWinsDone,
    this.photoPath,
    this.escalationLevel = 1,
    this.photoExpiresAt,
  });

  final String id;

  /// Null for a lost-day alert.
  final String? sessionId;

  /// 1-3: the number of early exits of the owner in 7 days, capped (R14).
  final int escalationLevel;

  /// The clown photo expires at this time (R18). Null if no photo.
  final DateTime? photoExpiresAt;

  /// True if the alert had a photo that the server already deleted.
  bool photoExpiredAt(DateTime now) =>
      photoPath == null &&
      photoExpiresAt != null &&
      !now.isBefore(photoExpiresAt!);
  final Profile owner;
  final AlertKind kind;

  /// Null for a went-dark alert and a lost-day alert.
  final int? minutesLeft;

  /// Null for a lost-day alert.
  final int? minutesIn;

  /// Null if the owner hid the task name.
  final String? taskTitle;
  final DateTime createdAt;

  /// The lost date (local date of the owner). Only for a lost-day alert.
  final DateTime? day;
  final int? mustWinsTotal;
  final int? mustWinsDone;

  /// The path of the clown photo in the `clown-photos` bucket, or null.
  final String? photoPath;

  factory QuitAlert.fromJson(Map<String, dynamic> json, Profile owner) {
    final day = json['day'] as String?;
    return QuitAlert(
      id: json['id'] as String,
      sessionId: json['session_id'] as String?,
      owner: owner,
      kind: AlertKind.fromWire(json['kind'] as String),
      minutesLeft: json['minutes_left'] as int?,
      minutesIn: json['minutes_in'] as int?,
      taskTitle: json['task_title'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      day: day == null ? null : DateTime.parse(day),
      mustWinsTotal: json['must_wins_total'] as int?,
      mustWinsDone: json['must_wins_done'] as int?,
      photoPath: json['photo_path'] as String?,
      escalationLevel: (json['escalation_level'] as num?)?.toInt() ?? 1,
      photoExpiresAt: json['photo_expires_at'] == null
          ? null
          : DateTime.parse(json['photo_expires_at'] as String),
    );
  }
}

/// The settled result of one day of one user.
class DayResult {
  const DayResult({
    required this.userId,
    required this.date,
    required this.won,
    required this.mustWinsTotal,
    required this.mustWinsDone,
  });

  final String userId;

  /// The local date of the user, at midnight (no time zone meaning).
  final DateTime date;
  final bool won;
  final int mustWinsTotal;
  final int mustWinsDone;

  factory DayResult.fromJson(Map<String, dynamic> json) {
    final d = DateTime.parse(json['date'] as String);
    return DayResult(
      userId: json['user_id'] as String,
      date: DateTime(d.year, d.month, d.day),
      won: json['result'] == 'win',
      mustWinsTotal: json['must_wins_total'] as int,
      mustWinsDone: json['must_wins_done'] as int,
    );
  }
}

/// A Must-Win that left a past day before the server settled that day
/// (a row of `day_task_ledger`). The server counts it on that day.
class DayLedgerEntry {
  const DayLedgerEntry({
    required this.taskId,
    required this.date,
    required this.completed,
  });

  final String taskId;

  /// The local date that the Must-Win had, at midnight.
  final DateTime date;

  /// The completed value when the Must-Win left the day.
  final bool completed;

  factory DayLedgerEntry.fromJson(Map<String, dynamic> json) {
    final d = DateTime.parse(json['date'] as String);
    return DayLedgerEntry(
      taskId: json['task_id'] as String,
      date: DateTime(d.year, d.month, d.day),
      completed: json['completed'] as bool,
    );
  }

  Map<String, dynamic> toJson() {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return {'task_id': taskId, 'date': '$y-$m-$d', 'completed': completed};
  }
}

class Reaction {
  const Reaction({
    required this.alertId,
    required this.reactor,
    required this.key,
    required this.createdAt,
  });

  final String alertId;
  final Profile reactor;
  final ReactionKey key;
  final DateTime createdAt;

  factory Reaction.fromJson(Map<String, dynamic> json, Profile reactor) {
    return Reaction(
      alertId: json['alert_id'] as String,
      reactor: reactor,
      key: ReactionKey.fromWire(json['reaction_key'] as String),
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

// ---------------------------------------------------------------------------
// Crew v2 (docs/CREW_V2_SPEC.md)
// ---------------------------------------------------------------------------

/// How a crew session ended. The wire value goes to `end_crew_session`.
enum CrewEndReason {
  completed('completed'),
  earlyExit('early_exit'),

  /// The crew approved an emergency exit (R17). No alert, no streak reset.
  approvedExit('approved_exit'),

  /// A crash or a lost local session (R15).
  interrupted('interrupted');

  const CrewEndReason(this.wire);

  final String wire;
}

/// An optional money stake of a crew session (R11). The app never moves money.
class CrewStake {
  const CrewStake({
    required this.amountCents,
    required this.charity,
    required this.refereeId,
  });

  final int amountCents;
  final String charity;
  final String refereeId;

  static const int minCents = 100;
  static const int maxCents = 10000;

  bool get isValid =>
      amountCents >= minCents &&
      amountCents <= maxCents &&
      charity.trim().isNotEmpty &&
      charity.trim().length <= 80 &&
      refereeId.isNotEmpty;
}

enum ExitRequestKind {
  talkDown('talk_down'),
  emergency('emergency');

  const ExitRequestKind(this.wire);

  final String wire;

  static ExitRequestKind fromWire(String v) =>
      ExitRequestKind.values.firstWhere((k) => k.wire == v,
          orElse: () => throw ArgumentError('Unknown exit kind: $v'));
}

enum ExitRequestStatus {
  pending('pending'),
  withdrawn('withdrawn'),
  approved('approved'),
  expired('expired'),
  used('used');

  const ExitRequestStatus(this.wire);

  final String wire;

  static ExitRequestStatus fromWire(String v) =>
      ExitRequestStatus.values.firstWhere((k) => k.wire == v,
          orElse: () => throw ArgumentError('Unknown exit status: $v'));
}

enum ExitResponseKind {
  stay('stay'),
  release('release');

  const ExitResponseKind(this.wire);

  final String wire;

  static ExitResponseKind fromWire(String v) =>
      ExitResponseKind.values.firstWhere((k) => k.wire == v,
          orElse: () => throw ArgumentError('Unknown exit response: $v'));
}

class ExitResponse {
  const ExitResponse({
    required this.member,
    required this.response,
    required this.createdAt,
  });

  final Profile member;
  final ExitResponseKind response;
  final DateTime createdAt;
}

/// An exit request (talk-them-down R8 or emergency R17) with its answers.
class ExitRequest {
  const ExitRequest({
    required this.id,
    required this.kind,
    required this.status,
    required this.expiresAt,
    this.responses = const [],
    this.sessionId,
    this.ownerId,
    this.reason,
  });

  final String id;
  final ExitRequestKind kind;
  final ExitRequestStatus status;
  final DateTime expiresAt;
  final List<ExitResponse> responses;

  /// The crew session, if the json has it (the `exit_requests` row has it).
  final String? sessionId;

  /// The user who wants out, if the json has it.
  final String? ownerId;

  /// The reason of an emergency request, or null.
  final String? reason;

  int get stayCount =>
      responses.where((r) => r.response == ExitResponseKind.stay).length;
  int get releaseCount =>
      responses.where((r) => r.response == ExitResponseKind.release).length;

  /// Parses the json of `request_exit` (a row) or `exit_request_status`.
  factory ExitRequest.fromJson(Map<String, dynamic> json) {
    final raw = (json['responses'] as List?) ?? const [];
    return ExitRequest(
      id: json['id'] as String,
      kind: ExitRequestKind.fromWire(json['kind'] as String),
      status: ExitRequestStatus.fromWire(json['status'] as String),
      expiresAt: DateTime.parse(json['expires_at'] as String),
      sessionId: json['session_id'] as String?,
      ownerId: json['owner_id'] as String?,
      reason: json['reason'] as String?,
      responses: [
        for (final r in raw.cast<Map<String, dynamic>>())
          ExitResponse(
            member: Profile(
              userId: r['member_id'] as String,
              username: r['username'] as String,
              displayName: r['display_name'] as String?,
              discoverableByEmail: true,
            ),
            response: ExitResponseKind.fromWire(r['response'] as String),
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
      ],
    );
  }
}

/// The shared streak of me and one friend (R9).
class CrewStreak {
  const CrewStreak({
    required this.friend,
    required this.current,
    required this.best,
    this.brokenAt,
    this.brokenById,
  });

  final Profile friend;
  final int current;
  final int best;
  final DateTime? brokenAt;
  final String? brokenById;

  factory CrewStreak.fromJson(Map<String, dynamic> json) {
    final broken = json['broken_at'] as String?;
    return CrewStreak(
      friend: Profile(
        userId: json['friend_id'] as String,
        username: json['username'] as String,
        displayName: json['display_name'] as String?,
        discoverableByEmail: true,
      ),
      current: (json['current'] as num?)?.toInt() ?? 0,
      best: (json['best'] as num?)?.toInt() ?? 0,
      brokenAt: broken == null ? null : DateTime.parse(broken),
      brokenById: json['broken_by'] as String?,
    );
  }
}

/// An open crew session of a friend where I am a crew member.
class CrewActivity {
  const CrewActivity({
    required this.sessionId,
    required this.owner,
    required this.startedAt,
    required this.plannedEndAt,
    this.taskTitle,
    this.paused = false,
  });

  final String sessionId;
  final Profile owner;
  final DateTime startedAt;
  final DateTime plannedEndAt;
  final String? taskTitle;
  final bool paused;

  factory CrewActivity.fromJson(Map<String, dynamic> json) {
    return CrewActivity(
      sessionId: json['session_id'] as String,
      owner: Profile(
        userId: json['owner_id'] as String,
        username: json['username'] as String,
        displayName: json['display_name'] as String?,
        discoverableByEmail: true,
      ),
      startedAt: DateTime.parse(json['started_at'] as String),
      plannedEndAt: DateTime.parse(json['planned_end_at'] as String),
      taskTitle: json['task_title'] as String?,
      paused: (json['paused'] as bool?) ?? false,
    );
  }
}

/// My own crew session, as the server has it.
///
/// The Mac reads it to show the crew of a session that the iPhone runs.
class OwnCrewSession {
  const OwnCrewSession({
    required this.sessionId,
    required this.memberIds,
    required this.plannedEndAt,
    this.taskTitle,
    this.hideTaskName = false,
    this.stakeCents,
    this.stakeCharity,
    this.pausedAt,
    this.endedAt,
  });

  final String sessionId;
  final List<String> memberIds;
  final DateTime plannedEndAt;
  final String? taskTitle;
  final bool hideTaskName;
  final int? stakeCents;
  final String? stakeCharity;

  /// The start of the call pause that runs now, or null.
  final DateTime? pausedAt;
  final DateTime? endedAt;

  bool get isPaused => pausedAt != null;
  bool get hasStake => stakeCents != null && stakeCharity != null;

  factory OwnCrewSession.fromJson(Map<String, dynamic> json) {
    DateTime? dt(Object? v) =>
        v is String ? DateTime.parse(v).toLocal() : null;
    final members = json['crew_members'];
    return OwnCrewSession(
      sessionId: json['session_id'] as String,
      memberIds: [
        if (members is List)
          for (final m in members.cast<Map<String, dynamic>>())
            m['member_id'] as String,
      ],
      plannedEndAt: dt(json['planned_end_at']) ?? DateTime.now(),
      taskTitle: json['task_title'] as String?,
      hideTaskName: (json['hide_task_name'] as bool?) ?? false,
      stakeCents: (json['stake_cents'] as num?)?.toInt(),
      stakeCharity: json['stake_charity'] as String?,
      pausedAt: dt(json['paused_at']),
      endedAt: dt(json['ended_at']),
    );
  }
}

enum StakeStatus {
  owed('owed'),
  paidClaimed('paid_claimed'),
  confirmed('confirmed'),
  forgiven('forgiven');

  const StakeStatus(this.wire);

  final String wire;

  static StakeStatus fromWire(String v) =>
      StakeStatus.values.firstWhere((k) => k.wire == v,
          orElse: () => throw ArgumentError('Unknown stake status: $v'));
}

class StakePledge {
  const StakePledge({
    required this.id,
    required this.ownerId,
    required this.refereeId,
    required this.amountCents,
    required this.charity,
    required this.status,
    required this.createdAt,
    this.ownerUsername,
    this.refereeUsername,
  });

  final String id;
  final String ownerId;
  final String refereeId;
  final int amountCents;
  final String charity;
  final StakeStatus status;
  final DateTime createdAt;
  final String? ownerUsername;
  final String? refereeUsername;

  factory StakePledge.fromJson(Map<String, dynamic> json) {
    return StakePledge(
      id: json['id'] as String,
      ownerId: json['owner_id'] as String,
      refereeId: json['referee_id'] as String,
      amountCents: (json['amount_cents'] as num).toInt(),
      charity: json['charity'] as String,
      status: StakeStatus.fromWire(json['status'] as String),
      createdAt: DateTime.parse(json['created_at'] as String),
      ownerUsername: json['owner_username'] as String?,
      refereeUsername: json['referee_username'] as String?,
    );
  }
}

/// The counts behind the badge of the Crew tab (R6).
class SocialBadgeCounts {
  const SocialBadgeCounts({
    this.incomingRequests = 0,
    this.unseenAlerts = 0,
    this.openExitRequests = 0,
    this.crewInvites = 0,
  });

  static const SocialBadgeCounts zero = SocialBadgeCounts();

  final int incomingRequests;
  final int unseenAlerts;
  final int openExitRequests;

  /// Crew invites and referee questions that wait for my answer (R21, R22).
  final int crewInvites;

  int get total =>
      incomingRequests + unseenAlerts + openExitRequests + crewInvites;

  factory SocialBadgeCounts.fromJson(Map<String, dynamic> json) {
    int n(String k) => (json[k] as num?)?.toInt() ?? 0;
    return SocialBadgeCounts(
      incomingRequests: n('incoming_requests'),
      unseenAlerts: n('unseen_alerts'),
      openExitRequests: n('open_exit_requests'),
      crewInvites: n('crew_invites'),
    );
  }
}

/// My answer to a crew invite (R21).
enum CrewRsvp {
  invited('invited'),
  inCrew('in'),
  declined('declined');

  const CrewRsvp(this.wire);

  final String wire;

  static CrewRsvp fromWire(String? v) => CrewRsvp.values
      .firstWhere((k) => k.wire == v, orElse: () => CrewRsvp.invited);
}

/// The state of a session's stake (R22). [none]: the session has no stake.
enum CrewStakeState {
  none(null),
  pending('pending'),
  live('live'),
  declined('declined'),
  expired('expired');

  const CrewStakeState(this.wire);

  final String? wire;

  static CrewStakeState fromWire(String? v) => CrewStakeState.values
      .firstWhere((k) => k.wire == v, orElse: () => CrewStakeState.none);

  /// The referee said no, left, or did not answer in time.
  bool get isOff => this == declined || this == expired;
}

/// A friend's open session that waits for my answer: I am invited, or I am
/// the referee of a stake that waits (R21, R22).
class CrewInvite {
  const CrewInvite({
    required this.sessionId,
    required this.owner,
    required this.startedAt,
    required this.plannedEndAt,
    this.taskTitle,
    this.status = CrewRsvp.invited,
    this.isReferee = false,
    this.stakeCents,
    this.stakeCharity,
    this.stakeState = CrewStakeState.none,
    this.stakeAnswerBy,
  });

  final String sessionId;
  final Profile owner;
  final DateTime startedAt;
  final DateTime plannedEndAt;
  final String? taskTitle;
  final CrewRsvp status;
  final bool isReferee;
  final int? stakeCents;
  final String? stakeCharity;
  final CrewStakeState stakeState;
  final DateTime? stakeAnswerBy;

  /// The planned length in whole minutes.
  int get minutes => plannedEndAt.difference(startedAt).inMinutes;

  /// True if I must still say yes or no to the referee role.
  bool get asksReferee => isReferee && stakeState == CrewStakeState.pending;

  factory CrewInvite.fromJson(Map<String, dynamic> json) {
    final answerBy = json['stake_answer_by'] as String?;
    return CrewInvite(
      sessionId: json['session_id'] as String,
      owner: Profile(
        userId: json['owner_id'] as String,
        username: json['username'] as String,
        displayName: json['display_name'] as String?,
        discoverableByEmail: true,
      ),
      startedAt: DateTime.parse(json['started_at'] as String),
      plannedEndAt: DateTime.parse(json['planned_end_at'] as String),
      taskTitle: json['task_title'] as String?,
      status: CrewRsvp.fromWire(json['status'] as String?),
      isReferee: (json['is_referee'] as bool?) ?? false,
      stakeCents: (json['stake_cents'] as num?)?.toInt(),
      stakeCharity: json['stake_charity'] as String?,
      stakeState: CrewStakeState.fromWire(json['stake_status'] as String?),
      stakeAnswerBy: answerBy == null ? null : DateTime.parse(answerBy),
    );
  }
}

/// The server's answer to answer_crew_invite.
class CrewInviteAnswer {
  const CrewInviteAnswer({
    required this.status,
    this.isReferee = false,
    this.stakeState = CrewStakeState.none,
  });

  final CrewRsvp status;
  final bool isReferee;
  final CrewStakeState stakeState;

  factory CrewInviteAnswer.fromJson(Map<String, dynamic> json) {
    return CrewInviteAnswer(
      status: CrewRsvp.fromWire(json['status'] as String?),
      isReferee: (json['is_referee'] as bool?) ?? false,
      stakeState: CrewStakeState.fromWire(json['stake_status'] as String?),
    );
  }
}

/// One crew member's answer, as the session owner sees it.
class CrewMemberRsvp {
  const CrewMemberRsvp({
    required this.member,
    required this.status,
    this.isReferee = false,
  });

  final Profile member;
  final CrewRsvp status;
  final bool isReferee;
}

/// The answers to my session (owner view, R21, R22).
class CrewRsvps {
  const CrewRsvps({
    required this.sessionId,
    required this.members,
    this.stakeState = CrewStakeState.none,
  });

  final String sessionId;
  final List<CrewMemberRsvp> members;
  final CrewStakeState stakeState;

  int count(CrewRsvp status) => members.where((m) => m.status == status).length;

  factory CrewRsvps.fromJson(Map<String, dynamic> json) {
    final raw = json['members'];
    return CrewRsvps(
      sessionId: json['session_id'] as String,
      stakeState: CrewStakeState.fromWire(json['stake_status'] as String?),
      members: [
        if (raw is List)
          for (final m in raw.whereType<Map<String, dynamic>>())
            CrewMemberRsvp(
              member: Profile(
                userId: m['member_id'] as String,
                username: m['username'] as String,
                displayName: m['display_name'] as String?,
                discoverableByEmail: true,
              ),
              status: CrewRsvp.fromWire(m['status'] as String?),
              isReferee: (m['is_referee'] as bool?) ?? false,
            ),
      ],
    );
  }
}

/// My settings about one friend (R24). All false is the default.
class FriendSettings {
  const FriendSettings({
    this.muted = false,
    this.quitOnly = false,
    this.neverReferee = false,
  });

  static const FriendSettings none = FriendSettings();

  /// No pushes from this friend.
  final bool muted;

  /// Only tell me if they quit (no invites, reactions or answers).
  final bool quitOnly;

  /// This friend cannot make me the referee of a stake.
  final bool neverReferee;

  FriendSettings copyWith({bool? muted, bool? quitOnly, bool? neverReferee}) =>
      FriendSettings(
        muted: muted ?? this.muted,
        quitOnly: quitOnly ?? this.quitOnly,
        neverReferee: neverReferee ?? this.neverReferee,
      );

  @override
  bool operator ==(Object other) =>
      other is FriendSettings &&
      other.muted == muted &&
      other.quitOnly == quitOnly &&
      other.neverReferee == neverReferee;

  @override
  int get hashCode => Object.hash(muted, quitOnly, neverReferee);
}
