import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/auth.dart';
import '../../../app/linear_integration_controller.dart';
import '../../../app/theme.dart';
import '../../../data/linear/linear_issue_repository.dart';
import '../../../data/tasks/task_details_providers.dart';
import '../../../data/tasks/task_details_repository.dart';
import '../../../data/tasks/tasks_providers.dart';
import '../../../data/tasks/tasks_repository.dart';
import '../../score/day_ledger.dart';
import '../linear_task_helper.dart';
import '../today_models.dart';
import '../../../utils/ymd_utils.dart';
import '../today_date_label.dart';

/// A task delete that the user can still undo.
///
/// Call [undo] to bring the task back, or [commit] to finish the delete.
/// Call only one of them, once.
class PendingTaskDelete {
  const PendingTaskDelete({
    required this.task,
    required this.undo,
    required this.commit,
  });

  final TodayTask task;
  final Future<void> Function() undo;
  final Future<void> Function() commit;
}

/// How far back the comeback card looks for the last active day.
const int kComebackLookbackDays = 14;

/// The last active day before today that still has open tasks.
class ComebackDay {
  const ComebackDay({
    required this.ymd,
    required this.daysAgo,
    required this.openTasks,
  });

  /// YYYY-MM-DD.
  final String ymd;

  /// 1 for yesterday.
  final int daysAgo;

  final List<TodayTask> openTasks;

  /// True when the user missed one or more whole days since [ymd].
  bool get isReturning => daysAgo >= 2;
}

final todayTasksControllerProvider =
    StateNotifierProvider.family<TodayTasksController, TodayTasksState, String>(
        (ref, ymd) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final tasksRepo = ref.watch(tasksRepositoryProvider);
  final taskDetailsRepo = ref.watch(taskDetailsRepositoryProvider);
  final linearRepo = ref.watch(linearIssueRepositoryProvider);
  final recordLinearStatus =
      ref.read(linearIntegrationControllerProvider.notifier).recordSyncStatus;

  // Important: this must react to auth changes; otherwise Today can get stuck in
  // "local-only" mode if it initializes before Supabase session restoration.
  final auth = ref.watch(authIdentityProvider);
  final isSignedIn = tasksRepo != null && (auth?.isSignedIn ?? false);

  return TodayTasksController(
    prefs: prefs,
    userId: auth?.userId,
    ymd: ymd,
    tasksRepository: isSignedIn ? tasksRepo : null,
    taskDetailsRepository: taskDetailsRepo,
    linearIssueRepository: linearRepo,
    recordLinearSyncStatus: recordLinearStatus,
    onMovedOffDay: (fromYmd, moved) async {
      // With no server, record the moved Must-Wins on the device. With an
      // account, the server trigger records them.
      if (!isSignedIn) {
        await ref.read(localDayLedgerStoreProvider).recordLeave(fromYmd, moved);
      }
      ref.read(dayLedgerVersionProvider.notifier).state++;
    },
  );
});

class TodayTasksState {
  const TodayTasksState({
    required this.tasks,
    required this.updatingTaskIds,
    required this.isLoading,
    this.loadError = false,
  });

  final List<TodayTask> tasks;
  final Set<String> updatingTaskIds;
  final bool isLoading;
  final bool loadError;

  bool isTaskUpdating(String taskId) => updatingTaskIds.contains(taskId);

  TodayTasksState copyWith({
    List<TodayTask>? tasks,
    Set<String>? updatingTaskIds,
    bool? isLoading,
    bool? loadError,
  }) {
    return TodayTasksState(
      tasks: tasks ?? this.tasks,
      updatingTaskIds: updatingTaskIds ?? this.updatingTaskIds,
      isLoading: isLoading ?? this.isLoading,
      loadError: loadError ?? this.loadError,
    );
  }

  static const initial = TodayTasksState(
    tasks: [],
    updatingTaskIds: {},
    isLoading: false,
  );
}

