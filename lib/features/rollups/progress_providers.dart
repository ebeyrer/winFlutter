import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../data/tasks/all_tasks_providers.dart';
import '../../data/tasks/local_all_tasks_repository.dart';
import '../../data/tasks/task.dart';
import '../../utils/ymd_utils.dart';
import '../score/day_ledger.dart';
import '../score/day_score.dart';
import '../score/score_providers.dart';
import '../today/today_controller.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;
import 'progress_stats.dart';

/// My settled day results for the Progress screen, newest first.
///
/// With an account, the server gives the results. In demo mode there is no
/// server, so the results come from the tasks on the device.
final progressDayResultsProvider =
    FutureProvider.autoDispose<List<DayResult>>((ref) async {
  if (ref.watch(socialRepositoryProvider) != null) {
    return ref.watch(myDayResultsProvider.future);
  }
  final local = ref.watch(allTasksRepositoryProvider);
  if (local is! LocalAllTasksRepository) return const [];

  ref.watch(dayLedgerVersionProvider);
  final byDay = <DateTime, DayTally>{};
  final liveIds = <DateTime, Set<String>>{};
  String? cursor;
  // The local list reads only the device. The page cap stops a bad cursor.
  for (var page = 0; page < 100; page++) {
    final res = await local.listAll(limit: 500, cursor: cursor);
    for (final t in res.items) {
      if (t.type != TaskType.mustWin) continue;
      final date = parseYmd(t.ymd);
      if (date == null) continue;
      if (!liveIds.putIfAbsent(date, () => <String>{}).add(t.id)) continue;
      final prev = byDay[date] ?? const DayTally(total: 0, done: 0);
      byDay[date] = DayTally(
        total: prev.total + 1,
        done: prev.done + (t.completed ? 1 : 0),
      );
    }
    if (!res.hasMore || res.nextCursor == null) break;
    cursor = res.nextCursor;
  }
  // The Must-Wins that the rollover moved off a day still count on that
  // day, as on the server.
  for (final e in ref.read(localDayLedgerStoreProvider).all()) {
    final ids = liveIds.putIfAbsent(e.date, () => <String>{});
    if (!ids.add(e.taskId)) continue;
    final prev = byDay[e.date] ?? const DayTally(total: 0, done: 0);
    byDay[e.date] = DayTally(
      total: prev.total + 1,
      done: prev.done + (e.completed ? 1 : 0),
    );
  }
  final results = localDayResults(today: DateTime.now(), mustWinsByDay: byDay)
    ..sort((a, b) => b.date.compareTo(a.date));
  return results;
});

/// The Progress numbers for the day [todayYmd]. Today is live.
final progressStatsProvider = Provider.autoDispose
    .family<AsyncValue<ProgressStats>, String>((ref, todayYmd) {
  final today = parseYmd(todayYmd) ?? DateTime.now();
  final yesterdayYmd = formatYmd(shiftCalendarDays(today, -1));
  final todayTasks = ref.watch(
    todayControllerProvider(todayYmd).select((d) => d.tasks),
  );
  final yesterdayTasks = ref.watch(
    todayControllerProvider(yesterdayYmd).select((d) => d.tasks),
  );
  final ledgerState = ref.watch(dayLedgerProvider(yesterdayYmd));
  if (ledgerState.hasError) {
    return AsyncError(ledgerState.error!, ledgerState.stackTrace!);
  }
  final ledger = ledgerState.value;
  // A Must-Win that moved off yesterday before 03:00 still counts there.
  final yesterday =
      tallyWithLedger(tasks: yesterdayTasks, ledger: ledger ?? const []);
  return ref.watch(progressDayResultsProvider).whenData(
        (settled) => computeProgress(
          today: today,
          todayTally: DayTally.of(todayTasks),
          settled: settled,
          yesterday: yesterday,
        ),
      );
});
