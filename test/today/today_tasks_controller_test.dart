import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/tasks/tasks_providers.dart';
import 'package:win_flutter/utils/ymd_utils.dart';
import '../ui_audit/audit_harness.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/tasks/task.dart';
import 'package:win_flutter/data/tasks/tasks_repository.dart';
import 'package:win_flutter/features/today/controllers/today_tasks_controller.dart';
import 'package:win_flutter/features/today/today_models.dart';

void main() {
  testWidgets('Today offers retry and reports a failed check', (tester) async {
    final repo = _FakeTasksRepo([_task('invoice', formatYmd(DateTime.now()))])
      ..failLoad = true;
    await tester.pumpWidget(
      await auditScope(
        overrides: [
          tasksRepositoryProvider.overrideWithValue(repo),
        ],
      ),
    );
    await settle(tester);
    expect(find.text('Couldn’t load tasks'), findsOneWidget);
    repo.failLoad = false;
    await tester.tap(find.text('Retry'));
    await settle(tester);
    await tester.tap(find.text('invoice').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Couldn’t save task. Try again.'), findsOneWidget);
  });

  test('failed loads keep an account-specific snapshot until retry', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const date = '2026-01-31';
    final repo = _FakeTasksRepo([_task('a', date)]);
    Future<TodayTasksController> load(String user) async {
      final c = TodayTasksController(
        prefs: prefs,
        userId: user,
        ymd: date,
        tasksRepository: repo,
        taskDetailsRepository: null,
        linearIssueRepository: null,
        recordLinearSyncStatus: ({
          required DateTime at,
          String? error,
        }) async {},
      );
      addTearDown(c.dispose);
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    await load('one');
    repo.failLoad = true;
    final offline = await load('one');
    expect(offline.state.loadError, isTrue);
    expect(offline.state.tasks.single.id, 'a');
    expect((await load('two')).state.tasks, isEmpty);
    repo.failLoad = false;
    await offline.refreshTasks();
    expect(offline.state.loadError, isFalse);
  });
  _undoDeleteTests();

  test('local mode: addTask persists into today_day_ key', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    const ymd = '2026-01-31';

    final c = TodayTasksController(
      prefs: prefs,
      ymd: ymd,
      tasksRepository: null,
      taskDetailsRepository: null,
      linearIssueRepository: null,
      recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
    );
    addTearDown(c.dispose);

    final ok = await c.addTask(title: 'Test', type: TodayTaskType.mustWin);
    expect(ok, true);
    expect(c.state.tasks, hasLength(1));

    final raw = prefs.getString('today_day_$ymd');
    expect(raw, isNotNull);
    final day = TodayDayData.fromJsonString(raw!, fallbackYmd: ymd);
    expect(day.tasks, hasLength(1));
    expect(day.tasks.first.title, 'Test');
  });

  test('local mode: toggleTaskCompleted updates state + persists', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    const ymd = '2026-01-31';

    final c = TodayTasksController(
      prefs: prefs,
      ymd: ymd,
      tasksRepository: null,
      taskDetailsRepository: null,
      linearIssueRepository: null,
      recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
    );
    addTearDown(c.dispose);

    await c.addTask(title: 'Test', type: TodayTaskType.mustWin);
    final id = c.state.tasks.single.id;

    final ok = await c.toggleTaskCompleted(id);
    expect(ok, true);
    expect(c.state.tasks.single.completed, true);

    final raw = prefs.getString('today_day_$ymd');
    expect(raw, isNotNull);
    final day = TodayDayData.fromJsonString(raw!, fallbackYmd: ymd);
    expect(day.tasks.single.completed, true);
  });

  test('local mode: rolloverYesterdayTasks moves incomplete tasks', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    const todayYmd = '2026-01-31';
    const yesterdayYmd = '2026-01-30';

    final yesterday = TodayDayData(
      ymd: yesterdayYmd,
      tasks: [
        TodayTask(
          id: 'a',
          title: 'Must',
          type: TodayTaskType.mustWin,
          date: yesterdayYmd,
          completed: false,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1),
        ),
        TodayTask(
          id: 'b',
          title: 'Done',
          type: TodayTaskType.niceToDo,
          date: yesterdayYmd,
          completed: true,
          inProgress: false,
          createdAt: DateTime.fromMillisecondsSinceEpoch(2),
        ),
      ],
      habits: const [],
      reflection: '',
      focusModeEnabled: false,
      focusTaskId: null,
      activeTimebox: null,
    );
    await prefs.setString('today_day_$yesterdayYmd', yesterday.toJsonString());

    final reported = <String>[];
    final c = TodayTasksController(
      prefs: prefs,
      ymd: todayYmd,
      tasksRepository: null,
      taskDetailsRepository: null,
      linearIssueRepository: null,
      recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
      onMovedOffDay: (fromYmd, moved) async {
        reported.add('$fromYmd:${moved.map((t) => t.id).join(',')}');
      },
    );
    addTearDown(c.dispose);

    final moved = await c.rolloverYesterdayTasks();
    expect(moved, 1);
    expect(c.state.tasks.map((t) => t.id), ['a']);
    // The ledger gets the moved task of yesterday.
    expect(reported, ['$yesterdayYmd:a']);

    final rawYesterday = prefs.getString('today_day_$yesterdayYmd');
    expect(rawYesterday, isNotNull);
    final yDay = TodayDayData.fromJsonString(rawYesterday!, fallbackYmd: yesterdayYmd);
    expect(yDay.tasks.map((t) => t.id), ['b']);
  });

  group('server mode rollover', () {
    const todayYmd = '2026-01-31';
    const yesterdayYmd = '2026-01-30';

    late List<String> reported;

    Future<(TodayTasksController, _FakeTasksRepo)> setUpServer() async {
      reported = [];
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = _FakeTasksRepo([
        _task('a', yesterdayYmd),
        _task('b', yesterdayYmd),
        _task('c', yesterdayYmd, completed: true),
      ]);
      final c = TodayTasksController(
        prefs: prefs,
        ymd: todayYmd,
        tasksRepository: repo,
        taskDetailsRepository: null,
        linearIssueRepository: null,
        recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
        onMovedOffDay: (fromYmd, moved) async {
          reported.add('$fromYmd:${moved.map((t) => t.id).join(',')}');
          throw StateError('a hook error does not stop the rollover');
        },
      );
      addTearDown(c.dispose);
      await Future<void>.delayed(Duration.zero);
      return (c, repo);
    }

    test('moves_all_tasks_with_one_repository_call', () async {
      final (c, repo) = await setUpServer();

      final moved = await c.rolloverYesterdayTasks();

      expect(moved, 2);
      expect(repo.moveCalls, hasLength(1));
      expect(repo.moveCalls.single.$1, ['a', 'b']);
      expect(repo.moveCalls.single.$2, todayYmd);
      expect(repo.moveCalls.single.$3, yesterdayYmd);
      expect(repo.updateCalls, 0);
      expect(c.state.tasks.map((t) => t.id), ['a', 'b']);
      expect(reported, ['$yesterdayYmd:a,b']);
    });

    test('moves_only_the_selected_ids_with_one_call', () async {
      final (c, repo) = await setUpServer();

      final moved = await c.rolloverYesterdayTasksById({'b', 'c'});

      expect(moved, 1);
      expect(repo.moveCalls, hasLength(1));
      expect(repo.moveCalls.single.$1, ['b']);
      expect(c.state.tasks.map((t) => t.id), ['b']);
      expect(reported, ['$yesterdayYmd:b']);
    });

    test('a_failed_move_reloads_the_state_and_throws', () async {
      final (c, repo) = await setUpServer();
      repo.failMove = true;
      final listsBefore = repo.listCalls;

      await expectLater(c.rolloverYesterdayTasks(), throwsA(isA<StateError>()));

      expect(repo.listCalls, greaterThan(listsBefore));
      expect(c.state.isLoading, isFalse);
      expect(c.state.tasks, isEmpty);
      expect(reported, isEmpty);
    });
  });

  group('comeback: last active day, up to 14 days back', () {
    const todayYmd = '2026-01-31';

    Future<TodayTasksController> server(List<Task> tasks) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = TodayTasksController(
        prefs: prefs,
        ymd: todayYmd,
        tasksRepository: _FakeTasksRepo(tasks),
        taskDetailsRepository: null,
        linearIssueRepository: null,
        recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
      );
      addTearDown(c.dispose);
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    test('yesterday with open tasks: not a return', () async {
      final c = await server([
        _task('a', '2026-01-30'),
        _task('b', '2026-01-30', completed: true),
      ]);
      final day = await c.findComebackDay();
      expect(day, isNotNull);
      expect(day!.ymd, '2026-01-30');
      expect(day.daysAgo, 1);
      expect(day.isReturning, isFalse);
      expect(day.openTasks.map((t) => t.id), ['a']);
    });

    test('after days away it finds the last active day', () async {
      final c = await server([
        _task('old', '2026-01-20'),
        _task('a', '2026-01-27'),
        _task('b', '2026-01-27'),
      ]);
      final day = await c.findComebackDay();
      expect(day!.ymd, '2026-01-27');
      expect(day.daysAgo, 4);
      expect(day.isReturning, isTrue);
      expect(day.openTasks.map((t) => t.id), ['a', 'b']);

      final moved = await c.rolloverTasksFrom(day.ymd);
      expect(moved, 2);
      expect(c.state.tasks.map((t) => t.id), ['a', 'b']);
    });

    test('a last active day with everything done offers nothing', () async {
      final c = await server([
        _task('old', '2026-01-25'),
        _task('a', '2026-01-28', completed: true),
      ]);
      expect(await c.findComebackDay(), isNull);
    });

    test('nothing in the last 14 days offers nothing', () async {
      final c = await server([_task('old', '2026-01-16')]);
      expect(await c.findComebackDay(), isNull);
      final c2 = await server([_task('edge', '2026-01-17')]);
      expect((await c2.findComebackDay())!.daysAgo, 14);
    });

    test('local mode: finds the last active day and moves it', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const fromYmd = '2026-01-25';
      await prefs.setString(
        'today_day_$fromYmd',
        TodayDayData(
          ymd: fromYmd,
          tasks: [
            TodayTask(
              id: 'x',
              title: 'Must',
              type: TodayTaskType.mustWin,
              date: fromYmd,
              completed: false,
              inProgress: false,
              createdAt: DateTime.fromMillisecondsSinceEpoch(1),
            ),
          ],
          habits: const [],
          reflection: '',
          focusModeEnabled: false,
          focusTaskId: null,
          activeTimebox: null,
        ).toJsonString(),
      );
      final c = TodayTasksController(
        prefs: prefs,
        ymd: todayYmd,
        tasksRepository: null,
        taskDetailsRepository: null,
        linearIssueRepository: null,
        recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
      );
      addTearDown(c.dispose);

      final day = await c.findComebackDay();
      expect(day!.daysAgo, 6);
      expect(await c.rolloverTasksFrom(day.ymd), 1);
      expect(c.state.tasks.map((t) => t.id), ['x']);
      final rest = TodayDayData.fromJsonString(
        prefs.getString('today_day_$fromYmd')!,
        fallbackYmd: fromYmd,
      );
      expect(rest.tasks, isEmpty);
    });
  });
}


