import 'task.dart';

class TasksRepositoryUnset {
  const TasksRepositoryUnset();
}

const tasksRepositoryUnset = TasksRepositoryUnset();

abstract interface class TasksRepository {
  Future<List<Task>> listForDate({required String ymd});

  Future<Task> create({
    required String title,
    required TaskType type,
    required String ymd,
  });

  Future<Task> update({
    required String id,
    String? title,
    String? details,
    Object? goalYmd = tasksRepositoryUnset,
    String? starterStep,
    Object? estimatedMinutes = tasksRepositoryUnset,
    TaskType? type,

    /// YYYY-MM-DD
    String? ymd,
    bool? completed,
    bool? inProgress,
  });

  /// Moves the tasks with the given [ids] to the date [ymd] (YYYY-MM-DD) in
  /// one request. Thus all the tasks move, or no task moves.
  ///
  /// The move changes only incomplete tasks. If [fromYmd] is not null, it
  /// changes only the tasks that are on that date now.
  /// Returns the number of tasks that moved.
  Future<int> moveTasksToDate({
    required List<String> ids,
    required String ymd,
    String? fromYmd,
  });

  Future<void> delete({required String id});

  /// Permanently deletes a task (no undo).
  Future<void> hardDelete({required String id});

  /// Restores a soft-deleted task.
  Future<Task> restore({required String id});

  /// Returns true if soft delete is supported.
  Future<bool> supportsSoftDelete();
}
