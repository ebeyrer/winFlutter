import 'dart:convert';

import 'focus_friction.dart';

enum FocusSessionStatus {
  active,
  ended;
}

enum FocusSessionEndReason {
  completed,
  userEarlyExit,
  emergencyException,
  engineFailure,

  /// The crew excused the user (an approved emergency exit, crew v2 R17).
  /// It is not a failure.
  approvedExit,
}

class FocusSession {
  const FocusSession({
    required this.id,
    required this.policyId,
    required this.startedAt,
    required this.plannedEndAt,
    required this.status,
    this.friction,
    this.endedAt,
    this.endReason,
    required this.emergencyUnlocksUsed,
    this.pauseCount = 0,
    this.pausedAt,
    this.pausedSeconds = 0,
  });

  /// The longest time of one call pause (crew v2 R16).
  static const Duration maxPause = Duration(minutes: 10);

  /// The number of call pauses for one session (crew v2 R16).
  static const int maxPauses = 2;

  final String id;
  final String policyId;

  final DateTime startedAt;
  final DateTime plannedEndAt;

  final FocusSessionStatus status;

  /// Snapshot of the effective friction used when the session started.
  ///
  /// Back-compat: older persisted sessions may omit this; callers should fall
  /// back to the policy’s current friction.
  final FocusFrictionSettings? friction;
  final DateTime? endedAt;
  final FocusSessionEndReason? endReason;

  final int emergencyUnlocksUsed;

  /// The number of call pauses that this session used (crew v2 R16).
  final int pauseCount;

  /// The start of the call pause that runs now, or null.
  ///
  /// While a pause runs, [plannedEndAt] stays the same. The resume moves it
  /// by the pause time (at most [maxPause]).
  final DateTime? pausedAt;

  /// The call pause time of the pauses that ended (seconds, each at most
  /// [maxPause]). The crew end report sends it: the server credits at most
  /// this much pause (see [totalPausedSecondsAt]).
  final int pausedSeconds;

  bool get isActive => status == FocusSessionStatus.active;

  bool get isPaused => pausedAt != null;

  int get pausesLeft => (maxPauses - pauseCount).clamp(0, maxPauses);

  /// The time that the pause that runs now adds at [now].
  Duration pauseElapsed(DateTime now) {
    final p = pausedAt;
    if (p == null) return Duration.zero;
    final d = now.difference(p);
    if (d.isNegative) return Duration.zero;
    return d > maxPause ? maxPause : d;
  }

  /// The call pause time of the session at [now]: the ended pauses plus the
  /// pause that runs now.
  int totalPausedSecondsAt(DateTime now) =>
      pausedSeconds + pauseElapsed(now).inSeconds;

  /// The planned end at [now], with the pause that runs now.
  DateTime effectivePlannedEndAt(DateTime now) =>
      plannedEndAt.add(pauseElapsed(now));

  FocusSession copyWith({
    DateTime? plannedEndAt,
    int? emergencyUnlocksUsed,
    int? pauseCount,
    DateTime? pausedAt,
    bool clearPausedAt = false,
    int? pausedSeconds,
  }) =>
      FocusSession(
        id: id,
        policyId: policyId,
        startedAt: startedAt,
        plannedEndAt: plannedEndAt ?? this.plannedEndAt,
        status: status,
        friction: friction,
        endedAt: endedAt,
        endReason: endReason,
        emergencyUnlocksUsed: emergencyUnlocksUsed ?? this.emergencyUnlocksUsed,
        pauseCount: pauseCount ?? this.pauseCount,
        pausedAt: clearPausedAt ? null : (pausedAt ?? this.pausedAt),
        pausedSeconds: pausedSeconds ?? this.pausedSeconds,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'policyId': policyId,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'plannedEndAt': plannedEndAt.toUtc().toIso8601String(),
        'status': status.name,
        if (friction != null) 'friction': friction!.toJson(),
        if (endedAt != null) 'endedAt': endedAt!.toUtc().toIso8601String(),
        if (endReason != null) 'endReason': endReason!.name,
        'emergencyUnlocksUsed': emergencyUnlocksUsed,
        if (pauseCount > 0) 'pauseCount': pauseCount,
        if (pausedAt != null) 'pausedAt': pausedAt!.toUtc().toIso8601String(),
        if (pausedSeconds > 0) 'pausedSeconds': pausedSeconds,
      };

  static FocusSession fromJson(Map<String, Object?> json) => FocusSession(
        id: (json['id'] as String?) ?? '',
        policyId: (json['policyId'] as String?) ?? '',
        startedAt: _dt((json['startedAt'] as String?)) ?? DateTime.now(),
        plannedEndAt: _dt((json['plannedEndAt'] as String?)) ?? DateTime.now(),
        status: FocusSessionStatus.values.firstWhere(
          (s) => s.name == (json['status'] as String?),
          orElse: () => FocusSessionStatus.ended,
        ),
        friction: _friction(json['friction']),
        endedAt: _dt(json['endedAt'] as String?),
        endReason: FocusSessionEndReason.values
            .cast<FocusSessionEndReason?>()
            .firstWhere(
              (r) => r?.name == (json['endReason'] as String?),
              orElse: () => null,
            ),
        emergencyUnlocksUsed:
            (json['emergencyUnlocksUsed'] as num?)?.toInt() ?? 0,
        pauseCount: (json['pauseCount'] as num?)?.toInt() ?? 0,
        pausedAt: _dt(json['pausedAt'] as String?),
        pausedSeconds: (json['pausedSeconds'] as num?)?.toInt() ?? 0,
      );

  /// Times are stored as UTC instants, so a change of time zone between
  /// save and load keeps the real end. Older saves have no zone and parse
  /// as local time, as they did before.
  static DateTime? _dt(String? raw) =>
      raw == null ? null : DateTime.tryParse(raw)?.toLocal();

  static FocusFrictionSettings? _friction(Object? raw) {
    if (raw is Map<String, Object?>) {
      return FocusFrictionSettings.fromJson(raw);
    }
    if (raw is Map) {
      return FocusFrictionSettings.fromJson(raw.cast<String, Object?>());
    }
    return null;
  }

  static List<FocusSession> listFromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => FocusSession.fromJson(m.cast<String, Object?>()))
        .toList(growable: false);
  }

  static String listToJsonString(List<FocusSession> sessions) =>
      jsonEncode(sessions.map((s) => s.toJson()).toList(growable: false));
}
