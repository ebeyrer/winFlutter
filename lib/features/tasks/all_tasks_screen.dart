import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'dart:async';

import '../../data/tasks/all_tasks_models.dart';
import '../../data/tasks/all_tasks_providers.dart';
import '../../data/tasks/all_tasks_repository.dart';
import '../../data/tasks/zombie_tasks_provider.dart';
import '../../data/tasks/task.dart';
import '../../data/tasks/task_realtime_provider.dart';
import '../../app/theme.dart';
import '../../app/user_settings.dart';
import 'all_tasks_query.dart';
import 'task_quick_add_sheet.dart';
import '../../ui/app_scaffold.dart';
import '../../ui/components/empty_state_card.dart';
import '../../ui/components/error_state.dart';
import '../../ui/components/section_header.dart';
import '../../ui/components/single_select_chip.dart';
import '../../ui/components/skeleton.dart';
import '../today/controllers/today_tasks_controller.dart';
import '../today/today_controller.dart';
import '../today/widgets/zombie_task_alert_card.dart';
import '../../ui/components/task_list.dart';
import '../../ui/haptics.dart';
import '../../ui/spacing.dart';
import 'tasks_first_run_empty_state.dart';

final _allTasksRefreshProvider = StateProvider<int>((_) => 0);
const int _pageSize = 50;

class AllTasksScreen extends ConsumerStatefulWidget {
  const AllTasksScreen({super.key});

  @override
  ConsumerState<AllTasksScreen> createState() => _AllTasksScreenState();
}

