import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/tasks/task.dart';
import 'package:win_flutter/features/rollups/progress_stats.dart';
import 'package:win_flutter/features/score/day_ledger.dart';
import 'package:win_flutter/features/score/day_score.dart';

import '../social/fake_social_repository.dart';

Task _task(
  String id, {
  TaskType type = TaskType.mustWin,
  bool completed = false,
  DateTime? deletedAt,
}) =>
    Task(
      id: id,
      title: id,
      type: type,
      date: '2026-12-07',
      completed: completed,
      inProgress: false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1),
      deletedAt: deletedAt,
    );

DayLedgerEntry _entry(String id, {bool completed = false}) => DayLedgerEntry(
      taskId: id,
      date: DateTime(2026, 12, 7),
      completed: completed,
    );

void main() {
  group('tallyWithLedger', () {
    test('a_moved_open_must_win_makes_yesterday_an_L', () {
      // "a" is done and stays. "b" moved to today before 03:00.
      final tally = tallyWithLedger(
        tasks: [_task('a', completed: true)],
        ledger: [_entry('b')],
      );

      expect(tally.total, 2);
      expect(tally.done, 1);
      expect(tally.pastState, DayState.lost);

      final stats = computeProgress(
        today: DateTime(2026, 12, 8),
        todayTally: const DayTally(total: 0, done: 0),
        settled: const [],
        yesterday: tally,
      );
      expect(stats.stateOf(DateTime(2026, 12, 7)), DayState.lost);
    });

    test('a_ledger_row_of_a_live_must_win_counts_one_time', () {
      // The Must-Win moved away and came back. The live row wins.
      final tally = tallyWithLedger(
        tasks: [_task('a', completed: true)],
        ledger: [_entry('a'), _entry('a')],
      );

      expect(tally.total, 1);
      expect(tally.done, 1);
    });

    test('a_ledger_row_of_a_deleted_or_retyped_task_counts', () {
      final tally = tallyWithLedger(
        tasks: [
          _task('a', deletedAt: DateTime(2026, 12, 8)),
          _task('b', type: TaskType.niceToDo),
        ],
        ledger: [_entry('a'), _entry('b')],
      );

      expect(tally.total, 2);
      expect(tally.done, 0);
    });

    test('no_ledger_rows_is_the_plain_tally', () {
      final tally = tallyWithLedger(
        tasks: [_task('a', completed: true)],
        ledger: const [],
      );
      expect(tally.allDone, isTrue);
    });
  });

  group('LocalDayLedgerStore', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('records_must_wins_once_and_keeps_users_apart', () async {
      final store = LocalDayLedgerStore(prefs: prefs, user: 'u1');
      final today = DateTime.now();
      final y = DateTime(today.year, today.month, today.day - 1);
      final ymd = '${y.year.toString().padLeft(4, '0')}-'
          '${y.month.toString().padLeft(2, '0')}-'
          '${y.day.toString().padLeft(2, '0')}';

      await store.recordLeave(ymd, [
        _task('a'),
        _task('n', type: TaskType.niceToDo),
      ]);
      // A second record of the same task keeps the first row.
      await store.recordLeave(ymd, [_task('a', completed: true)]);

      final rows = store.forDate(y);
      expect(rows.map((e) => e.taskId), ['a']);
      expect(rows.single.completed, isFalse);
      expect(prefs.getString(LocalDayLedgerStore.keyFor('u1')), isNotNull);

      final other = LocalDayLedgerStore(prefs: prefs, user: 'u2');
      expect(other.all(), isEmpty);
    });

    test('drops_rows_older_than_the_keep_window', () async {
      await prefs.setString(
        LocalDayLedgerStore.keyFor('u1'),
        '[{"task_id":"old","date":"2000-01-01","completed":false}]',
      );
      final store = LocalDayLedgerStore(prefs: prefs, user: 'u1');

      await store.recordLeave('2026-12-07', [_task('a')]);

      expect(store.all().map((e) => e.taskId), ['a']);
    });
  });

  group('dayLedgerProvider', () {
    test('signed_in_reads_the_server_rows_of_the_date', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeSocialRepository()
        ..ledger = [
          _entry('b'),
          DayLedgerEntry(
            taskId: 'x',
            date: DateTime(2026, 12, 1),
            completed: false,
          ),
        ];
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          socialRepositoryProvider.overrideWithValue(repo),
          socialUserIdProvider.overrideWithValue('u1'),
        ],
      );
      addTearDown(container.dispose);

      final rows = await container.read(dayLedgerProvider('2026-12-07').future);

      expect(rows.map((e) => e.taskId), ['b']);
    });

    test('a_server_error_is_distinct_from_no_rows', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = FakeSocialRepository()..offline = true;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          socialRepositoryProvider.overrideWithValue(repo),
          socialUserIdProvider.overrideWithValue('u1'),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(dayLedgerProvider('2026-12-07').future),
        throwsA(anything),
      );
    });

    test('demo_mode_reads_the_local_store_and_reloads_on_a_new_record',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          socialRepositoryProvider.overrideWithValue(null),
          socialUserIdProvider.overrideWithValue(null),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(dayLedgerProvider('2026-12-07'), (_, __) {});
      addTearDown(sub.close);

      expect(
        await container.read(dayLedgerProvider('2026-12-07').future),
        isEmpty,
      );

      await container
          .read(localDayLedgerStoreProvider)
          .recordLeave('2026-12-07', [_task('a')]);
      container.read(dayLedgerVersionProvider.notifier).state++;

      final rows = await container.read(dayLedgerProvider('2026-12-07').future);
      expect(rows.map((e) => e.taskId), ['a']);
      expect(prefs.containsKey(LocalDayLedgerStore.keyFor('local')), isTrue);
    });
  });
}
