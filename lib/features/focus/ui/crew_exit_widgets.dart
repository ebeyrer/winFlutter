import 'dart:io';

import 'package:flutter/material.dart';

import '../../../app/errors.dart'
    show isObjectionableContentError, objectionableContentMessage;
import '../../../data/social/social_models.dart';
import '../../../ui/spacing.dart';

/// Shared pieces of the crew exit flows (talk-down R8, emergency R17).

/// Returns the minutes that are left until [end], rounded up (30 s is 1 min).
int minutesLeftUntil(DateTime end, DateTime now) {
  final s = end.difference(now).inSeconds;
  if (s <= 0) return 0;
  // Whole minutes, rounded down, like the push ("12 min left").
  return s ~/ 60;
}

/// True if [e] is the `emergency_limit` error of `request_exit` (R17 cap).
bool isEmergencyLimitError(Object e) =>
    e.toString().contains('emergency_limit');

/// True if [e] is the `pause_limit` error of `pause_crew_session` (R16 cap).
bool isPauseLimitError(Object e) => e.toString().contains('pause_limit');

/// Friendly copy for the errors of the crew v2 RPCs. The server raises the
/// code as the exception message text (see docs/CREW_V2_SPEC.md).
String crewExitErrorMessage(Object e) {
  final text = e.toString();
  bool has(String code) => text.contains(code);
  if (has('emergency_limit')) return emergencyLimitText;
  if (has('pause_limit')) return 'No call pauses left in this session.';
  if (has('request_closed')) return 'This request is already over.';
  if (has('rate_limited')) {
    return 'You just asked your crew. Try again in 2 minutes.';
  }
  if (isObjectionableContentError(e)) return objectionableContentMessage(e);
  if (has('session_ended') || has('session_not_running')) {
    return 'This focus session is already over.';
  }
  if (has('session_not_found')) return 'This focus session was not found.';
  if (has('not_allowed')) return 'That is not allowed.';
  if (has('invalid_status')) return 'That is not possible right now.';
  if (e is SocketException ||
      has('SocketException') ||
      has('ClientException')) {
    return 'No connection. Try again.';
  }
  return 'Something went wrong. Try again.';
}

/// The copy when no emergency exit is left.
const String emergencyLimitText =
    'You have used all 3 emergency exits for the last 30 days. '
    'Each one comes back 30 days after you used it.';

/// The line with the number of emergency exits that are left.
String emergencyExitsLeftText(int left) {
  if (left <= 0) return 'No emergency exits left this month';
  return left == 1
      ? '1 emergency exit left this month'
      : '$left emergency exits left this month';
}

/// The answer of a crew member, as a short label.
String exitResponseLabel(ExitResponseKind? r) => switch (r) {
      ExitResponseKind.stay => 'Stay 💪',
      ExitResponseKind.release => 'Let go',
      null => 'waiting…',
    };

/// A round avatar with the first letter of [profile].
class CrewMemberAvatar extends StatelessWidget {
  const CrewMemberAvatar({super.key, required this.label, this.size = 36});

  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clean = label.startsWith('@') ? label.substring(1) : label;
    final letter = clean.isEmpty ? '?' : clean.characters.first.toUpperCase();
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: scheme.secondaryContainer,
      foregroundColor: scheme.onSecondaryContainer,
      child: Text(
        letter,
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: size * 0.42),
      ),
    );
  }
}

/// One crew member and their live answer.
class CrewAnswerRow extends StatelessWidget {
  const CrewAnswerRow({super.key, required this.label, required this.answer});

  final String label;
  final ExitResponseKind? answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (bg, fg) = switch (answer) {
      ExitResponseKind.stay => (
          scheme.primaryContainer,
          scheme.onPrimaryContainer
        ),
      ExitResponseKind.release => (
          scheme.surfaceContainerHighest,
          scheme.onSurfaceVariant,
        ),
      null => (Colors.transparent, scheme.onSurfaceVariant),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s4),
      child: Row(
        children: [
          CrewMemberAvatar(label: label),
          Gap.w12,
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Gap.w8,
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.s12,
              vertical: AppSpace.s4,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              exitResponseLabel(answer),
              style: theme.textTheme.labelLarge?.copyWith(
                color: fg,
                fontWeight: answer == null ? FontWeight.w400 : FontWeight.w700,
                fontStyle: answer == null ? FontStyle.italic : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A ring that counts down, with the number of seconds in the middle.
class CountdownRing extends StatelessWidget {
  const CountdownRing({
    super.key,
    required this.secondsLeft,
    required this.totalSeconds,
    this.size = 112,
    this.doneLabel = 'Time’s up',
  });

  final int secondsLeft;
  final int totalSeconds;
  final double size;
  final String doneLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = totalSeconds <= 0 ? 1 : totalSeconds;
    final value = (secondsLeft / total).clamp(0.0, 1.0);
    final done = secondsLeft <= 0;
    final m = secondsLeft ~/ 60;
    final s = secondsLeft % 60;
    final text = totalSeconds > 90
        ? '$m:${s.toString().padLeft(2, '0')}'
        : '$secondsLeft';
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            value: value,
            strokeWidth: 8,
            strokeCap: StrokeCap.round,
            backgroundColor: scheme.outlineVariant.withValues(alpha: 0.35),
            valueColor: AlwaysStoppedAnimation(scheme.primary),
          ),
          Center(
            child: done
                ? Text(
                    doneLabel,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        text,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (totalSeconds <= 90)
                        Text(
                          'seconds',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
