import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/tasks/all_tasks_models.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/rollups/daily_scores.dart';

void main() {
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
