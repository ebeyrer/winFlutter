import 'all_tasks_models.dart';
import '../paginated_result.dart';

abstract interface class AllTasksRepository {
  Future<PaginatedResult<AllTask>> listAll({
    int limit = 50,
    String? cursor,
    String? fromYmd,
    String? throughYmd,
  });

  Future<void> setCompleted({
    required String ymd,
    required String taskId,
    required bool completed,
  });

  Future<void> setInProgress({
    required String ymd,
    required String taskId,
    required bool inProgress,
  });

  Future<void> moveToDate({
    required String fromYmd,
    required String toYmd,
    required String taskId,
    required bool resetCompleted,
  });

  /// Deletes the task [taskId] that is on the day [ymd].
  Future<void> delete({
    required String ymd,
    required String taskId,
  });
}

/// Reopen selected tasks in one update, including completed rows.
/// Morning rollover instead skips completed rows and keeps progress.
abstract interface class BulkTaskMover {
  Future<Set<String>> moveAndReopen(List<String> ids, String ymd);
}