class _AllTasksScreenState extends ConsumerState<AllTasksScreen> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  var _status = AllTasksStatusFilter.open;
  final _types = <TaskType>{TaskType.mustWin, TaskType.niceToDo};
  var _dateScope = AllTasksDateScope.any;
  var _sortField = AllTasksSortField.date;
  var _sortDescending = false;
  var _groupByBuckets = true;

  bool _selectMode = false;
  final _selected = <String>{};
  bool _showCompleted = false;
  final _sendingToCompleted = <String>{};

  int _seenRefreshToken = -1;

  // Pagination state
  bool _loadingInitial = false;
  bool _refreshing = false;
  bool _loadingMore = false;
  String? _loadError;
  // True after the first page loads. Before that, an empty list means
  // "not loaded yet", not "no tasks".
  bool _loadedOnce = false;
  List<AllTask> _loaded = const [];
  String? _nextCursor;
  bool _hasMore = true;
  bool _loadMoreFailed = false;

  static const _sendOffDuration = Duration(milliseconds: 260);

  @override
  void initState() {
    super.initState();
    _loadViewPrefs();
    _scrollController.addListener(_onScroll);
  }

  void _loadViewPrefs() {
    final prefs = ref.read(sharedPreferencesProvider);
    final dateScopeRaw = prefs.getString(_kDateScope);
    final sortFieldRaw = prefs.getString(_kSortField);

    _dateScope = AllTasksDateScope.values.firstWhere(
      (v) => v.name == dateScopeRaw,
      orElse: () => AllTasksDateScope.any,
    );
    _sortField = AllTasksSortField.values.firstWhere(
      (v) => v.name == sortFieldRaw,
      orElse: () => AllTasksSortField.date,
    );
    _sortDescending = prefs.getBool(_kSortDescending) ?? false;
    _groupByBuckets = prefs.getBool(_kGroupByBuckets) ?? true;
  }

  /// Resets the search and the filters that hide tasks. Sort and grouping
  /// stay as they are, because they do not hide tasks.
  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _status = AllTasksStatusFilter.open;
      _types
        ..clear()
        ..addAll(const {TaskType.mustWin, TaskType.niceToDo});
      _dateScope = AllTasksDateScope.any;
    });
    unawaited(_saveViewPrefs());
  }

  Future<void> _saveViewPrefs() async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_kDateScope, _dateScope.name);
    await prefs.setString(_kSortField, _sortField.name);
    await prefs.setBool(_kSortDescending, _sortDescending);
    await prefs.setBool(_kGroupByBuckets, _groupByBuckets);
  }

  static const _kDateScope = 'all_tasks_date_scope';
  static const _kSortField = 'all_tasks_sort_field';
  static const _kSortDescending = 'all_tasks_sort_desc';
  static const _kGroupByBuckets = 'all_tasks_group_by_buckets';

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _todayYmd() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  void _refresh() {
    ref.read(_allTasksRefreshProvider.notifier).state++;
  }

  /// Today keeps its tasks in memory. After a move from here, drop the
  /// state of each day involved, so Today shows the move without a reload.
  void _invalidateDays(Iterable<String> ymds) {
    for (final ymd in {...ymds}) {
      ref.invalidate(todayTasksControllerProvider(ymd));
      ref.invalidate(todayControllerProvider(ymd));
    }
  }

  /// True if no search or filter hides tasks.
  bool get _filtersAreDefault =>
      _searchController.text.trim().isEmpty &&
      _status == AllTasksStatusFilter.open &&
      _types.length == TaskType.values.length &&
      _dateScope == AllTasksDateScope.any;

  /// Pull-to-refresh. Loads the first page again and waits for it.
  Future<void> _pullToRefresh() {
    return _resetAndLoadFirstPage(ref.read(allTasksRepositoryProvider));
  }

  /// Opens the quick-add sheet. The sheet creates the task through the
  /// Today controller. Then this screen loads the list again.
  Future<void> _openQuickAdd() async {
    final created = await showTaskQuickAddSheet(context);
    if (created == null || !mounted) return;
    _refresh();
    // A filter can hide the new task. If so, offer to clear the filters.
    final hidden = !_filtersAreDefault;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          created.type == TaskType.mustWin
              ? 'Must-Win added'
              : 'Nice-to-Do added',
        ),
        action: hidden
            ? SnackBarAction(label: 'Clear filters', onPressed: _clearFilters)
            : null,
      ),
    );
  }

  void _onScroll() {
    if (_loadingInitial || _refreshing || _loadingMore) return;
    if (!_hasMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasPixels) return;
    if (pos.extentAfter > 300) return;

    final repo = ref.read(allTasksRepositoryProvider);
    if (repo == null) return;
    unawaited(_loadMore(repo));
  }

  Future<void> _resetAndLoadFirstPage(AllTasksRepository? repo) async {
    final keepExisting = _loaded.isNotEmpty;
    setState(() {
      _loadError = null;
      _loadingInitial = repo != null && !keepExisting;
      _refreshing = repo != null && keepExisting;
      _loadingMore = false;
      _loadMoreFailed = false;
      _hasMore = true;
      _nextCursor = null;
      if (!keepExisting) _showCompleted = false;
      _sendingToCompleted.clear();
      if (!keepExisting) _loaded = const [];
    });

    if (repo == null) {
      setState(() {
        _loadingInitial = false;
        _refreshing = false;
        _loaded = const [];
        _hasMore = false;
        _nextCursor = null;
        _loadedOnce = false;
      });
      return;
    }

    try {
      final res = await repo.listAll(
        limit: _loaded.length.clamp(_pageSize, 1000),
      );
      if (!mounted) return;
      setState(() {
        _loaded = res.items;
        _loadedOnce = true;
        _nextCursor = res.nextCursor;
        _hasMore = res.hasMore;
        _loadingInitial = false;
        _refreshing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load tasks.';
        _loadingInitial = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _loadMore(AllTasksRepository repo) async {
    if (_loadingMore || _loadingInitial || _refreshing) return;
    if (!_hasMore) return;
    final cursor = _nextCursor;
    if (cursor == null || cursor.trim().isEmpty) return;

    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final res = await repo.listAll(limit: _pageSize, cursor: cursor);
      if (!mounted) return;

      final existingIds = <String>{for (final t in _loaded) t.id};
      final appended = [
        for (final t in res.items)
          if (!existingIds.contains(t.id)) t,
      ];

      setState(() {
        _loaded = [..._loaded, ...appended];
        _nextCursor = res.nextCursor;
        _hasMore = res.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load more tasks.')),
      );
    }
  }

  Future<void> _moveToToday(AllTasksRepository repo, AllTask t) async {
    final today = _todayYmd();
    try {
      await repo.moveToDate(
        fromYmd: t.ymd,
        toYmd: today,
        taskId: t.id,
        resetCompleted: true,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update task.')),
        );
      }
      return;
    }
    if (!mounted) return;
    _invalidateDays([today, t.ymd]);
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Moved to Today')),
    );
  }

  Future<void> _moveSelectedToToday(
    AllTasksRepository repo,
    List<AllTask> all,
  ) async {
    final today = _todayYmd();
    final selectedTasks = all.where((t) => _selected.contains(t.id)).toList();
    if (selectedTasks.isEmpty) return;

    final moved = <AllTask>[];
    try {
      if (repo is BulkTaskMover) {
        final ids = await (repo as BulkTaskMover).moveAndReopen(
          [for (final task in selectedTasks) task.id],
          today,
        );
        moved.addAll(selectedTasks.where((task) => ids.contains(task.id)));
        if (moved.length != selectedTasks.length) {
          throw StateError('Partial move');
        }
      } else {
        for (final t in selectedTasks) {
          await repo.moveToDate(
            fromYmd: t.ymd,
            toYmd: today,
            taskId: t.id,
            resetCompleted: true,
          );
          moved.add(t);
        }
      }
    } catch (_) {
      if (!mounted) return;
      if (moved.isNotEmpty) {
        _invalidateDays([today, for (final t in moved) t.ymd]);
        setState(() => _selected.removeAll(moved.map((t) => t.id)));
        _refresh();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Moved ${moved.length} of ${selectedTasks.length}. Try again.',
          ),
        ),
      );
      return;
    }

    if (!mounted) return;
    _invalidateDays([today, for (final t in selectedTasks) t.ymd]);
    setState(() {
      _selected.clear();
      _selectMode = false;
    });
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Moved ${selectedTasks.length} to Today')),
    );
  }

  Future<void> _setCompleted(
    AllTasksRepository repo,
    AllTask t,
    bool completed,
  ) async {
    try {
      await repo.setCompleted(ymd: t.ymd, taskId: t.id, completed: completed);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update task.')),
        );
      }
      return;
    }
    if (!mounted) return;
    _invalidateDays([t.ymd]);
    _refresh();
  }

  Future<void> _setInProgress(
    AllTasksRepository repo,
    AllTask t,
    bool inProgress,
  ) async {
    try {
      await repo.setInProgress(
        ymd: t.ymd,
        taskId: t.id,
        inProgress: inProgress,
      );
      if (!mounted) return;
      _refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(inProgress ? 'Marked in progress' : 'Cleared in progress'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update task.')),
      );
    }
  }

  Future<void> _setCompletedWithSendOff(
    AllTasksRepository repo,
    AllTask t,
    bool completed,
  ) async {
    // Only animate "send off" when completing an open task (Active list UX).
    if (!completed || t.completed) return _setCompleted(repo, t, completed);
    if (_sendingToCompleted.contains(t.id)) return;

    setState(() => _sendingToCompleted.add(t.id));

    try {
      await Future.wait([
        Future<void>.delayed(_sendOffDuration),
        repo.setCompleted(ymd: t.ymd, taskId: t.id, completed: true),
      ]);
      if (!mounted) return;
      _refresh();

      // Keep the row "collapsed" until at least the next frame to prevent a
      // one-frame pop-back while the provider refreshes.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _sendingToCompleted.remove(t.id));
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingToCompleted.remove(t.id));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update task.')),
      );
    }
  }

  Future<void> _changeDate(AllTasksRepository repo, AllTask t) async {
    final initial = _parseYmd(t.ymd) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    final nextYmd = DateFormat('yyyy-MM-dd').format(picked);
    try {
      await repo.moveToDate(
        fromYmd: t.ymd,
        toYmd: nextYmd,
        taskId: t.id,
        resetCompleted: false,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update task.')),
        );
      }
      return;
    }
    if (!mounted) return;
    _invalidateDays([t.ymd, nextYmd]);
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Moved to $nextYmd')),
    );
  }

  static DateTime? _parseYmd(String ymd) {
    try {
      return DateTime.parse(ymd);
    } catch (_) {
      return null;
    }
  }

  Widget _buildTasksBody({
    required AllTasksRepository repo,
    required List<AllTask> all,
    required AllTasksQuery query,
    required String todayYmd,
    required bool loadingMore,
    required bool hasMore,
  }) {
    final filtered = applyAllTasksQuery(
      all: all,
      query: query,
      todayYmd: todayYmd,
    );

    // Search and filters run on the loaded pages only. A later page can
    // still hold a match, so load it before saying that nothing matches.
    if (filtered.isEmpty && hasMore) {
      if (_loadMoreFailed) {
        return ErrorState(
          title: 'Couldn’t load more tasks',
          message: 'Check your connection and try again.',
          onRetry: () => unawaited(_loadMore(repo)),
        );
      }
      if (!loadingMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_loadMore(repo));
        });
      }
      return const Padding(
        padding: EdgeInsets.all(AppSpace.s16),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (filtered.isEmpty) {
      // If a search or filter hides tasks, offer to clear it. If the
      // defaults are already on, there are no open tasks: offer to add one.
      final filtersAreDefault = query.searchQuery.trim().isEmpty &&
          query.status == AllTasksStatusFilter.open &&
          query.types.length == TaskType.values.length &&
          query.dateScope == AllTasksDateScope.any;
      return EmptyStateCard(
        icon: Icons.check_circle_outline,
        title: filtersAreDefault ? 'No open tasks' : 'Nothing matches',
        description: filtersAreDefault
            ? 'Add a task to plan your next step.'
            : 'Try a different search or filter.',
        ctaLabel: filtersAreDefault ? 'Add a task' : 'Clear filters',
        onCtaPressed: filtersAreDefault ? _openQuickAdd : _clearFilters,
      );
    }

    final open = <AllTask>[];
    var done = <AllTask>[];
    for (final t in filtered) {
      (t.completed ? done : open).add(t);
    }

    // `filtered` is already sorted; keep stable-ish ordering.
    //
    // Preserve the previous UX: when sorting by time (date/created)
    // ascending, show Completed newest-first.
    if ((query.sortField == AllTasksSortField.date ||
            query.sortField == AllTasksSortField.created) &&
        !query.sortDescending) {
      done = done.reversed.toList(growable: false);
    }

    final overdue = <AllTask>[];
    final todayList = <AllTask>[];
    final upcoming = <AllTask>[];
    if (_groupByBuckets) {
      for (final t in open) {
        if (t.ymd == todayYmd) {
          todayList.add(t);
        } else if (t.ymd.compareTo(todayYmd) < 0) {
          overdue.add(t);
        } else {
          upcoming.add(t);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_status != AllTasksStatusFilter.done) ...[
          SectionHeader(
            title: 'Active',
            trailing: Text('${open.length}'),
          ),
          if (open.isEmpty)
            EmptyStateCard(
              icon: Icons.inbox_outlined,
              title: 'No active tasks',
              description: 'You’re clear right now.',
              ctaLabel: 'Add a task',
              onCtaPressed: _openQuickAdd,
            )
          else ...[
            if (!_groupByBuckets)
              _TasksListCard(
                tasks: open,
                selectMode: _selectMode,
                selectedIds: _selected,
                sendingToCompletedIds: _sendingToCompleted,
                sendOffDuration: _sendOffDuration,
                onToggleSelected: (id) => setState(() {
                  _selected.contains(id)
                      ? _selected.remove(id)
                      : _selected.add(id);
                }),
                onToggleCompleted: (t, v) =>
                    _setCompletedWithSendOff(repo, t, v),
                onToggleInProgress: (t, v) => _setInProgress(repo, t, v),
                onMoveToToday: (t) => _moveToToday(repo, t),
                onChangeDate: (t) => _changeDate(repo, t),
                onOpenDetails: (t) =>
                    context.push('/today/task/${t.id}?ymd=${t.ymd}'),
              )
            else ...[
              if (overdue.isNotEmpty) ...[
                const _ListLabel(title: 'Overdue'),
                _TasksListCard(
                  tasks: overdue,
                  selectMode: _selectMode,
                  selectedIds: _selected,
                  sendingToCompletedIds: _sendingToCompleted,
                  sendOffDuration: _sendOffDuration,
                  onToggleSelected: (id) => setState(() {
                    _selected.contains(id)
                        ? _selected.remove(id)
                        : _selected.add(id);
                  }),
                  onToggleCompleted: (t, v) =>
                      _setCompletedWithSendOff(repo, t, v),
                  onToggleInProgress: (t, v) => _setInProgress(repo, t, v),
                  onMoveToToday: (t) => _moveToToday(repo, t),
                  onChangeDate: (t) => _changeDate(repo, t),
                  onOpenDetails: (t) =>
                      context.push('/today/task/${t.id}?ymd=${t.ymd}'),
                ),
                Gap.h12,
              ],
              if (todayList.isNotEmpty) ...[
                const _ListLabel(title: 'Today'),
                _TasksListCard(
                  tasks: todayList,
                  selectMode: _selectMode,
                  selectedIds: _selected,
                  sendingToCompletedIds: _sendingToCompleted,
                  sendOffDuration: _sendOffDuration,
                  onToggleSelected: (id) => setState(() {
                    _selected.contains(id)
                        ? _selected.remove(id)
                        : _selected.add(id);
                  }),
                  onToggleCompleted: (t, v) =>
                      _setCompletedWithSendOff(repo, t, v),
                  onToggleInProgress: (t, v) => _setInProgress(repo, t, v),
                  onMoveToToday: null,
                  onChangeDate: (t) => _changeDate(repo, t),
                  onOpenDetails: (t) =>
                      context.push('/today/task/${t.id}?ymd=${t.ymd}'),
                ),
                Gap.h12,
              ],
              if (upcoming.isNotEmpty) ...[
                const _ListLabel(title: 'Upcoming'),
                _TasksListCard(
                  tasks: upcoming,
                  selectMode: _selectMode,
                  selectedIds: _selected,
                  sendingToCompletedIds: _sendingToCompleted,
                  sendOffDuration: _sendOffDuration,
                  onToggleSelected: (id) => setState(() {
                    _selected.contains(id)
                        ? _selected.remove(id)
                        : _selected.add(id);
                  }),
                  onToggleCompleted: (t, v) =>
                      _setCompletedWithSendOff(repo, t, v),
                  onToggleInProgress: (t, v) => _setInProgress(repo, t, v),
                  onMoveToToday: (t) => _moveToToday(repo, t),
                  onChangeDate: (t) => _changeDate(repo, t),
                  onOpenDetails: (t) =>
                      context.push('/today/task/${t.id}?ymd=${t.ymd}'),
                ),
              ],
            ],
          ],
        ],
        if (_status != AllTasksStatusFilter.open) ...[
          Gap.h16,
          SectionHeader(
            title: 'Completed',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${done.length}'),
                Gap.w8,
                TextButton(
                  onPressed: done.isEmpty
                      ? null
                      : () => setState(() => _showCompleted = !_showCompleted),
                  child: Text(_showCompleted ? 'Hide' : 'Show'),
                ),
              ],
            ),
          ),
          if (done.isEmpty)
            Text(
              'Nothing completed yet.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else if (_showCompleted)
            _TasksListCard(
              tasks: done,
              selectMode: _selectMode,
              selectedIds: _selected,
              sendingToCompletedIds: const {},
              sendOffDuration: _sendOffDuration,
              onToggleSelected: (id) => setState(() {
                _selected.contains(id)
                    ? _selected.remove(id)
                    : _selected.add(id);
              }),
              onToggleCompleted: (t, v) => _setCompleted(repo, t, v),
              onToggleInProgress: (t, v) => _setInProgress(repo, t, v),
              onMoveToToday: (t) => _moveToToday(repo, t),
              onChangeDate: (t) => _changeDate(repo, t),
              onOpenDetails: (t) =>
                  context.push('/today/task/${t.id}?ymd=${t.ymd}'),
            ),
        ],
        if (loadingMore) ...[
          Gap.h16,
          const SkeletonTaskList(rows: 2),
        ] else if (hasMore) ...[
          Gap.h16,
          Center(
            child: Text(
              'Scroll to load more',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Listen for realtime task changes from other devices.
    // Refresh the task list when any change is detected.
    ref.listen<AsyncValue<TaskChangeEvent?>>(
      taskRealtimeChangesProvider,
      (previous, next) {
        final event = next.value;
        if (event != null) {
          // Trigger a refresh by incrementing the refresh counter.
          ref.read(_allTasksRefreshProvider.notifier).state++;
        }
      },
    );

    final repo = ref.watch(allTasksRepositoryProvider);
    final refreshToken = ref.watch(_allTasksRefreshProvider);
    if (_seenRefreshToken != refreshToken) {
      _seenRefreshToken = refreshToken;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _resetAndLoadFirstPage(ref.read(allTasksRepositoryProvider));
      });
    }

    final settings = ref.watch(userSettingsControllerProvider);
    final baseHorizontalPadding =
        settings.disableHorizontalScreenPadding ? AppSpace.s8 : AppSpace.s16;

    final today = _todayYmd();
    final query = AllTasksQuery(
      status: _status,
      types: _types,
      searchQuery: _searchController.text,
      dateScope: _dateScope,
      sortField: _sortField,
      sortDescending: _sortDescending,
    );

    final Widget mainContent;
    // A new user with no tasks at all sees what the screen is for, not an
    // empty search and filter bar.
    var firstRun = false;
    if (repo == null) {
      mainContent = EmptyStateCard(
        icon: Icons.cloud_off,
        title: 'Tasks are unavailable',
        description: 'Can’t connect right now. Try again.',
        ctaLabel: 'Try again',
        onCtaPressed: _refresh,
      );
    } else if (_loaded.isEmpty && (_loadingInitial || _refreshing)) {
      mainContent = const SkeletonTaskList();
    } else if (_loaded.isEmpty && _loadError != null) {
      mainContent = ErrorState(
        title: 'Couldn’t load tasks',
        message: 'Check your connection and try again.',
        onRetry: _refresh,
      );
    } else if (!_loadedOnce) {
      // The first load did not finish yet.
      mainContent = const SkeletonTaskList();
    } else if (_loaded.isEmpty) {
      firstRun = true;
      mainContent = TasksFirstRunEmptyState(onAdd: _openQuickAdd);
    } else {
      mainContent = _buildTasksBody(
        repo: repo,
        all: _loaded,
        query: query,
        todayYmd: today,
        loadingMore: _loadingMore,
        hasMore: _hasMore,
      );
    }

    return AppScaffold(
      title: _selectMode ? 'Select tasks (${_selected.length})' : 'Tasks',
      actions: [
        IconButton(
          tooltip: 'Add task',
          onPressed: _openQuickAdd,
          icon: const Icon(Icons.add),
        ),
        IconButton(
          tooltip: _selectMode ? 'Exit select mode' : 'Select',
          onPressed: () => setState(() {
            _selectMode = !_selectMode;
            _selected.clear();
          }),
          icon: Icon(_selectMode ? Icons.close : Icons.checklist),
        ),
      ],
      bottomNavigationBar: _selectMode && repo != null
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.s12),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _selected.isEmpty
                            ? null
                            : () async {
                                await _moveSelectedToToday(repo, _loaded);
                              },
                        icon: const Icon(Icons.today),
                        label: Text('Move to Today (${_selected.length})'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _pullToRefresh,
        child: ListView(
          controller: _scrollController,
          // Always scrollable, so that pull-to-refresh works on a short list.
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.symmetric(
            horizontal: baseHorizontalPadding,
            vertical: AppSpace.s16,
          ),
          children: [
            if (!firstRun) ...[
              _FiltersCard(
                searchController: _searchController,
                status: _status,
                types: _types,
                dateScope: _dateScope,
                sortField: _sortField,
                sortDescending: _sortDescending,
                groupByBuckets: _groupByBuckets,
                selectMode: _selectMode,
                onStatusChanged: (next) => setState(() {
                  _status = next;
                  if (_status == AllTasksStatusFilter.done) {
                    _showCompleted = true;
                  }
                  unawaited(_saveViewPrefs());
                }),
                onTypeToggled: (type, enabled) => setState(() {
                  enabled ? _types.add(type) : _types.remove(type);
                  unawaited(_saveViewPrefs());
                }),
                onDateScopeChanged: (next) => setState(() {
                  _dateScope = next;
                  unawaited(_saveViewPrefs());
                }),
                onSortFieldChanged: (next) => setState(() {
                  _sortField = next;
                  unawaited(_saveViewPrefs());
                }),
                onToggleSortDirection: () => setState(() {
                  _sortDescending = !_sortDescending;
                  unawaited(_saveViewPrefs());
                }),
                onGroupByBucketsChanged: (enabled) => setState(() {
                  _groupByBuckets = enabled;
                  unawaited(_saveViewPrefs());
                }),
                onSearchChanged: () => setState(() {}),
              ),
              Gap.h16,
            ],
            Builder(
              builder: (context) {
                final zombiesAsync = ref.watch(zombieTasksProvider);
                final zombies = zombiesAsync.value;
                if (zombies == null || zombies.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.s16),
                  child: ZombieTaskAlertCard(
                    zombies: zombies,
                    onOpen: () => context.go('/all-tasks/cleanup'),
                  ),
                );
              },
            ),
            if (_refreshing) ...[
              const LinearProgressIndicator(minHeight: 2),
              Gap.h12,
            ],
            mainContent,
          ],
        ),
      ),
      children: const [],
    );
  }
}

