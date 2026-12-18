import 'package:flutter/material.dart';
import 'package:win_flutter/data/tasks/tasks_repository.dart';
import 'package:win_flutter/data/tasks/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/today/controllers/today_tasks_controller.dart';
import 'package:win_flutter/utils/ymd_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/reminders/planner.dart';
import 'package:win_flutter/features/reminders/reminders.dart';
import 'package:win_flutter/features/reminders/reminder_settings_tile.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
import '../simulations/support/sim_fakes.dart';
import '../ui_audit/audit_harness.dart';

class _Notifications extends SimNotifications {
  @override
  Future<Iterable<int>> pendingReminderIds() async =>
      pending.keys.where((id) => id >= 5900).toList();
  @override
  Future<void> scheduleReminder({
    required int id,
    required DateTime at,
    required String title,
    required String body,
  }) async {
    pending[id] = title;
  }
}

class _OfflineTasks extends Fake implements TasksRepository {
  @override
  Future<List<Task>> listForDate({required String ymd}) async =>
      throw StateError('offline');
}

void main() {
  testWidgets('failed task loads do not schedule empty-day reminders',
      (t) async {
    final service = _Notifications();
    await t.pumpWidget(
      await auditScope(
        prefs: {'reminder.enabled': true},
        overrides: [
          notificationServiceProvider.overrideWithValue(service),
          tasksRepositoryProvider.overrideWithValue(_OfflineTasks()),
        ],
        child: const SizedBox.shrink(),
      ),
    );
    final container = ProviderScope.containerOf(
      t.element(find.byType(SizedBox)),
      listen: false,
    );
    await settle(t);
    startReminders(container);
    await settle(t);
    expect(
      container
          .read(todayTasksControllerProvider(formatYmd(DateTime.now())))
          .loadError,
      isTrue,
    );
    expect(service.pending, isEmpty);
  });

  final monday = DateTime(2026, 12, 14);
  const planner = ReminderPlanner({
    Reminder.morning: (enabled: true, minutes: 480),
    Reminder.afternoon: (enabled: true, minutes: 915),
    Reminder.evening: (enabled: true, minutes: 1200),
  }, {
    6,
    7,
  });
  Map<int, Alert> plan(int total, int open) =>
      planner.plan(now: monday, days: {monday: (total: total, open: open)});
  test('only unplanned days get the morning prompt, even after a W', () {
    expect(plan(0, 0).values.first.title, 'Pick today’s Must-Wins');
    expect(plan(2, 2).values.first.title, '2 Must-Wins left to win today');
    expect(plan(2, 1).values.first.title, '1 Must-Win left to win today');
    expect(plan(2, 0).values.single.title, 'Close the day');
    expect(plan(2, 1).values.first.at, DateTime(2026, 12, 14, 15, 15));
  });
  test('skip quiet days, elapsed times and active Focus across midnight', () {
    final friday = DateTime(2026, 12, 11);
    const empty = (total: 0, open: 0);
    final days = {friday: empty, DateTime(2026, 12, 12): empty, monday: empty};
    expect(
      planner.plan(now: DateTime(2026, 12, 11, 8), days: days),
      hasLength(3),
    );
    expect(
      planner
          .plan(
            now: friday,
            days: days,
            focusUntil: DateTime(2026, 12, 14, 9),
          )
          .values
          .single
          .at,
      DateTime(2026, 12, 14, 20),
    );
  });
  test('rapid edits replace stale alerts without prompting or cancelling Focus',
      () async {
    final service = _Notifications();
    service.pending.addAll({1: 'legacy', 42: 'Focus', 5908: 'stale'});
    final queue = ReminderQueue(service);
    await Future.wait([
      queue.replace(plan(0, 0)),
      queue.replace(plan(2, 2)),
      queue.replace(plan(2, 1)),
    ]);
    expect(
      service.pending.values,
      unorderedEquals(
        ['Focus', '1 Must-Win left to win today', 'Close the day'],
      ),
    );
    await queue.replace(plan(2, 0));
    expect(service.pending.values, unorderedEquals(['Focus', 'Close the day']));
    await queue.replace({});
    expect(service.pending, {42: 'Focus'});
    expect(service.permissionRequests, 0);
  });
  testWidgets(
      'editing tomorrow replaces planning with a nudge and cancels it on a W',
      (t) async {
    final service = _Notifications();
    await t.pumpWidget(
      await auditScope(
        prefs: {'reminder.enabled': true, 'reminder.afternoon.enabled': true},
        overrides: [notificationServiceProvider.overrideWithValue(service)],
        child: const SizedBox.shrink(),
      ),
    );
    final container = ProviderScope.containerOf(
      t.element(find.byType(SizedBox)),
      listen: false,
    );
    startReminders(container);
    await settle(t);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 1);
    final provider = todayTasksControllerProvider(formatYmd(day));
    final tasks = container.read(provider.notifier);
    final morning = ReminderPlanner.id(day.weekday, Reminder.morning);
    final afternoon = ReminderPlanner.id(day.weekday, Reminder.afternoon);
    expect(service.pending, contains(morning));
    await tasks.addTask(title: 'Optional', type: TaskType.niceToDo);
    await settle(t);
    expect(service.pending, contains(morning));
    await tasks.addTask(title: 'Finish draft', type: TaskType.mustWin);
    await settle(t);
    expect(service.pending, isNot(contains(morning)));
    expect(service.pending, contains(afternoon));
    await tasks.toggleTaskCompleted(
      container
          .read(provider)
          .tasks
          .singleWhere((task) => task.type == TaskType.mustWin)
          .id,
    );
    await settle(t);
    expect(service.pending, isNot(contains(afternoon)));
    expect(service.permissionRequests, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('large text, accessible days, independent permission and toggles',
      (t) async {
    useDevice(t, iphoneSe, textScale: 2);
    final service = _Notifications();
    await t.pumpWidget(
      await auditScope(
        overrides: [notificationServiceProvider.overrideWithValue(service)],
        child: themedScreen(
          const Material(
            child: SingleChildScrollView(child: ReminderSettingsTile()),
          ),
        ),
      ),
    );
    await settle(t);
    final saturday = find.bySemanticsLabel('Saturday');
    await t.ensureVisible(saturday);
    await t.tap(saturday);
    await settle(t);
    expect(service.permissionRequests, 0);
    final afternoon = find.text('Afternoon');
    await t.ensureVisible(afternoon);
    await t.tap(afternoon);
    await settle(t);
    expect(service.permissionRequests, 1);
    await t.tap(afternoon);
    await settle(t);
    expect(service.permissionRequests, 1);
  });
}