class TodayTasksController extends StateNotifier<TodayTasksState> {
  TodayTasksController({
    required SharedPreferences prefs,
    String? userId,
    required String ymd,
    required TasksRepository? tasksRepository,
    required TaskDetailsRepository? taskDetailsRepository,
    required LinearIssueRepository? linearIssueRepository,
    required Future<void> Function({required DateTime at, String? error})
        recordLinearSyncStatus,
    Future<void> Function(String fromYmd, List<TodayTask> moved)?
        onMovedOffDay,
  })  : _onMovedOffDay = onMovedOffDay,
        _prefs = prefs,
        _cacheKey = userId == null ? null : 'tasks.cache.$userId.$ymd',
        _ymd = ymd,
        _tasksRepository = tasksRepository,
        _taskDetailsRepository = taskDetailsRepository,
        _linearIssueRepository = linearIssueRepository,
        _recordLinearSyncStatus = recordLinearSyncStatus,
        super(TodayTasksState.initial) {
    if (_isSupabaseMode) {
      state = state.copyWith(isLoading: true);
      unawaited(_loadTasksFromSupabase());
    } else {
      state = state.copyWith(tasks: _loadLocalTasks(), isLoading: false);
    }
  }

  final SharedPreferences _prefs;
  final String? _cacheKey;
  final String _ymd;
  final TasksRepository? _tasksRepository;
  final TaskDetailsRepository? _taskDetailsRepository;
  final LinearIssueRepository? _linearIssueRepository;
  final Future<void> Function({required DateTime at, String? error})
      _recordLinearSyncStatus;

  /// Called after a rollover moves tasks off [fromYmd]. The score uses it to
  /// keep the moved Must-Wins on that past day (the ledger).
  final Future<void> Function(String fromYmd, List<TodayTask> moved)?
      _onMovedOffDay;

  /// Calls [_onMovedOffDay]. An error does not stop the rollover.
  Future<void> _reportMovedOffDay(
    String fromYmd,
    List<TodayTask> moved,
  ) async {
    final hook = _onMovedOffDay;
    if (hook == null || moved.isEmpty) return;
    try {
      await hook(fromYmd, moved);
    } catch (e) {
      debugPrint('Ledger record failed: $e');
    }
  }

  static String _keyForLocalDay(String ymd) => 'today_day_$ymd';

  bool get _isSupabaseMode => _tasksRepository != null;

  String? _yesterdayYmd() {
    final parsed = DateTime.tryParse(_ymd);
    if (parsed == null) return null;
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    return formatYmd(shiftCalendarDays(day, -1));
  }

