import 'package:flutter/material.dart';

import '../../data/notes/note.dart';
import '../spacing.dart';

class NoteFilters extends StatelessWidget {
  const NoteFilters({
    super.key,
    required this.selectedType,
    required this.showPinned,
    required this.showArchived,
    required this.onTypeChanged,
    required this.onPinnedToggled,
    required this.onArchivedToggled,
  });

  final NoteType? selectedType;
  final bool showPinned;
  final bool showArchived;
  final ValueChanged<NoteType?> onTypeChanged;
  final ValueChanged<bool> onPinnedToggled;
  final ValueChanged<bool> onArchivedToggled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Filter',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Gap.h12,
            // Type filter
            Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              children: [
                for (final (value, label) in const [
                  (null, 'All'),
                  (NoteType.inbox, 'Inbox'),
                  (NoteType.note, 'Notes'),
                  (NoteType.project, 'Projects'),
                  (NoteType.daily, 'Daily'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: selectedType == value,
                    showCheckmark: false,
                    onSelected: (_) => onTypeChanged(value),
                  ),
              ],
            ),
            Gap.h12,
            // Pinned and Archived toggles
            Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              children: [
                FilterChip(
                  label: const Text('Pinned'),
                  selected: showPinned,
                  onSelected: onPinnedToggled,
                  avatar: Icon(
                    Icons.push_pin,
                    size: 16,
                    color: showPinned ? scheme.onSecondaryContainer : null,
                  ),
                ),
                FilterChip(
                  label: const Text('Archived'),
                  selected: showArchived,
                  onSelected: onArchivedToggled,
                  avatar: Icon(
                    Icons.archive,
                    size: 16,
                    color: showArchived ? scheme.onSecondaryContainer : null,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