class _FiltersCard extends StatelessWidget {
  const _FiltersCard({
    required this.searchController,
    required this.status,
    required this.types,
    required this.dateScope,
    required this.sortField,
    required this.sortDescending,
    required this.groupByBuckets,
    required this.selectMode,
    required this.onStatusChanged,
    required this.onTypeToggled,
    required this.onDateScopeChanged,
    required this.onSortFieldChanged,
    required this.onToggleSortDirection,
    required this.onGroupByBucketsChanged,
    required this.onSearchChanged,
  });

  final TextEditingController searchController;
  final AllTasksStatusFilter status;
  final Set<TaskType> types;
  final AllTasksDateScope dateScope;
  final AllTasksSortField sortField;
  final bool sortDescending;
  final bool groupByBuckets;
  final bool selectMode;
  final ValueChanged<AllTasksStatusFilter> onStatusChanged;
  final void Function(TaskType type, bool enabled) onTypeToggled;
  final ValueChanged<AllTasksDateScope> onDateScopeChanged;
  final ValueChanged<AllTasksSortField> onSortFieldChanged;
  final VoidCallback onToggleSortDirection;
  final ValueChanged<bool> onGroupByBucketsChanged;
  final VoidCallback onSearchChanged;

  String _sortLabel(AllTasksSortField f) {
    return switch (f) {
      AllTasksSortField.date => 'Date',
      AllTasksSortField.created => 'Created',
      AllTasksSortField.title => 'Title',
      AllTasksSortField.type => 'Type',
    };
  }

