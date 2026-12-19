import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/tasks/all_tasks_models.dart';
import '../../../ui/spacing.dart';

/// A small banner that shows the count of old tasks to review.
class ZombieTaskAlertCard extends ConsumerWidget {
  const ZombieTaskAlertCard({
    super.key,
    required this.zombies,
    this.onOpen,
  });

  final List<AllTask> zombies;

  /// Runs when the user taps "Review" or the card.
  /// If null, the card opens `/tasks/cleanup`.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (zombies.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = zombies.length;
    final title =
        count == 1 ? '1 old task to review' : '$count old tasks to review';

    void openReview() {
      if (onOpen != null) {
        onOpen!();
      } else {
        context.go('/all-tasks/cleanup');
      }
    }

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: openReview,
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.s12,
          vertical: AppSpace.s8,
        ),
        child: Row(
          children: [
            Icon(
              Icons.history,
              size: 20,
              color: scheme.onSurface,
            ),
            Gap.w8,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  Text(
                    'Open for 3 days or more.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Gap.w8,
            TextButton(
              onPressed: openReview,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 36),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12),
              ),
              child: const Text('Review'),
            ),
          ],
        ),
      ),
    );
  }
}

