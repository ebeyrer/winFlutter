import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/today/today_controller.dart';
import '../features/today/today_models.dart';
import '../utils/ymd_utils.dart';
import 'assistant_matching.dart';
import 'assistant_models.dart';

class AssistantExecutionResult {
  const AssistantExecutionResult({
    required this.executedCount,
    required this.messages,
    required this.errors,
    this.pendingDeletes = const [],
  });

  final int executedCount;
  final List<String> messages;
  final List<String> errors;

  /// Deletes that the caller offers to undo. Call [PendingTaskDelete.commit]
  /// on each when the Undo snack bar closes, or [PendingTaskDelete.undo].
  final List<PendingTaskDelete> pendingDeletes;
}

typedef AssistantConfirm = Future<bool> Function(String title, String message);

class AssistantExecutor {
  const AssistantExecutor();

  static DateTime? _parseYmd(String ymd) => parseYmd(ymd);

  static String _ymd(DateTime dt) => formatYmd(dt);

  Future<AssistantExecutionResult> execute({
    required BuildContext context,
    required WidgetRef ref,
    required DateTime baseDate,
    required void Function(DateTime nextDate) onSelectDate,
    required List<AssistantCommand> commands,
    required AssistantConfirm confirm,
    bool alreadyPreviewed = false,
  }) async {
    final messages = <String>[];
    final errors = <String>[];

    final actionCount = commands
        .where((c) => c.kind != 'date.shift' && c.kind != 'date.set')
        .length;

    if (commands.isEmpty) {
      return const AssistantExecutionResult(
        executedCount: 0,
        messages: [],
        errors: [],
      );
    }

    // A delete needs no "Are you sure?": the caller offers Undo.
    if (!alreadyPreviewed && actionCount > 1) {
      final ok = await confirm(
        'Run assistant actions?',
        'This will run ${actionCount == 0 ? 1 : actionCount} action(s) for you.',
      );
      if (!ok) {
        return const AssistantExecutionResult(
          executedCount: 0,
          messages: [],
          errors: [],
        );
      }
    }

    var execDate = DateTime(baseDate.year, baseDate.month, baseDate.day);
    var executed = 0;
    final pendingDeletes = <PendingTaskDelete>[];

    for (final cmd in commands) {
      final ymd = _ymd(execDate);
      final today = ref.read(todayControllerProvider(ymd));
      final controller = ref.read(todayControllerProvider(ymd).notifier);

      try {
        switch (cmd) {
          case DateShiftCommand():
            execDate = execDate.add(Duration(days: cmd.days));
            onSelectDate(execDate);
            messages.add('Date set to ${_ymd(execDate)}');
            break;

          case DateSetCommand():
            final parsed = _parseYmd(cmd.ymd);
            if (parsed == null) {
              errors.add('Invalid date: ${cmd.ymd}');
              break;
            }
            execDate = DateTime(parsed.year, parsed.month, parsed.day);
            onSelectDate(execDate);
            messages.add('Date set to ${_ymd(execDate)}');
            break;

          case TaskCreateCommand():
            final type = switch (cmd.taskType) {
              AssistantTaskType.mustWin => TodayTaskType.mustWin,
              AssistantTaskType.niceToDo => TodayTaskType.niceToDo,
              null => TodayTaskType.mustWin,
            };
            final ok = await controller.addTask(title: cmd.title, type: type);
            if (!ok) {
              errors.add('Could not add task "${cmd.title}"');
              break;
            }
            executed++;
            messages.add('Added task: ${cmd.title}');
            break;

          case TaskSetCompletedCommand():
            final task = matchTaskByTitle(today.tasks, cmd.title);
            if (task == null) {
              errors.add('Task not found: "${cmd.title}" ($ymd)');
              break;
            }
            final ok =
                await controller.setTaskCompleted(task.id, cmd.completed);
            if (!ok) {
              errors.add('Could not update task "${task.title}"');
              break;
            }
            executed++;
            // Show the matched title. It can differ from the spoken words.
            messages.add(
              '${cmd.completed ? "Completed" : "Uncompleted"}: ${task.title}',
            );
            break;

          case TaskDeleteCommand():
            final task = matchTaskByTitle(today.tasks, cmd.title);
            if (task == null) {
              errors.add('Task not found: "${cmd.title}" ($ymd)');
              break;
            }
            // No "Are you sure?": the task goes now and the caller shows
            // Undo with the matched title, so the user sees which task went.
            final pending = await controller.deleteTaskWithUndo(task.id);
            if (pending == null) {
              errors.add('Task not found: "${cmd.title}" ($ymd)');
              break;
            }
            pendingDeletes.add(pending);
            executed++;
            messages.add('Deleted: ${task.title}');
            break;

          case HabitCreateCommand():
            final ok = await controller.addHabit(name: cmd.name);
            if (!ok) {
              errors.add('Could not add habit "${cmd.name}"');
              break;
            }
            executed++;
            messages.add('Added habit: ${cmd.name}');
            break;

          case HabitSetCompletedCommand():
            final habit = matchHabitByName(today.habits, cmd.name);
            if (habit == null) {
              errors.add('Habit not found: "${cmd.name}" ($ymd)');
              break;
            }
            final ok = await controller.setHabitCompleted(
              habitId: habit.id,
              completed: cmd.completed,
            );
            if (!ok) {
              errors.add('Could not update habit "${habit.name}"');
              break;
            }
            executed++;
            messages.add(
              '${cmd.completed ? "Completed" : "Uncompleted"} habit: ${habit.name}',
            );
            break;

          case ReflectionAppendCommand():
            final base = today.reflection.trimRight();
            final appended =
                base.isEmpty ? cmd.text : '$base\n${cmd.text}'.trimRight();
            await controller.setReflection(appended);
            executed++;
            messages.add('Updated reflection');
            break;

          case ReflectionSetCommand():
            await controller.setReflection(cmd.text);
            executed++;
            messages.add('Updated reflection');
            break;
        }
      } catch (_) {
        errors.add('Failed: ${cmd.kind} ($ymd)');
      }
    }

    return AssistantExecutionResult(
      executedCount: executed,
      messages: messages,
      errors: errors,
      pendingDeletes: pendingDeletes,
    );
  }
}