  String _statusLabel(AllTasksStatusFilter f) {
    return switch (f) {
      AllTasksStatusFilter.open => 'Active',
      AllTasksStatusFilter.done => 'Completed',
      AllTasksStatusFilter.all => 'All',
    };
  }

  String _dateScopeLabel(AllTasksDateScope d) {
    return switch (d) {
      AllTasksDateScope.any => 'Any date',
      AllTasksDateScope.overdue => 'Overdue',
      AllTasksDateScope.today => 'Today',
      AllTasksDateScope.upcoming => 'Later',
    };
  }

  /// Opens the sort options in a bottom sheet. The filter rows stay short.
  ///
  /// The sheet stays open after a change, so the user can set the field and
  /// the direction in one visit. Done, a drag or a tap outside closes it.
  Future<void> _openSortSheet(BuildContext context) {
    // The sheet keeps its own copy of the values, because this widget does
    // not rebuild while the sheet is open.
    var field = sortField;
    var descending = sortDescending;
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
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
                  Text('Sort tasks', style: theme.textTheme.titleLarge),
                  Gap.h12,
                  Wrap(
                    spacing: AppSpace.s8,
                    runSpacing: AppSpace.s8,
                    children: [
                      for (final f in AllTasksSortField.values)
                        SingleSelectChip(
                          label: _sortLabel(f),
                          selected: f == field,
                          onSelected: () {
                            if (f == field) return;
                            Haptics.selection();
                            onSortFieldChanged(f);
                            setSheetState(() => field = f);
                          },
                        ),
                    ],
                  ),
                  Gap.h16,
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.arrow_upward),
                        label: Text('Ascending'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.arrow_downward),
                        label: Text('Descending'),
                      ),
                    ],
                    selected: {descending},
                    onSelectionChanged: (s) {
                      if (s.first == descending) return;
                      Haptics.selection();
                      onToggleSortDirection();
                      setSheetState(() => descending = s.first);
                    },
                  ),
                  Gap.h16,
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTokens.of(context);

    Widget chipRow(List<Widget> chips) {
      // A row that scrolls sideways, so that the filters use one line.
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          children: [
            for (final (i, c) in chips.indexed) ...[
              if (i > 0) Gap.w8,
              c,
            ],
          ],
        ),
      );
    }

    Widget separator() => Container(width: 1, height: 24, color: t.hairline);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: searchController,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search tasks',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (_) => onSearchChanged(),
        ),
        Gap.h8,
        chipRow([
          for (final f in AllTasksStatusFilter.values)
            SingleSelectChip(
              label: _statusLabel(f),
              selected: status == f,
              onSelected: () {
                Haptics.selection();
                onStatusChanged(f);
              },
            ),
          separator(),
          for (final d in AllTasksDateScope.values)
            SingleSelectChip(
              label: _dateScopeLabel(d),
              selected: dateScope == d,
              onSelected: () {
                Haptics.selection();
                onDateScopeChanged(d);
              },
            ),
        ]),
        chipRow([
          FilterChip(
            label: const Text('Must-Win'),
            selected: types.contains(TaskType.mustWin),
            onSelected: (v) {
              Haptics.selection();
              onTypeToggled(TaskType.mustWin, v);
            },
          ),
          FilterChip(
            label: const Text('Nice-to-Do'),
            selected: types.contains(TaskType.niceToDo),
            onSelected: (v) {
              Haptics.selection();
              onTypeToggled(TaskType.niceToDo, v);
            },
          ),
          FilterChip(
            label: const Text('Group by date'),
            selected: groupByBuckets,
            onSelected: (v) {
              Haptics.selection();
              onGroupByBucketsChanged(v);
            },
          ),
          separator(),
          // A button that opens the sort sheet. On web a chip reads as a
          // checkbox, so give it plain button semantics.
          Semantics(
            container: true,
            button: true,
            label: 'Sort: ${_sortLabel(sortField)}, '
                '${sortDescending ? 'descending' : 'ascending'}',
            onTap: () => _openSortSheet(context),
            excludeSemantics: true,
            child: ActionChip(
              tooltip: sortDescending ? 'Descending' : 'Ascending',
              avatar: Icon(
                sortDescending ? Icons.arrow_downward : Icons.arrow_upward,
              ),
              label: Text('Sort: ${_sortLabel(sortField)}'),
              onPressed: () => _openSortSheet(context),
            ),
          ),
        ]),
        if (selectMode) ...[
          Gap.h8,
          Text(
            'Select tasks to move them back into Today.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _ListLabel extends StatelessWidget {
  const _ListLabel({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s8, bottom: AppSpace.s8),
      child: Text(
        title,
        style: theme.textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.onSurfaceVariant.withOpacity(0.95),
        ),
      ),
    );
  }
}

