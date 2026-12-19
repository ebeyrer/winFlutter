import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../domain/focus/focus_session.dart';
import '../../domain/tasks/task.dart';
import '../../platform/notifications/notification_service.dart';
import '../../utils/ymd_utils.dart';
import '../focus/focus_session_controller.dart';
import '../onboarding/onboarding_store.dart';
import '../today/controllers/today_tasks_controller.dart';
import 'planner.dart';

final reminderSettingsProvider = Provider((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final store = ref.watch(onboardingStoreProvider);
  final time = store.reminderTime;
  Slot read(Reminder kind, int hour) => (
        enabled: prefs.getBool('reminder.${kind.name}.enabled') ?? false,
        minutes: prefs.getInt('reminder.${kind.name}.minutes') ?? hour * 60,
      );
  return ReminderPlanner(
    {
      Reminder.morning: (
        enabled: store.reminderEnabled,
        minutes: time.hour * 60 + time.minute
      ),
      Reminder.afternoon: read(Reminder.afternoon, 15),
      Reminder.evening: read(Reminder.evening, 20),
    },
    (prefs.getStringList('reminder.quiet') ?? []).map(int.parse).toSet(),
  );
});

final _calendarProvider = Provider((ref) {
  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(midnight.difference(now), ref.invalidateSelf);
  final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  ref.onDispose(lifecycle.dispose);
  return now;
});

final _planProvider = Provider<Map<int, Alert>>((ref) {
  final planner = ref.watch(reminderSettingsProvider);
  if (!planner.slots.values.any((s) => s.enabled)) return {};
  final date = ref.watch(_calendarProvider);
  final focus = ref.watch(activeFocusSessionProvider);
  if (!focus.hasValue) return {};
  final session = focus.value;
  final days = <DateTime, Wins>{};
  for (var i = 0; i < 7; i++) {
    final day = DateTime(date.year, date.month, date.day + i);
    if (planner.quiet.contains(day.weekday)) continue;
    if (!planner.slots[Reminder.morning]!.enabled &&
        !planner.slots[Reminder.afternoon]!.enabled) {
      days[day] = (total: 0, open: 0);
      continue;
    }
    final wins = ref.watch(
      todayTasksControllerProvider(formatYmd(day)).select((state) {
        if (state.isLoading || state.loadError) return null;
        final tasks = state.tasks.where((t) => t.type == TaskType.mustWin);
        return (
          total: tasks.length,
          open: tasks.where((t) => !t.completed).length
        );
      }),
    );
    if (wins != null) days[day] = wins;
  }
  return planner.plan(
    now: DateTime.now(),
    days: days,
    focusUntil: session != null && session.isActive
        ? session.plannedEndAt
            .add(session.isPaused ? FocusSession.maxPause : Duration.zero)
        : null,
  );
});

void startReminders(ProviderContainer container) {
  final queue = ReminderQueue(container.read(notificationServiceProvider));
  container.listen(
    _planProvider,
    (_, next) => queue.replace(next),
    fireImmediately: true,
  );
}

/// Serialize OS calls so a slow schedule cannot undo a newer cancellation.
class ReminderQueue {
  ReminderQueue(this.service);
  final NotificationService service;
  final _pending = <int, Alert>{};
  Future<void> _tail = Future.value();
  bool _first = true;
  int _revision = 0;

  Future<void> replace(Map<int, Alert> next) {
    final revision = ++_revision;
    return _tail = _tail.then((_) async {
      if (revision != _revision) return;
      if (_first) {
        await service.cancelDailyReminder();
        for (final request in await service.pendingReminderIds()) {
          await service.cancel(request);
        }
        _first = false;
      }
      for (final id in _pending.keys.toList()) {
        if (next[id] == _pending[id]) continue;
        await service.cancel(id);
        _pending.remove(id);
      }
      if (next.isEmpty || revision != _revision) return;
      if (!await service.isPermitted()) {
        // The OS may drop pending requests while access is revoked.
        // Reconcile with it on resume before restoring the schedule.
        _first = true;
        _pending.clear();
        return;
      }
      for (final entry in next.entries) {
        if (revision != _revision) return;
        if (_pending.containsKey(entry.key)) continue;
        final alert = entry.value;
        await service.scheduleReminder(
          id: entry.key,
          at: alert.at,
          title: alert.title,
          body: alert.body,
        );
        _pending[entry.key] = alert;
      }
    }).catchError((Object error) {
      debugPrint('Reminder scheduling failed: $error');
    });
  }
}
