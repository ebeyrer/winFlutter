import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../ui/spacing.dart';

/// The save state of the daily reflection field.
enum ReflectionStatus {
  /// Not in the field, and nothing saved in this visit.
  idle,

  /// The field has the focus. The text saves when the user leaves it.
  editing,

  /// The text was saved when the user left the field.
  saved,
}

/// The line under the reflection field: what happens to the text, and a
/// Done button while the user types.
class ReflectionStatusRow extends StatelessWidget {
  const ReflectionStatusRow({
    super.key,
    required this.status,
    required this.onDone,
  });

  final ReflectionStatus status;
  final VoidCallback onDone;

  static String textFor(ReflectionStatus status) => switch (status) {
        ReflectionStatus.idle => 'Saves on its own when you leave the field.',
        ReflectionStatus.editing => 'Saves when you tap Done.',
        ReflectionStatus.saved => 'Saved',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppTokens.of(context);
    final saved = status == ReflectionStatus.saved;
    final color = saved ? tokens.win : theme.colorScheme.onSurfaceVariant;

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: kMotionShort,
              child: Row(
                key: ValueKey(status),
                children: [
                  if (saved) ...[
                    Icon(Icons.check_circle, size: 16, color: color),
                    Gap.w4,
                  ],
                  Flexible(
                    child: Text(
                      textFor(status),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: color,
                        fontWeight: saved ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (status == ReflectionStatus.editing)
            TextButton(onPressed: onDone, child: const Text('Done')),
        ],
      ),
    );
  }
}