class _TasksListCard extends StatelessWidget {
  const _TasksListCard({
    required this.tasks,
    required this.selectMode,
    required this.selectedIds,
    required this.sendingToCompletedIds,
    required this.sendOffDuration,
    required this.onToggleSelected,
    required this.onToggleCompleted,
    required this.onToggleInProgress,
    required this.onChangeDate,
    required this.onOpenDetails,
    this.onMoveToToday,
  });

  final List<AllTask> tasks;
  final bool selectMode;
  final Set<String> selectedIds;
  final Set<String> sendingToCompletedIds;
  final Duration sendOffDuration;
  final void Function(String id) onToggleSelected;
  final Future<void> Function(AllTask task, bool completed) onToggleCompleted;
  final Future<void> Function(AllTask task, bool inProgress) onToggleInProgress;
  final Future<void> Function(AllTask task) onChangeDate;
  final void Function(AllTask task) onOpenDetails;
  final Future<void> Function(AllTask task)? onMoveToToday;

  String _typeLabel(TaskType type) {
    return switch (type) {
      TaskType.mustWin => 'Must-Win',
      TaskType.niceToDo => 'Nice-to-Do',
    };
  }

  String _dateLabel(String ymd) {
    if (ymd.trim().isEmpty) return '';
    try {
      final dt = DateTime.parse(ymd);
      return DateFormat('MMM d').format(dt);
    } catch (_) {
      return ymd;
    }
  }