  List<TodayTask> _loadLocalTasks([String? key]) {
    final raw = _prefs.getString(key ?? _keyForLocalDay(_ymd));
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      return TodayDayData.fromJsonString(raw, fallbackYmd: _ymd).tasks;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveLocalTasks(List<TodayTask> tasks) async {
    final raw = _prefs.getString(_keyForLocalDay(_ymd));
    final current = (raw == null || raw.trim().isEmpty)
        ? TodayDayData.empty(_ymd)
        : TodayDayData.fromJsonString(raw, fallbackYmd: _ymd);

    final next = TodayDayData(
      ymd: _ymd,
      tasks: tasks,
      habits: current.habits,
      reflection: current.reflection,
      focusModeEnabled: current.focusModeEnabled,
      focusTaskId: current.focusTaskId,
      activeTimebox: current.activeTimebox,
    );
    await _prefs.setString(_keyForLocalDay(_ymd), next.toJsonString());
  }

  Future<void> _syncLinearTask({
    required String taskId,
    bool? completed,
    bool? inProgress,
  }) {
    return maybeSyncLinearTask(
      taskId: taskId,
      isSupabaseMode: _isSupabaseMode,
      localTasks: state.tasks,
      taskDetailsRepository: _taskDetailsRepository,
      linearIssueRepository: _linearIssueRepository,
      recordLinearSyncStatus: _recordLinearSyncStatus,
      completed: completed,
      inProgress: inProgress,
    );
  }

  /// Defensive normalization for UI invariants.
  ///
  /// - Completed tasks should never be in progress.
  TodayTask _normalizeTask(TodayTask t) {
    if (!t.completed) return t;
    return t.inProgress ? t.copyWith(inProgress: false) : t;
  }

  Future<void> _loadTasksFromSupabase() async {
    final repo = _tasksRepository;
    if (repo == null) return;
    try {
      final tasks = await repo.listForDate(ymd: _ymd);
      if (!mounted) return;
      state = state.copyWith(
        tasks: [for (final t in tasks) _normalizeTask(t)],
        isLoading: false,
        loadError: false,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        loadError: true,
        tasks: state.isLoading && _cacheKey != null
            ? _loadLocalTasks(_cacheKey)
            : state.tasks,
      );
      return;
    }
    if (_cacheKey != null) {
      try {
        await _prefs.setString(
          _cacheKey,
          TodayDayData.empty(_ymd).copyWith(tasks: state.tasks).toJsonString(),
        );
      } catch (_) {
        // Cache failure does not invalidate a successful server read.
      }
    }
  }

  /// Refresh tasks from Supabase.
  ///
  /// Called by [taskRealtimeSyncProvider] when a task change is detected
  /// from another device. This enables cross-device sync.
  Future<void> refreshTasks() async {
    if (!_isSupabaseMode) return;
    await _loadTasksFromSupabase();
  }

  Future<bool> addTask({
    required String title,
    required TodayTaskType type,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return false;

    String resolvedTitle = trimmed;
    String? resolvedNotes;
    final resolution = await resolveLinearTaskInput(
      input: trimmed,
      linearIssueRepository: _linearIssueRepository,
    );
    if (resolution != null) {
      resolvedTitle = resolution.title;
      resolvedNotes = resolution.notes;
    }

    if (_isSupabaseMode) {
      final repo = _tasksRepository!;
      final created = await repo.create(
        title: resolvedTitle,
        type: type,
        ymd: _ymd,
      );
      state = state.copyWith(tasks: [...state.tasks, _normalizeTask(created)]);

      if (resolvedNotes != null && resolvedNotes.trim().isNotEmpty) {
        try {
          final detailsRepo = _taskDetailsRepository;
          if (detailsRepo != null) {
            await detailsRepo.updateDetails(
                taskId: created.id, notes: resolvedNotes,);
          } else {
            await repo.update(id: created.id, details: resolvedNotes);
          }
        } catch (_) {
          // ignore: notes are a nice-to-have
        }
      }
      return true;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final id = '${nowMs}_${DateTime.now().microsecondsSinceEpoch}';
    final task = TodayTask(
      id: id,
      title: resolvedTitle,
      type: type,
      date: _ymd,
      completed: false,
      inProgress: false,
      details: resolvedNotes,
      createdAt: DateTime.fromMillisecondsSinceEpoch(nowMs),
    );
    final nextTasks = [...state.tasks, task];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
    return true;
  }

  void _rollbackTask(String taskId, TodayTasksState before) {
    if (!mounted) return;
    final original = before.tasks.where((t) => t.id == taskId).firstOrNull;
    state = state.copyWith(
      tasks: [
        for (final task in state.tasks)
          if (task.id == taskId && original != null) original else task,
      ],
      updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
    );
  }

  Future<bool> toggleTaskCompleted(String taskId) async {
    if (state.isTaskUpdating(taskId)) return false;

    final current = state.tasks.where((t) => t.id == taskId).toList();
    if (current.isEmpty) return false;

    final task = current.first;
    final nextCompleted = !task.completed;

    final optimisticTasks = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(
            completed: nextCompleted,
            inProgress: nextCompleted ? false : null,
          )
        else
          t,
    ];
    final previousState = state;
    state = state.copyWith(
      tasks: optimisticTasks,
      updatingTaskIds: {...state.updatingTaskIds, taskId},
    );

    try {
      if (_isSupabaseMode) {
        final updated = await _tasksRepository!.update(
          id: taskId,
          completed: nextCompleted,
          inProgress: nextCompleted ? false : null,
        );
        final reconciledTasks = [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ];
        state = state.copyWith(
          tasks: reconciledTasks,
          updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
        );
        unawaited(_syncLinearTask(taskId: taskId, completed: nextCompleted));
        return true;
      }

      await _saveLocalTasks(optimisticTasks);
      state = state.copyWith(
        updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
      );
      unawaited(_syncLinearTask(taskId: taskId, completed: nextCompleted));
      return true;
    } catch (_) {
      _rollbackTask(taskId, previousState);
      return false;
    }
  }

  Future<bool> setTaskCompleted(String taskId, bool completed) async {
    if (state.isTaskUpdating(taskId)) return false;

    final optimisticTasks = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(
            completed: completed,
            inProgress: completed ? false : null,
          )
        else
          t,
    ];
    final previousState = state;
    state = state.copyWith(
      tasks: optimisticTasks,
      updatingTaskIds: {...state.updatingTaskIds, taskId},
    );

    try {
      if (_isSupabaseMode) {
        final updated = await _tasksRepository!.update(
          id: taskId,
          completed: completed,
          inProgress: completed ? false : null,
        );
        final reconciledTasks = [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ];
        state = state.copyWith(
          tasks: reconciledTasks,
          updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
        );
        unawaited(_syncLinearTask(taskId: taskId, completed: completed));
        return true;
      }

      await _saveLocalTasks(optimisticTasks);
      state = state.copyWith(
        updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
      );
      unawaited(_syncLinearTask(taskId: taskId, completed: completed));
      return true;
    } catch (_) {
      _rollbackTask(taskId, previousState);
      return false;
    }
  }

  Future<bool> setTaskInProgress(String taskId, bool inProgress) async {
    if (state.isTaskUpdating(taskId)) return false;

    final optimisticTasks = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(
            inProgress: inProgress,
            completed: inProgress ? false : null,
          )
        else
          t,
    ];
    final previousState = state;
    state = state.copyWith(
      tasks: optimisticTasks,
      updatingTaskIds: {...state.updatingTaskIds, taskId},
    );

    try {
      if (_isSupabaseMode) {
        final updated = await _tasksRepository!.update(
          id: taskId,
          inProgress: inProgress,
          completed: inProgress ? false : null,
        );
        final reconciledTasks = [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ];
        state = state.copyWith(
          tasks: reconciledTasks,
          updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
        );
        unawaited(_syncLinearTask(taskId: taskId, inProgress: inProgress));
        return true;
      }

      await _saveLocalTasks(optimisticTasks);
      state = state.copyWith(
        updatingTaskIds: {...state.updatingTaskIds}..remove(taskId),
      );
      unawaited(_syncLinearTask(taskId: taskId, inProgress: inProgress));
      return true;
    } catch (_) {
      _rollbackTask(taskId, previousState);
      return false;
    }
  }

