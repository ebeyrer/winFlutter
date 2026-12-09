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
  lostDay('lost_day');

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
  });

  final String id;

  /// Null for a lost-day alert.
  final String? sessionId;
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
