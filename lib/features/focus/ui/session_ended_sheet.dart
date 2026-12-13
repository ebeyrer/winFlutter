import 'package:flutter/material.dart';

import '../../../data/social/social_models.dart';
import '../../../ui/spacing.dart';

/// How a session ended by hand.
enum SessionEndedKind {
  /// Ended early with a crew: the crew was told.
  earlyWithCrew,

  /// The crew excused the user (approved emergency exit).
  excused,

  /// Ended early with no crew.
  solo,
}

/// The names in "Your crew (Alex, Sam) was told." At most 3 names.
String crewNamesText(List<Profile> crew) {
  final names = [for (final p in crew) p.label];
  if (names.length <= 3) return names.join(', ');
  return '${names.take(3).join(', ')} +${names.length - 3}';
}

/// The line of the result sheet.
String sessionEndedText(SessionEndedKind kind, List<Profile> crew) {
  switch (kind) {
    case SessionEndedKind.earlyWithCrew:
      final names = crewNamesText(crew);
      return names.isEmpty
          ? 'Session ended early. Your crew was told.'
          : 'Session ended early. Your crew ($names) was told.';
    case SessionEndedKind.excused:
      return 'Your crew excused you.';
    case SessionEndedKind.solo:
      return 'Session ended.';
  }
}

/// A short result after an end by hand (F24), so the user is not dropped
/// on the start card with no word.
Future<void> showSessionEndedSheet(
  BuildContext context, {
  required SessionEndedKind kind,
  List<Profile> crew = const [],
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final icon = switch (kind) {
        SessionEndedKind.earlyWithCrew => Icons.groups_outlined,
        SessionEndedKind.excused => Icons.volunteer_activism,
        SessionEndedKind.solo => Icons.stop_circle_outlined,
      };
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.s24,
          0,
          AppSpace.s24,
          AppSpace.s24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(icon, size: 48, color: scheme.primary),
            Gap.h12,
            Text(
              sessionEndedText(kind, crew),
              key: const Key('session_ended_text'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (kind == SessionEndedKind.earlyWithCrew) ...[
              Gap.h8,
              Text(
                'Start again when you are ready. Your next session counts.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            Gap.h24,
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    },
  );
}