  Future<void> updateTaskTitle(String taskId, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;

    if (_isSupabaseMode) {
      final updated =
          await _tasksRepository!.update(id: taskId, title: trimmed);
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(title: trimmed) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> updateTaskStarterStep({
    required String taskId,
    required String starterStep,
  }) async {
    final trimmed = starterStep.trimRight();

    if (_isSupabaseMode) {
      final updated =
          await _tasksRepository!.update(id: taskId, starterStep: trimmed);
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(starterStep: trimmed) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> updateTaskEstimatedMinutes({
    required String taskId,
    required int? estimatedMinutes,
  }) async {
    if (_isSupabaseMode) {
      final updated = await _tasksRepository!
          .update(id: taskId, estimatedMinutes: estimatedMinutes);
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(estimatedMinutes: estimatedMinutes)
        else
          t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  static const int maxTaskDetailsChars = 2000;

  Future<void> updateTaskDetailsText({
    required String taskId,
    required String details,
  }) async {
    final trimmed = details.trim();
    if (trimmed.length > maxTaskDetailsChars) {
      throw const FormatException(
          'Details must be $maxTaskDetailsChars characters or less.',);
    }
    final next = trimmed.isEmpty ? null : trimmed;

    if (_isSupabaseMode) {
      final updated = await _tasksRepository!.update(
        id: taskId,
        details: trimmed,
      );
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(details: next) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> moveTaskType(String taskId, TodayTaskType type) async {
    if (_isSupabaseMode) {
      final updated = await _tasksRepository!.update(
        id: taskId,
        type: type,
      );
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(type: type) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> deleteTask(String taskId) async {
    if (_isSupabaseMode) {
      await _tasksRepository!.delete(id: taskId);
      state = state.copyWith(
        tasks: state.tasks.where((t) => t.id != taskId).toList(),
      );
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId)
          t.copyWith(deletedAt: DateTime.fromMillisecondsSinceEpoch(nowMs))
        else
          t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  /// Deletes a task so that an Undo snack bar can bring it back.
  ///
  /// On the device, the task is soft-deleted now and Undo restores it. The
  /// server keeps no deleted rows, so there the task is only hidden now; the
  /// delete is sent by [PendingTaskDelete.commit] when the snack bar closes.
  /// Returns null if the task is not in the list.
  Future<PendingTaskDelete?> deleteTaskWithUndo(String taskId) async {
    final index = state.tasks.indexWhere((t) => t.id == taskId);
    if (index < 0) return null;
    final task = state.tasks[index];

    if (!_isSupabaseMode) {
      await deleteTask(taskId);
      return PendingTaskDelete(
        task: task,
        undo: () => restoreTask(taskId),
        commit: () async {},
      );
    }

    void unhide() {
      if (state.tasks.any((t) => t.id == taskId)) return;
      final next = [...state.tasks];
      next.insert(index.clamp(0, next.length), task);
      state = state.copyWith(tasks: next);
    }

    state = state.copyWith(
      tasks: state.tasks.where((t) => t.id != taskId).toList(),
    );
    return PendingTaskDelete(
      task: task,
      undo: () async => unhide(),
      commit: () async {
        try {
          await _tasksRepository!.delete(id: taskId);
        } catch (_) {
          // Not deleted: show the task again.
          unhide();
          rethrow;
        }
      },
    );
  }

  Future<void> hardDeleteTask(String taskId) async {
    if (_isSupabaseMode) {
      await _tasksRepository!.hardDelete(id: taskId);
      state = state.copyWith(
        tasks: state.tasks.where((t) => t.id != taskId).toList(),
      );
      return;
    }

    final nextTasks = state.tasks.where((t) => t.id != taskId).toList();
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> restoreTask(String taskId) async {
    if (_isSupabaseMode) {
      final restored = await _tasksRepository!.restore(id: taskId);
      state = state.copyWith(tasks: [...state.tasks, _normalizeTask(restored)]);
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(deletedAt: null) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  Future<void> setTaskGoalDate(String taskId, String? goalYmd) async {
    if (_isSupabaseMode) {
      final repo = _tasksRepository;
      if (repo == null) return;
      final updated = await repo.update(id: taskId, goalYmd: goalYmd);
      state = state.copyWith(
        tasks: [
          for (final t in state.tasks)
            if (t.id == taskId) _normalizeTask(updated) else t,
        ],
      );
      return;
    }

    final nextTasks = [
      for (final t in state.tasks)
        if (t.id == taskId) t.copyWith(goalDate: goalYmd) else t,
    ];
    state = state.copyWith(tasks: nextTasks);
    await _saveLocalTasks(nextTasks);
  }

  /// Returns the tasks of [ymd], or null if they cannot load.
  ///
  /// - Supabase mode: queries the tasks of that date from the DB.
  /// - Local/demo mode: reads the cached day JSON from SharedPreferences.
  Future<List<TodayTask>?> _tasksOn(String ymd) async {
    if (_isSupabaseMode) {
      final repo = _tasksRepository;
      if (repo == null) return null;
      try {
        final tasks = await repo.listForDate(ymd: ymd);
        return [for (final t in tasks) _normalizeTask(t)];
      } catch (_) {
        return null;
      }
    }
    final raw = _prefs.getString(_keyForLocalDay(ymd));
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      return TodayDayData.fromJsonString(raw, fallbackYmd: ymd).tasks;
    } catch (_) {
      return null;
    }
  }

  Future<List<TodayTask>> getYesterdayIncompleteTasks() async {
    final yYmd = _yesterdayYmd();
    if (yYmd == null || yYmd.trim().isEmpty) return const [];
    final tasks = await _tasksOn(yYmd) ?? const [];
    return [for (final t in tasks) if (!t.completed) t];
  }

  /// Finds the last active day (the newest past day with tasks), up to
  /// [maxDaysBack] days back, and returns it if it has open tasks.
  ///
  /// Returns null if no past day in the window has tasks, or if the last
  /// active day has no open task. Best-effort: never throws.
  Future<ComebackDay?> findComebackDay({
    int maxDaysBack = kComebackLookbackDays,
  }) async {
    final parsed = DateTime.tryParse(_ymd);
    if (parsed == null || maxDaysBack < 1) return null;
    String ymdBack(int n) =>
        formatYmd(DateTime(parsed.year, parsed.month, parsed.day - n));

    ComebackDay? pick(int daysAgo, List<TodayTask> tasks) {
      final open = [for (final t in tasks) if (!t.completed) t];
      if (open.isEmpty) return null;
      return ComebackDay(
        ymd: ymdBack(daysAgo),
        daysAgo: daysAgo,
        openTasks: open,
      );
    }

    // Most days, yesterday is the last active day: one load.
    final y = await _tasksOn(ymdBack(1));
    if (y != null && y.isNotEmpty) return pick(1, y);
    if (maxDaysBack < 2) return null;

    // The user was away. Load the older days together.
    final older = await Future.wait([
      for (var n = 2; n <= maxDaysBack; n++) _tasksOn(ymdBack(n)),
    ]);
    for (var i = 0; i < older.length; i++) {
      final tasks = older[i];
      if (tasks != null && tasks.isNotEmpty) return pick(i + 2, tasks);
    }
    return null;
  }

  /// Moves [ids] from [fromYmd] to this day with one repository call.
  ///
  /// If the call fails, the state loads again from the server and the error
  /// goes to the caller. The caller shows a plain message.
  Future<int> _moveOnServer(
    TasksRepository repo,
    List<String> ids,
    String fromYmd,
  ) async {
    try {
      final moved =
          await repo.moveTasksToDate(ids: ids, ymd: _ymd, fromYmd: fromYmd);
      await _loadTasksFromSupabase();
      return moved;
    } catch (e) {
      debugPrint('Rollover failed: $e');
      await _loadTasksFromSupabase();
      rethrow;
    }
  }

  /// Moves [moving] to this day in local mode.
  ///
  /// The write of this day comes first. If the app stops between the two
  /// writes, a task shows on two days. A task is never lost.
  Future<void> _moveLocally(
    String yYmd,
    TodayDayData remainingYesterday,
    List<TodayTask> moving,
  ) async {
    final nextTodayTasks = [...state.tasks, ...moving];
    state = state.copyWith(tasks: nextTodayTasks);
    await _saveLocalTasks(nextTodayTasks);
    await _prefs.setString(
      _keyForLocalDay(yYmd),
      remainingYesterday.toJsonString(),
    );
  }

  Future<int> rolloverYesterdayTasksById(Set<String> taskIds) async {
    if (taskIds.isEmpty) return 0;
    final yYmd = _yesterdayYmd();
    if (yYmd == null || yYmd.trim().isEmpty) return 0;
    return rolloverTasksFrom(yYmd, ids: taskIds);
  }

  Future<int> rolloverYesterdayTasks() async {
    final yYmd = _yesterdayYmd();
    if (yYmd == null || yYmd.trim().isEmpty) return 0;
    return rolloverTasksFrom(yYmd);
  }

  /// Moves the open tasks of [fromYmd] onto this controller’s day.
  ///
  /// If [ids] is not null, moves only those tasks.
  /// Safety: if this day already has tasks (in DB or local state), this is a
  /// no-op.
  Future<int> rolloverTasksFrom(String fromYmd, {Set<String>? ids}) async {
    if (fromYmd.trim().isEmpty || fromYmd == _ymd) return 0;
    if (ids != null && ids.isEmpty) return 0;
    bool picked(TodayTask t) =>
        !t.completed && (ids == null || ids.contains(t.id));

    if (_isSupabaseMode) {
      final repo = _tasksRepository;
      if (repo == null) return 0;

      try {
        final todayExisting = await repo.listForDate(ymd: _ymd);
        if (todayExisting.isNotEmpty) return 0;
      } catch (_) {
        return 0;
      }

      final from = await _tasksOn(fromYmd);
      if (from == null) return 0;
      final moving = [for (final t in from) if (picked(t)) t];
      if (moving.isEmpty) return 0;

      final moved =
          await _moveOnServer(repo, [for (final t in moving) t.id], fromYmd);
      await _reportMovedOffDay(fromYmd, moving);
      return moved;
    }

    if (state.tasks.isNotEmpty) return 0;

    final raw = _prefs.getString(_keyForLocalDay(fromYmd));
    final fromDay = (raw == null || raw.trim().isEmpty)
        ? TodayDayData.empty(fromYmd)
        : TodayDayData.fromJsonString(raw, fallbackYmd: fromYmd);

    final moving = [for (final t in fromDay.tasks) if (picked(t)) t];
    if (moving.isEmpty) return 0;

    final remaining = TodayDayData(
      ymd: fromYmd,
      tasks: [for (final t in fromDay.tasks) if (!picked(t)) t],
      habits: fromDay.habits,
      reflection: fromDay.reflection,
      focusModeEnabled: fromDay.focusModeEnabled,
      focusTaskId: fromDay.focusTaskId,
      activeTimebox: fromDay.activeTimebox,
    );
    await _moveLocally(fromYmd, remaining, moving);
    await _reportMovedOffDay(fromYmd, moving);
    return moving.length;
  }

}