  String _dueLabel(String ymd) {
    if (ymd.trim().isEmpty) return '';
    try {
      final dt = DateTime.parse(ymd);
      return DateFormat('MMM d').format(dt);
    } catch (_) {
      return ymd;
    }
  }

  bool _isOverdue({required String? goalYmd, required bool completed}) {
    if (completed) return false;
    final raw = (goalYmd ?? '').trim();
    if (raw.isEmpty) return false;
    try {
      final goal = DateTime.parse(raw);
      final today = DateTime.now();
      final todayDate = DateTime(today.year, today.month, today.day);
      final goalDate = DateTime(goal.year, goal.month, goal.day);
      return goalDate.isBefore(todayDate);
    } catch (_) {
      return false;
    }
  }

  Color _typeDotColor(BuildContext context, TaskType type) {
    final scheme = Theme.of(context).colorScheme;
    return switch (type) {
      TaskType.mustWin => scheme.primary,
      TaskType.niceToDo => scheme.secondary,
    };
  }

  Widget _metadata(BuildContext context, AllTask t) {
    final theme = Theme.of(context);
    final hasDue = (t.goalYmd ?? '').trim().isNotEmpty;
    final overdue = _isOverdue(goalYmd: t.goalYmd, completed: t.completed);
    final dueColor =
        overdue ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant;
    return Wrap(
      spacing: AppSpace.s8,
      runSpacing: AppSpace.s4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (t.inProgress && !t.completed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timelapse, size: 16, color: theme.colorScheme.primary),
              Gap.w8,
              Text(
                'In progress',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _typeDotColor(context, t.type),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Gap.w8,
            Text(_typeLabel(t.type)),
          ],
        ),
        Text(
          _dateLabel(t.ymd),
          style: theme.textTheme.bodySmall,
        ),
        if (hasDue)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.event, size: 16, color: dueColor),
              Gap.w8,
              Text(
                'Due ${_dueLabel(t.goalYmd!)}',
                style: theme.textTheme.bodySmall?.copyWith(color: dueColor),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return TaskListCard(
      children: [
        for (final t in tasks)
          _SendOffTaskRow(
            // Important: keep a stable element association per task id.
            // Without keys, when a row is removed (e.g. after completing a task),
            // Flutter may re-use the previous row's stateful animation elements
            // (TweenAnimationBuilder) for the next task in the list, causing a
            // brief "weird reload" animation.
            key: ValueKey<String>(t.id),
            sending: !selectMode && sendingToCompletedIds.contains(t.id),
            duration: sendOffDuration,
            child: TaskListRow(
              title: t.title,
              completed: (!selectMode && sendingToCompletedIds.contains(t.id))
                  ? true
                  : t.completed,
              leading: selectMode
                  ? Checkbox(
                      value: selectedIds.contains(t.id),
                      onChanged: (_) => onToggleSelected(t.id),
                    )
                  : Checkbox(
                      value: sendingToCompletedIds.contains(t.id)
                          ? true
                          : t.completed,
                      onChanged: sendingToCompletedIds.contains(t.id)
                          ? null
                          : (v) => onToggleCompleted(t, v == true),
                    ),
              onTap: selectMode
                  ? () => onToggleSelected(t.id)
                  : (sendingToCompletedIds.contains(t.id)
                      ? null
                      : () => onOpenDetails(t)),
              metadata: _metadata(context, t),
              trailing: selectMode
                  ? null
                  : (sendingToCompletedIds.contains(t.id)
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppSpace.s4),
                          child: Icon(
                            Icons.check_circle,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        )
                      : PopupMenuButton<String>(
                          tooltip: 'More',
                          icon: const Icon(Icons.more_horiz),
                          onSelected: (value) async {
                            switch (value) {
                              case 'details':
                                onOpenDetails(t);
                                break;
                              case 'progress':
                                await onToggleInProgress(t, !t.inProgress);
                                break;
                              case 'today':
                                final f = onMoveToToday;
                                if (f != null) await f(t);
                                break;
                              case 'date':
                                await onChangeDate(t);
                                break;
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: Text('Details'),
                            ),
                            PopupMenuItem(
                              value: 'progress',
                              child: Text(
                                t.inProgress
                                    ? 'Clear in progress'
                                    : 'Mark in progress',
                              ),
                            ),
                            const PopupMenuDivider(),
                            if (onMoveToToday != null)
                              const PopupMenuItem(
                                value: 'today',
                                child: Text('Move to Today'),
                              ),
                            const PopupMenuItem(
                              value: 'date',
                              child: Text('Change date…'),
                            ),
                          ],
                        )),
            ),
          ),
      ],
    );
  }
}

class _SendOffTaskRow extends StatelessWidget {
  const _SendOffTaskRow({
    super.key,
    required this.sending,
    required this.duration,
    required this.child,
  });

  final bool sending;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: sending ? 1 : 0),
      duration: duration,
      curve: Curves.easeInOutCubic,
      child: child,
      builder: (context, t, child) {
        return ClipRect(
          child: Align(
            heightFactor: 1 - t,
            child: Opacity(
              opacity: 1 - t,
              child: Transform.translate(
                offset: Offset(56 * t, 0),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
