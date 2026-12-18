import 'package:flutter/material.dart';

import '../../ui/components/first_run_empty_state.dart';

/// The Notes screen of a user with no notes at all.
class NotesFirstRunEmptyState extends StatelessWidget {
  const NotesFirstRunEmptyState({super.key, required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return FirstRunEmptyState(
      key: const Key('notes_first_run_empty'),
      icon: Icons.edit_note_rounded,
      title: 'A home for your thinking',
      description: 'Catch an idea before it slips, plan a project, or keep '
          'a log of each day.',
      points: const [
        FirstRunPoint(Icons.inbox_outlined, 'Inbox for quick capture.'),
        FirstRunPoint(Icons.folder_outlined, 'Projects for bigger plans.'),
        FirstRunPoint(Icons.today_outlined, 'Daily for a note on each day.'),
      ],
      ctaLabel: 'Write a note',
      onCtaPressed: onAdd,
    );
  }
}
