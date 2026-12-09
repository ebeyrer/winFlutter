import 'package:flutter/material.dart';

import '../../assistant/assistant_matching.dart';
import '../../assistant/assistant_models.dart';
import '../../features/today/today_models.dart';
import '../../utils/ymd_utils.dart';
import '../spacing.dart';

/// Returns the tasks of the day [ymd] (format yyyy-MM-dd).
typedef AssistantTasksForYmd = List<TodayTask> Function(String ymd);

/// Returns the habits of the day [ymd] (format yyyy-MM-dd).
typedef AssistantHabitsForYmd = List<TodayHabit> Function(String ymd);

/// Example voice commands. The help sheet shows them.
const List<(String, String)> kVoiceCommandExamples = [
  ('Add a task', '“Add task call the bank”'),
  ('Add a Nice-to-Do task', '“Add nice to do task wash the car”'),
  ('Complete a task', '“Complete task call the bank”'),
  ('Delete a task', '“Delete task call the bank”'),
  ('Add a habit', '“Add habit read 10 pages”'),
  ('Complete a habit', '“Complete habit read”'),
  ('Add to the reflection', '“Note: the demo went well”'),
  ('Replace the reflection', '“Set reflection: a calm day”'),
  ('Go to a date', '“Tomorrow”, “Yesterday” or “2026-03-14”'),
  ('Act on a different day', '“Tomorrow add task pay rent”'),
];