void _undoDeleteTests() {
  group('deleteTaskWithUndo', () {
    const ymd = '2026-01-31';

    TodayTasksController make(SharedPreferences prefs, TasksRepository? repo) {
      final c = TodayTasksController(
        prefs: prefs,
        ymd: ymd,
        tasksRepository: repo,
        taskDetailsRepository: null,
        linearIssueRepository: null,
        recordLinearSyncStatus: ({required DateTime at, String? error}) async {},
      );
      addTearDown(c.dispose);
      return c;
    }

    test('a failed toggle preserves a concurrent successful toggle', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = _FakeTasksRepo([_task('a', ymd), _task('b', ymd)]);
      final c = make(await SharedPreferences.getInstance(), repo);
      await Future<void>.delayed(Duration.zero);
      final first = c.toggleTaskCompleted('a');
      expect(await c.toggleTaskCompleted('b'), isTrue);
      expect(await first, isFalse);
      expect(c.state.tasks.map((t) => t.completed), [false, true]);
      expect(c.state.updatingTaskIds, isEmpty);
    });

    test('server: hides now, Undo brings it back, nothing is deleted',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = _FakeTasksRepo([_task('a', ymd), _task('b', ymd)]);
      final c = make(prefs, repo);
      await Future<void>.delayed(Duration.zero);

      final pending = await c.deleteTaskWithUndo('a');
      expect(pending!.task.title, 'a');
      expect(c.state.tasks.map((t) => t.id), ['b']);
      expect(repo.deleteCalls, isEmpty);

      await pending.undo();
      expect(c.state.tasks.map((t) => t.id), ['a', 'b']);
      expect(repo.deleteCalls, isEmpty);
    });

    test('server: commit sends the delete', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = _FakeTasksRepo([_task('a', ymd), _task('b', ymd)]);
      final c = make(prefs, repo);
      await Future<void>.delayed(Duration.zero);

      final pending = await c.deleteTaskWithUndo('a');
      await pending!.commit();
      expect(repo.deleteCalls, ['a']);
      expect(c.state.tasks.map((t) => t.id), ['b']);
    });

    test('device: soft-deletes now and Undo restores it', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final c = make(prefs, null);
      await c.addTask(title: 'Gym', type: TodayTaskType.mustWin);
      final id = c.state.tasks.single.id;

      final pending = await c.deleteTaskWithUndo(id);
      expect(c.state.tasks.single.isDeleted, isTrue);

      await pending!.undo();
      expect(c.state.tasks.single.isDeleted, isFalse);
      final saved = TodayDayData.fromJsonString(
        prefs.getString('today_day_$ymd')!,
        fallbackYmd: ymd,
      );
      expect(saved.tasks.single.isDeleted, isFalse);
    });
  });
}

