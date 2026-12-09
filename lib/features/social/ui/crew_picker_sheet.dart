import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/social/social_models.dart';
import '../../../data/social/social_providers.dart';
import '../../../platform/push/push_notification_service.dart';
import '../crew_preferences.dart';

/// The crew choice that the app uses for the next session.
///
/// [choice] only holds friends that are still accepted. If [filtered] is
/// true, the source choice held ids of people who are no longer friends.
class EffectiveCrew {
  const EffectiveCrew({required this.choice, required this.filtered});

  final CrewChoice choice;
  final bool filtered;
}

final _savedCrewProvider = FutureProvider.autoDispose<CrewChoice>((ref) {
  return ref.watch(crewPreferencesProvider).load();
});

/// The pending choice, or else the saved choice, without ex-friends.
final effectiveCrewProvider =
    Provider.autoDispose<AsyncValue<EffectiveCrew>>((ref) {
  final pending = ref.watch(pendingCrewChoiceProvider);
  final source = pending != null
      ? AsyncData<CrewChoice>(pending)
      : ref.watch(_savedCrewProvider);
  final friends = ref.watch(acceptedFriendsProvider);

  if (source.hasError) {
    return AsyncError(source.error!, source.stackTrace ?? StackTrace.empty);
  }
  if (friends.hasError) {
    return AsyncError(friends.error!, friends.stackTrace ?? StackTrace.empty);
  }
  final base = source.valueOrNull;
  final list = friends.valueOrNull;
  if (base == null || list == null) return const AsyncLoading();

  final friendIds = {for (final f in list) f.userId};
  final kept = [
    for (final id in base.memberIds)
      if (friendIds.contains(id)) id,
  ];
  return AsyncData(
    EffectiveCrew(
      choice: CrewChoice(memberIds: kept, hideTaskName: base.hideTaskName),
      filtered: kept.length != base.memberIds.length,
    ),
  );
});

/// Shows who will know if the user quits. A tap opens the crew picker.
class CrewRow extends ConsumerWidget {
  const CrewRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Demo mode has no repository. Then the row does not show.
    if (ref.watch(socialRepositoryProvider) == null) {
      return const SizedBox.shrink();
    }

    final profile = ref.watch(myProfileProvider);
    final crew = ref.watch(effectiveCrewProvider);

    if (profile.hasValue && profile.value == null) {
      return _row(
        context,
        'Set up a username to add a crew',
        () => context.push('/social/username'),
      );
    }

    final effective = crew.valueOrNull;
    if (effective == null || !profile.hasValue) {
      // Still loading, or a load failed. Show a neutral row.
      return _row(context, 'Crew', null);
    }

    if (effective.filtered) {
      // Replace the stale ids before the session starts.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ref.read(pendingCrewChoiceProvider.notifier).state = effective.choice;
      });
    }

    final n = effective.choice.memberIds.length;
    final text = switch (n) {
      0 => 'No crew. Quits stay private.',
      1 => '1 friend will know if you quit.',
      _ => '$n friends will know if you quit.',
    };
    return _row(context, text, () async {
      final choice = await CrewPickerSheet.show(context);
      if (choice == null) return;
      ref.read(pendingCrewChoiceProvider.notifier).state = choice;
    });
  }

  Widget _row(BuildContext context, String text, VoidCallback? onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.group_outlined),
      title: Text(text),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

/// A bottom sheet where the user picks the crew for one focus session.
class CrewPickerSheet extends ConsumerStatefulWidget {
  const CrewPickerSheet({super.key});

  /// Returns the new choice, or null if the user closes the sheet.
  static Future<CrewChoice?> show(BuildContext context) {
    return showModalBottomSheet<CrewChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const CrewPickerSheet(),
    );
  }

  @override
  ConsumerState<CrewPickerSheet> createState() => _CrewPickerSheetState();
}

class _CrewPickerSheetState extends ConsumerState<CrewPickerSheet> {
  // Set once from the current choice, after the data is loaded.
  Set<String>? _selected;
  bool? _hideTaskName;

  void _done(List<Profile> friends) {
    final ids = [
      for (final f in friends)
        if (_selected!.contains(f.userId)) f.userId,
    ];
    if (ids.isNotEmpty) {
      // Ask for push permission now. A failure must not break the Done action.
      try {
        unawaited(
          ref.read(pushNotificationServiceProvider).requestAlertPermission(),
        );
      } catch (_) {}
    }
    Navigator.of(context).pop(
      CrewChoice(memberIds: ids, hideTaskName: _hideTaskName ?? false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final friends = ref.watch(acceptedFriendsProvider);
    final crew = ref.watch(effectiveCrewProvider);
    final theme = Theme.of(context);

    final list = friends.valueOrNull;
    final effective = crew.valueOrNull;
    if (list == null || effective == null) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    _selected ??= effective.choice.memberIds.toSet();
    _hideTaskName ??= effective.choice.hideTaskName;

    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'You have no friends yet. Add a friend to build a crew.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.of(context).pop();
                router.push('/social/friends');
              },
              child: const Text('Find friends'),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final f in list)
                  CheckboxListTile(
                    value: _selected!.contains(f.userId),
                    title: Text(f.label),
                    subtitle: Text('@${f.username}'),
                    onChanged: (v) => setState(() {
                      if (v ?? false) {
                        _selected!.add(f.userId);
                      } else {
                        _selected!.remove(f.userId);
                      }
                    }),
                  ),
                SwitchListTile(
                  value: _hideTaskName ?? false,
                  title: const Text('Hide task name'),
                  onChanged: (v) => setState(() => _hideTaskName = v),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => _done(list),
                child: const Text('Done'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