/// Shows a sheet with example voice commands.
Future<void> showVoiceCommandHelp(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final theme = Theme.of(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.s16,
            0,
            AppSpace.s16,
            AppSpace.s16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Voice commands',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              Gap.h8,
              Text(
                'Tap the mic and say a command. You see a preview before '
                'anything changes.',
                style: theme.textTheme.bodyMedium,
              ),
              Gap.h12,
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (label, example) in kVoiceCommandExamples)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(label),
                        subtitle: Text(example),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class AssistantPreviewSheet extends StatelessWidget {
  const AssistantPreviewSheet({
    super.key,
    required this.baseDate,
    required this.say,
    required this.commands,
    this.transcript,
    this.tasksForYmd,
    this.habitsForYmd,
  });

  final DateTime baseDate;
  final String? say;
  final List<AssistantCommand> commands;

  /// The words that the app heard.
  final String? transcript;

  /// When set, the sheet shows the existing task or habit that each command
  /// matches. The match can be a part of the title, so the user must see it.
  final AssistantTasksForYmd? tasksForYmd;
  final AssistantHabitsForYmd? habitsForYmd;

  static String _ymd(DateTime dt) => formatYmd(dt);

  static DateTime? _parseYmd(String ymd) => parseYmd(ymd);

  static String _taskTypeLabel(AssistantTaskType? t) {
    return switch (t) {
      AssistantTaskType.mustWin => 'Must-Win',
      AssistantTaskType.niceToDo => 'Nice-to-Do',
      null => 'Must-Win',
    };
  }

  /// Returns a row for a command that acts on an existing item.
  ///
  /// [verb] is for example "Complete". [matched] is the title of the item
  /// that the command will change, or null if no item matches.
  static _PreviewRow _matchedRow({
    required IconData icon,
    required String verb,
    required String noun,
    required String query,
    required String? matched,
    required bool canLookUp,
    required String ymd,
    bool isDestructive = false,
  }) {
    if (!canLookUp) {
      return _PreviewRow(
        icon: icon,
        title: '$verb $noun',
        subtitle: '“$query” ($ymd)',
        isDestructive: isDestructive,
      );
    }
    if (matched == null) {
      return _PreviewRow(
        icon: Icons.error_outline,
        title: '$verb $noun: no match',
        subtitle: 'No $noun matches “$query” ($ymd)',
        isError: true,
      );
    }
    if (isExactMatch(matched, query)) {
      return _PreviewRow(
        icon: icon,
        title: '$verb: $matched',
        subtitle: ymd,
        isDestructive: isDestructive,
      );
    }
    // Part match: show the matched title and the spoken words.
    return _PreviewRow(
      icon: icon,
      title: '$verb: $matched',
      subtitle: 'Closest match for “$query” ($ymd). Check that it is correct.',
      isDestructive: isDestructive,
      isWarning: true,
    );
  }

  List<_PreviewRow> _buildRows() {
    final rows = <_PreviewRow>[];
    var execDate = DateTime(baseDate.year, baseDate.month, baseDate.day);

    for (final cmd in commands) {
      switch (cmd) {
        case DateShiftCommand():
          execDate = execDate.add(Duration(days: cmd.days));
          rows.add(
            _PreviewRow(
              icon: Icons.calendar_month,
              title: 'Set date',
              subtitle: _ymd(execDate),
            ),
          );
          break;

        case DateSetCommand():
          final parsed = _parseYmd(cmd.ymd);
          if (parsed == null) {
            rows.add(
              _PreviewRow(
                icon: Icons.error_outline,
                title: 'Invalid date',
                subtitle: cmd.ymd,
                isError: true,
              ),
            );
            break;
          }
          execDate = DateTime(parsed.year, parsed.month, parsed.day);
          rows.add(
            _PreviewRow(
              icon: Icons.calendar_month,
              title: 'Set date',
              subtitle: _ymd(execDate),
            ),
          );
          break;

        case TaskCreateCommand():
          rows.add(
            _PreviewRow(
              icon: Icons.add_task,
              title: 'Add ${_taskTypeLabel(cmd.taskType)} task',
              subtitle: '“${cmd.title}” (${_ymd(execDate)})',
            ),
          );
          break;

        case TaskSetCompletedCommand():
          final ymd = _ymd(execDate);
          final lookup = tasksForYmd;
          rows.add(
            _matchedRow(
              icon: cmd.completed
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked,
              verb: cmd.completed ? 'Complete' : 'Uncomplete',
              noun: 'task',
              query: cmd.title,
              matched: lookup == null
                  ? null
                  : matchTaskByTitle(lookup(ymd), cmd.title)?.title,
              canLookUp: lookup != null,
              ymd: ymd,
            ),
          );
          break;

        case TaskDeleteCommand():
          final ymd = _ymd(execDate);
          final lookup = tasksForYmd;
          rows.add(
            _matchedRow(
              icon: Icons.delete_outline,
              verb: 'Delete',
              noun: 'task',
              query: cmd.title,
              matched: lookup == null
                  ? null
                  : matchTaskByTitle(lookup(ymd), cmd.title)?.title,
              canLookUp: lookup != null,
              ymd: ymd,
              isDestructive: true,
            ),
          );
          break;

        case HabitCreateCommand():
          rows.add(
            _PreviewRow(
              icon: Icons.add,
              title: 'Add habit',
              subtitle: '“${cmd.name}”',
            ),
          );
          break;

        case HabitSetCompletedCommand():
          final ymd = _ymd(execDate);
          final lookup = habitsForYmd;
          rows.add(
            _matchedRow(
              icon: cmd.completed
                  ? Icons.check_circle
                  : Icons.radio_button_unchecked,
              verb: cmd.completed ? 'Complete' : 'Uncomplete',
              noun: 'habit',
              query: cmd.name,
              matched: lookup == null
                  ? null
                  : matchHabitByName(lookup(ymd), cmd.name)?.name,
              canLookUp: lookup != null,
              ymd: ymd,
            ),
          );
          break;

        case ReflectionAppendCommand():
          rows.add(
            _PreviewRow(
              icon: Icons.note_add_outlined,
              title: 'Add to reflection (${_ymd(execDate)})',
              subtitle: '“${cmd.text.trim()}”',
            ),
          );
          break;

        case ReflectionSetCommand():
          rows.add(
            _PreviewRow(
              icon: Icons.edit_note_outlined,
              title: 'Replace reflection (${_ymd(execDate)})',
              subtitle: cmd.text.trim().isEmpty
                  ? '(empty)'
                  : '“${cmd.text.trim()}”',
            ),
          );
          break;
      }
    }

    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _buildRows();
    final hasDestructive = rows.any((r) => r.isDestructive);
    final hasError = rows.any((r) => r.isError);
    final hasWarning = rows.any((r) => r.isWarning);
    final theme = Theme.of(context);
    final heard = (transcript ?? '').trim();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(
          left: AppSpace.s16,
          right: AppSpace.s16,
          top: AppSpace.s16,
          bottom: AppSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (heard.isNotEmpty) ...[
              Text(
                'You said',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              Gap.h4,
              Text(
                '“$heard”',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(fontStyle: FontStyle.italic),
              ),
              Gap.h12,
            ],
            Text(
              'Preview assistant actions',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if ((say ?? '').trim().isNotEmpty) ...[
              Gap.h8,
              Text(
                (say ?? '').trim(),
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (hasDestructive) ...[
              Gap.h12,
              Text(
                'Includes a delete — you’ll be asked to confirm before deleting.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (hasWarning) ...[
              Gap.h8,
              Text(
                'Some items are a closest match. Check the titles before you run.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.tertiary,
                ),
              ),
            ],
            if (hasError) ...[
              Gap.h8,
              Text(
                'Some items look invalid and may fail.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            Gap.h16,
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final r = rows[i];
                  final colorScheme = theme.colorScheme;
                  final iconColor = r.isError || r.isDestructive
                      ? colorScheme.error
                      : (r.isWarning ? colorScheme.tertiary : null);
                  return ListTile(
                    dense: true,
                    leading: Icon(r.icon, color: iconColor),
                    title: Text(
                      r.title,
                      style: r.isDestructive
                          ? theme.textTheme.bodyLarge?.copyWith(
                              color: colorScheme.error,
                              fontWeight: FontWeight.w700,
                            )
                          : null,
                    ),
                    subtitle: Text(
                      r.subtitle,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ),
            Gap.h16,
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                Gap.w12,
                Expanded(
                  child: FilledButton(
                    onPressed: rows.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(true),
                    child: const Text('Run'),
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

class _PreviewRow {
  const _PreviewRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.isDestructive = false,
    this.isError = false,
    this.isWarning = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isDestructive;
  final bool isError;

  /// True when the command matches only a part of an existing title.
  final bool isWarning;
}
