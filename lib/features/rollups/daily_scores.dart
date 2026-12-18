import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/auth.dart';
import '../../data/habits/habits_providers.dart';
import '../../data/tasks/all_tasks_models.dart';
import '../../data/tasks/all_tasks_providers.dart';
import '../../domain/tasks/task.dart';
import '../../utils/ymd_utils.dart';
import '../score/day_score.dart';
import '../today/today_date_label.dart';
import 'progress_stats.dart';

/// Empty groups carry no weight. The score never changes the W/L record.
int? dailyScore(List<AllTask> tasks, int habits, int checked) {
  var possible = 0;
  var earned = 0.0;
  void group(int weight, int total, int done) {
    if (total == 0) return;
    possible += weight;
    earned += weight * done / total;
  }

  for (final type in [TaskType.mustWin, TaskType.niceToDo]) {
    final items = tasks.where((t) => t.type == type);
    group(
      type == TaskType.mustWin ? 50 : 20,
      items.length,
      items.where((t) => t.completed).length,
    );
  }
  group(30, habits, checked);
  return possible == 0 ? null : (earned * 100 / possible).round();
}

final dailyScoresProvider = FutureProvider.autoDispose
    .family<Map<DateTime, int>, (DateTime, DateTime)>((ref, range) async {
  if (ref.watch(authIdentityProvider) == null) return const {};
  final repo = ref.watch(allTasksRepositoryProvider);
  final habits = ref.watch(habitsRepositoryProvider);
  final grouped = <String, List<AllTask>>{};
  String? cursor;
  if (repo != null) {
    do {
      final page = await repo.listAll(
        limit: 500,
        cursor: cursor,
        fromYmd: formatYmd(range.$1),
        throughYmd: formatYmd(range.$2),
      );
      for (final t in page.items) {
        (grouped[t.ymd] ??= []).add(t);
      }
      if (!page.hasMore || page.nextCursor == cursor) break;
      cursor = page.nextCursor;
    } while (cursor != null);
  }
  final list = await habits.listHabits();
  final result = <DateTime, int>{};
  for (var d = range.$1; !d.isAfter(range.$2); d = shiftCalendarDays(d, 1)) {
    final key = formatYmd(d);
    final ids = list
        .where(
          (h) => h.createdAtMs < shiftCalendarDays(d, 1).millisecondsSinceEpoch,
        )
        .map((h) => h.id)
        .toSet();
    final done = ids.isEmpty
        ? 0
        : (await habits.getCompletedHabitIds(ymd: key))
            .intersection(ids)
            .length;
    final score = dailyScore(grouped[key] ?? [], ids.length, done);
    if (score != null) result[d] = score;
  }
  return result;
});

void showScore(
  BuildContext context,
  DateTime day,
  DayState? state, {
  required (DateTime, DateTime) range,
}) {
  showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => Consumer(
      builder: (_, ref, child) {
        final data = ref.watch(dailyScoresProvider(range));
        final score = data.value?[day];
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  DateFormat.yMMMMd().format(day),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (state != null)
                  Text(
                    switch (state) {
                      DayState.won => 'W',
                      DayState.lost => 'L',
                      DayState.open => 'In progress',
                      DayState.noPlan => 'No result'
                    },
                  ),
                if (data.isLoading)
                  const CircularProgressIndicator()
                else if (data.hasError)
                  const Text('Couldn’t load this score.')
                else if (score == null)
                  const Text('No activity recorded')
                else ...[
                  Text(
                    '$score / 100',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    score >= 90
                        ? 'Excellent'
                        : score >= 70
                            ? 'Good'
                            : score >= 50
                                ? 'Fair'
                                : 'Needs improvement',
                  ),
                  Text(
                    score == 100
                        ? 'Keep this rhythm going.'
                        : 'Pick one small step for your next Must-Win.',
                  ),
                ],
                TextButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    context.go('/today?ymd=${formatYmd(day)}');
                  },
                  child: const Text('Open day'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class DailyScores extends ConsumerWidget {
  const DailyScores({super.key, required this.comparison});
  final PeriodComparison comparison;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cur = comparison.current;
    final range = (comparison.previous.start, cur.end);
    return ref.watch(dailyScoresProvider(range)).when(
          loading: () => const LinearProgressIndicator(),
          error: (_, __) => TextButton(
            onPressed: () => ref.invalidate(dailyScoresProvider(range)),
            child: const Text('Retry scores'),
          ),
          data: (scores) {
            final current = scores.keys
                .where((d) => !d.isBefore(cur.start))
                .toList()
                .reversed;
            String average(Iterable<DateTime> days) => days.isEmpty
                ? '—'
                : (days.fold<int>(0, (sum, d) => sum + scores[d]!) /
                        days.length)
                    .round()
                    .toString();
            return Column(
              children: [
                Text(
                  'Average score ${average(current)} · Previous ${average(scores.keys.where((d) => d.isBefore(cur.start)))}',
                ),
                if (current.isNotEmpty)
                  ExpansionTile(
                    title: const Text('Daily breakdown'),
                    children: [
                      for (final d in current)
                        ListTile(
                          title: Text(DateFormat.MMMd().format(d)),
                          trailing: Text('${scores[d]} / 100'),
                          onTap: () =>
                              showScore(context, d, null, range: range),
                        ),
                    ],
                  ),
              ],
            );
          },
        );
  }
}