Task _task(String id, String ymd, {bool completed = false}) => Task(
      id: id,
      title: id,
      type: TaskType.mustWin,
      date: ymd,
      completed: completed,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(id.codeUnitAt(0)),
    );

class _FakeTasksRepo implements TasksRepository {
  _FakeTasksRepo(this.tasks);

  List<Task> tasks;
  final moveCalls = <(List<String>, String, String?)>[];
  int updateCalls = 0;
  int listCalls = 0;
  bool failMove = false;
  bool failLoad = false;

  @override
  Future<List<Task>> listForDate({required String ymd}) async {
    listCalls++;
    if (failLoad) throw StateError('offline');
    return [
      for (final t in tasks)
        if (t.date == ymd) t,
    ];
  }

  @override
  Future<int> moveTasksToDate({
    required List<String> ids,
    required String ymd,
    String? fromYmd,
  }) async {
    moveCalls.add((ids, ymd, fromYmd));
    if (failMove) throw StateError('network down');
    var moved = 0;
    tasks = [
      for (final t in tasks)
        if (ids.contains(t.id) &&
            !t.completed &&
            (fromYmd == null || t.date == fromYmd))
          (() {
            moved++;
            return _task(t.id, ymd);
          })()
        else
          t,
    ];
    return moved;
  }

  @override
  Future<Task> update({
    required String id,
    String? title,
    String? details,
    Object? goalYmd = tasksRepositoryUnset,
    String? starterStep,
    Object? estimatedMinutes = tasksRepositoryUnset,
    TaskType? type,
    String? ymd,
    bool? completed,
    bool? inProgress,
  }) async {
    updateCalls++;
    if (id == 'b') {
      return tasks.firstWhere((t) => t.id == id).copyWith(completed: completed);
    }
    await Future<void>.delayed(Duration.zero);
    throw StateError('offline');
  }

  @override
  Future<Task> create({
    required String title,
    required TaskType type,
    required String ymd,
  }) =>
      throw UnimplementedError();

  final deleteCalls = <String>[];

  @override
  Future<void> delete({required String id}) async {
    deleteCalls.add(id);
    tasks = [
      for (final t in tasks)
        if (t.id != id) t,
    ];
  }

  @override
  Future<void> hardDelete({required String id}) => throw UnimplementedError();

  @override
  Future<Task> restore({required String id}) => throw UnimplementedError();

  @override
  Future<bool> supportsSoftDelete() async => false;
}
