import 'dart:convert';

import 'package:flutter/foundation.dart';
import '../../utils/iterable_extensions.dart';

enum PomodoroPhase { focus, break_ }

enum PomodoroStatus { idle, running, paused }

@immutable
class PomodoroTimerState {
  const PomodoroTimerState({
    required this.phase,
    required this.status,
    required this.focusMinutes,
    required this.breakMinutes,
    this.startedAtMs,
    this.durationSeconds,
    this.pausedRemainingSeconds,
    this.completedFocusCount = 0,
    this.taskTitle,
  });

  final PomodoroPhase phase;
  final PomodoroStatus status;

  /// Preferred focus duration for the next run.
  final int focusMinutes;

  /// Preferred break duration for the next run.
  final int breakMinutes;

  /// Epoch millis. Only set when running.
  final int? startedAtMs;

  /// Only set when running (total duration for the current run).
  final int? durationSeconds;

  /// Only set when paused.
  final int? pausedRemainingSeconds;

  final int completedFocusCount;

  /// The task this focus run is for (from Today), or null.
  final String? taskTitle;

  static const Object _keep = Object();

  PomodoroTimerState copyWith({
    PomodoroPhase? phase,
    PomodoroStatus? status,
    int? focusMinutes,
    int? breakMinutes,
    int? startedAtMs,
    int? durationSeconds,
    int? pausedRemainingSeconds,
    int? completedFocusCount,
    Object? taskTitle = _keep,
  }) {
    return PomodoroTimerState(
      phase: phase ?? this.phase,
      status: status ?? this.status,
      focusMinutes: focusMinutes ?? this.focusMinutes,
      breakMinutes: breakMinutes ?? this.breakMinutes,
      startedAtMs: startedAtMs,
      durationSeconds: durationSeconds,
      pausedRemainingSeconds: pausedRemainingSeconds,
      completedFocusCount: completedFocusCount ?? this.completedFocusCount,
      taskTitle:
          identical(taskTitle, _keep) ? this.taskTitle : taskTitle as String?,
    );
  }

  /// The minutes the next run of the current phase lasts.
  int get selectedMinutes =>
      phase == PomodoroPhase.focus ? focusMinutes : breakMinutes;

  /// The time to show: the time left, or while idle the length of the next
  /// run ("25:00", not "0:00").
  Duration displayRemainingAt(DateTime now) => status == PomodoroStatus.idle
      ? Duration(minutes: selectedMinutes)
      : remainingAt(now);

  DateTime? get startedAt => startedAtMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(startedAtMs!, isUtc: false);

  DateTime? get endsAt {
    final s = startedAt;
    final d = durationSeconds;
    if (s == null || d == null) return null;
    return s.add(Duration(seconds: d));
  }

  Duration remainingAt(DateTime now) {
    if (status == PomodoroStatus.paused) {
      return Duration(
          seconds: (pausedRemainingSeconds ?? 0).clamp(0, 24 * 60 * 60),);
    }
    if (status != PomodoroStatus.running) return Duration.zero;
    final end = endsAt;
    if (end == null) return Duration.zero;
    final rem = end.difference(now);
    if (rem.isNegative) return Duration.zero;
    return rem;
  }

  double progressAt(DateTime now) {
    final total = durationSeconds ?? 0;
    if (total <= 0) return 0;
    final rem = remainingAt(now).inSeconds.clamp(0, total);
    return (total - rem) / total;
  }

  Map<String, Object?> toJson() => {
        'phase': phase.name,
        'status': status.name,
        'focusMinutes': focusMinutes,
        'breakMinutes': breakMinutes,
        'startedAtMs': startedAtMs,
        'durationSeconds': durationSeconds,
        'pausedRemainingSeconds': pausedRemainingSeconds,
        'completedFocusCount': completedFocusCount,
        if (taskTitle != null) 'taskTitle': taskTitle,
      };

  static PomodoroTimerState defaults() {
    return const PomodoroTimerState(
      phase: PomodoroPhase.focus,
      status: PomodoroStatus.idle,
      focusMinutes: 25,
      breakMinutes: 5,
      completedFocusCount: 0,
    );
  }

  static PomodoroTimerState? fromJson(Map<String, Object?> json) {
    final phaseRaw = (json['phase'] as String?) ?? '';
    final statusRaw = (json['status'] as String?) ?? '';
    final phase = PomodoroPhase.values
        .where((p) => p.name == phaseRaw)
        .cast<PomodoroPhase?>()
        .firstOrNull;
    final status = PomodoroStatus.values
        .where((s) => s.name == statusRaw)
        .cast<PomodoroStatus?>()
        .firstOrNull;
    if (phase == null || status == null) return null;

    final focusMinutes = (json['focusMinutes'] as num?)?.toInt();
    final breakMinutes = (json['breakMinutes'] as num?)?.toInt();
    if (focusMinutes == null || breakMinutes == null) return null;

    return PomodoroTimerState(
      phase: phase,
      status: status,
      focusMinutes: focusMinutes.clamp(1, 24 * 60),
      breakMinutes: breakMinutes.clamp(1, 60),
      startedAtMs: (json['startedAtMs'] as num?)?.toInt(),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      pausedRemainingSeconds: (json['pausedRemainingSeconds'] as num?)?.toInt(),
      completedFocusCount: ((json['completedFocusCount'] as num?)?.toInt() ?? 0)
          .clamp(0, 999999),
      taskTitle: json['taskTitle'] as String?,
    );
  }

  static PomodoroTimerState? fromJsonString(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    try {
      final decoded = jsonDecode(t);
      if (decoded is! Map) return null;
      return fromJson(decoded.cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }

  static String toJsonString(PomodoroTimerState state) =>
      jsonEncode(state.toJson());
}
