import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/trackers/tracker_models.dart';
import '../../../ui/spacing.dart';
import '../../settings/trackers/trackers_controller.dart';
import '../today_trackers_controller.dart';

/// The trackers of the day [ymd] on the Today screen.
///
/// Tap an item to add one tally. Long-press an item, or tap the minus
/// button, to remove one tally. With no trackers, the card opens the
/// new-tracker editor.
class TodayTrackersCard extends ConsumerWidget {
  const TodayTrackersCard({super.key, required this.ymd});

  /// The day, as YYYY-MM-DD.
  final String ymd;

  static const trackersRoute = '/settings/trackers';

  /// The new-tracker editor in the Today tab. After a save, it returns
  /// to Today.
  static const newTrackerRoute = '/today/trackers/new';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = todayTrackersControllerProvider(ymd);
    final data = ref.watch(provider);

    // A tracker edit in Settings changes the list. Load the card again.
    ref.listen(trackersListProvider, (prev, next) {
      final before = prev?.valueOrNull;
      final after = next.valueOrNull;
      if (before != null && after != null && !identical(before, after)) {
        ref.invalidate(provider);
      }
    });

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (data.isLoading && data.trackers.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(AppSpace.s16),
          child: Center(
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    if (data.error != null && data.trackers.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Couldn’t load trackers.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              TextButton(
                onPressed: () => ref.invalidate(provider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (data.trackers.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No trackers yet', style: theme.textTheme.titleSmall),
              Gap.h4,
              Text(
                'Count small things each day, like glasses of water.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Gap.h12,
              OutlinedButton(
                onPressed: () => context.push(newTrackerRoute),
                child: const Text('Add a tracker'),
              ),
            ],
          ),
        ),
      );
    }

    final controller = ref.read(provider.notifier);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < data.trackers.length; i++) ...[
              if (i > 0) const Divider(height: AppSpace.s16),
              _TrackerSection(
                view: data.trackers[i],
                onAdd: (item) => controller.increment(
                  trackerId: data.trackers[i].tracker.id,
                  itemKey: item.key,
                ),
                onRemove: (item) => controller.decrement(
                  trackerId: data.trackers[i].tracker.id,
                  itemKey: item.key,
                ),
              ),
            ],
            if (data.error != null) ...[
              Gap.h8,
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: AppSpace.s16),
                child: Text(
                  'Couldn’t save the last change. Try again.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TrackerSection extends StatelessWidget {
  const _TrackerSection({
    required this.view,
    required this.onAdd,
    required this.onRemove,
  });

  final TodayTrackerView view;
  final ValueChanged<TrackerItem> onAdd;
  final ValueChanged<TrackerItem> onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.s16,
            AppSpace.s4,
            AppSpace.s16,
            AppSpace.s4,
          ),
          child: Text(
            view.tracker.name,
            style: theme.textTheme.titleSmall,
          ),
        ),
        for (final iv in view.items)
          _TrackerItemRow(
            view: iv,
            onAdd: () => onAdd(iv.item),
            onRemove: () => onRemove(iv.item),
          ),
      ],
    );
  }
}

class _TrackerItemRow extends StatelessWidget {
  const _TrackerItemRow({
    required this.view,
    required this.onAdd,
    required this.onRemove,
  });

  final TodayTrackerItemView view;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  static String _cadenceWord(TargetCadence? c) => switch (c) {
        TargetCadence.weekly => 'this week',
        TargetCadence.yearly => 'this year',
        _ => 'today',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = view.item;
    final hasTarget = item.hasTarget;
    final count = hasTarget ? view.progressCount : view.todayCount;
    final target = item.targetValue ?? 0;
    final reached = hasTarget && count >= target;
    final countText = hasTarget ? '$count/$target' : '$count';
    final semanticsValue = hasTarget
        ? '$count of $target ${_cadenceWord(item.targetCadence)}'
        : '$count today';

    return Semantics(
      container: true,
      button: true,
      label: item.description,
      value: semanticsValue,
      hint: 'Tap to add one. Long-press to remove one.',
      onTap: () {
        HapticFeedback.selectionClick();
        onAdd();
      },
      onLongPress: () {
        HapticFeedback.selectionClick();
        onRemove();
      },
      excludeSemantics: true,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onAdd();
        },
        onLongPress: () {
          HapticFeedback.selectionClick();
          onRemove();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.s16,
            vertical: AppSpace.s4,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: Text(
                  item.emoji,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Gap.w8,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.description, style: theme.textTheme.bodyLarge),
                    if (hasTarget)
                      Text(
                        'Target ${_cadenceWord(item.targetCadence)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                countText,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: reached ? scheme.primary : scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Gap.w4,
              IconButton(
                tooltip: 'Remove one',
                onPressed: view.todayCount > 0
                    ? () {
                        HapticFeedback.selectionClick();
                        onRemove();
                      }
                    : null,
                icon: const Icon(Icons.remove),
              ),
              IconButton(
                tooltip: 'Add one',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onAdd();
                },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
