import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/paginated_result.dart';
import 'package:win_flutter/data/tasks/all_tasks_repository.dart';
import 'package:win_flutter/data/tasks/all_tasks_providers.dart';
import 'package:win_flutter/features/rollups/widgets/month_calendar.dart';
import 'package:win_flutter/features/rollups/progress_stats.dart';
import 'package:win_flutter/features/score/day_score.dart';
import '../ui_audit/audit_harness.dart';
import 'package:win_flutter/data/tasks/all_tasks_models.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/rollups/daily_scores.dart';

class _CountingRepo extends Fake implements AllTasksRepository {
  final ranges = <(String?, String?)>[];
  @override
  Future<PaginatedResult<AllTask>> listAll({
    int limit = 50,
    String? cursor,
    String? fromYmd,
    String? throughYmd,
  }) async {
    ranges.add((fromYmd, throughYmd));
    return const PaginatedResult(items: [], hasMore: false, nextCursor: null);
  }
}

void main() {
  testWidgets('calendar taps share one bounded query', (tester) async {
    final repo = _CountingRepo();
    await tester.pumpWidget(
      await auditScope(
        overrides: [allTasksRepositoryProvider.overrideWithValue(repo)],
        child: themedScreen(
          Scaffold(
            body: SingleChildScrollView(
              child: MonthCalendar(
                stats: computeProgress(
                  today: DateTime(2026, 12, 8),
                  todayTally: const DayTally(total: 0, done: 0),
                  settled: const [],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    for (final day in [1, 2, 3]) {
      await tester.tap(find.bySemanticsLabel('December $day: no result'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    }
    expect(repo.ranges, [('2026-12-01', '2026-12-08')]);
  });
  AllTask task(TaskType type, bool done) => AllTask(
        id: '1',
        title: 'Read',
        type: type,
        ymd: '2026-12-17',
        goalYmd: null,
        completed: done,
        inProgress: false,
        createdAtMs: 1,
      );
  test('empty groups are excluded and a blank day stays unrecorded', () {
    expect(dailyScore([], 0, 0), isNull);
    expect(dailyScore([], 2, 1), 50);
    expect(dailyScore([task(TaskType.mustWin, true)], 0, 0), 100);
  });
  test('Must-Wins, extras and habits contribute 50, 20 and 30 points', () {
    expect(
      dailyScore(
        [task(TaskType.mustWin, true), task(TaskType.niceToDo, false)],
        2,
        1,
      ),
      65,
    );
  });
}
