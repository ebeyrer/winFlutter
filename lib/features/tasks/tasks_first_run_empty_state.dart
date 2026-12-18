import 'package:flutter/material.dart';

import '../../ui/components/first_run_empty_state.dart';

/// The Tasks screen of a user with no tasks at all.
class TasksFirstRunEmptyState extends StatelessWidget {
  const TasksFirstRunEmptyState({super.key, required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return FirstRunEmptyState(
      key: const Key('tasks_first_run_empty'),
      icon: Icons.flag_outlined,
      title: 'Every task, in one place',
      description: 'What you add on Today, and anything for later, '
          'lands here.',
      points: const [
        FirstRunPoint(Icons.flag_outlined, 'Must-Wins decide the day.'),
        FirstRunPoint(
          Icons.add_task_rounded,
          'Nice-to-Dos are extra credit.',
        ),
        FirstRunPoint(
          Icons.event_outlined,
          'Give a task a date to plan ahead. Search and filter once the '
          'list grows.',
        ),
      ],
      ctaLabel: 'Add your first task',
      onCtaPressed: onAdd,
    );
  }
}
