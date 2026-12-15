import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../domain/tasks/task.dart';
import '../../utils/ymd_utils.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;
import 'day_score.dart';

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Counts the Must-Wins of one past day, as the server does.
///
/// The day has the live Must-Wins in [tasks] (the tasks of that date), and
/// the [ledger] rows of that date whose task is not a live Must-Win in
/// [tasks]. A ledger row uses its stored completed value. Thus a Must-Win
/// that moved to today before 03:00 still makes yesterday an L.
DayTally tallyWithLedger({
  required Iterable<Task> tasks,
  required Iterable<DayLedgerEntry> ledger,
}) {
  final live = DayTally.of(tasks);
  final liveIds = {
    for (final t in tasks)
      if (t.type == TaskType.mustWin && !t.isDeleted) t.id,
  };
  var total = live.total;
  var done = live.done;
  final seen = <String>{};
  for (final e in ledger) {
    if (liveIds.contains(e.taskId) || !seen.add(e.taskId)) continue;
    total++;
    if (e.completed) done++;
  }
  return DayTally(total: total, done: done);
}

/// Keeps the ledger on the device for demo and local mode.
///
/// With no server, nothing records a Must-Win that leaves a past day. The
/// rollover records the moved Must-Wins here. The key has the user id, so
/// the rows of one user do not show for a different user.
class LocalDayLedgerStore {
  LocalDayLedgerStore({required SharedPreferences prefs, required String user})
      : _prefs = prefs,
        _key = keyFor(user);

  final SharedPreferences _prefs;
  final String _key;

  /// The number of days that the store keeps.
  static const int keepDays = 400;

  static String keyFor(String user) => 'day_task_ledger.$user';

  /// Returns all rows.
  List<DayLedgerEntry> all() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final v in jsonDecode(raw) as List<Object?>)
          DayLedgerEntry.fromJson((v as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Returns the rows of [date].
  List<DayLedgerEntry> forDate(DateTime date) {
    final d = _dateOnly(date);
    return [for (final e in all()) if (e.date == d) e];
  }

  /// Adds a row for each Must-Win in [tasks] that leaves [fromYmd].
  ///
  /// The first row of a task and a date stays, as on the server. Rows older
  /// than [keepDays] go away.
  Future<void> recordLeave(String fromYmd, Iterable<Task> tasks) async {
    final date = parseYmd(fromYmd);
    if (date == null) return;
    final d = _dateOnly(date);
    final oldest = shiftCalendarDays(_dateOnly(DateTime.now()), -keepDays);
    final rows = [
      for (final e in all())
        if (!e.date.isBefore(oldest)) e,
    ];
    var changed = rows.length != all().length;
    for (final t in tasks) {
      if (t.type != TaskType.mustWin || t.isDeleted) continue;
      if (rows.any((e) => e.taskId == t.id && e.date == d)) continue;
      rows.add(DayLedgerEntry(taskId: t.id, date: d, completed: t.completed));
      changed = true;
    }
    if (!changed) return;
    await _prefs.setString(
      _key,
      jsonEncode([for (final e in rows) e.toJson()]),
    );
  }
}

/// The local ledger of the current user (or 'local' with no user id).
final localDayLedgerStoreProvider = Provider<LocalDayLedgerStore>((ref) {
  return LocalDayLedgerStore(
    prefs: ref.watch(sharedPreferencesProvider),
    user: ref.watch(socialUserIdProvider) ?? 'local',
  );
});

/// Changes when a Must-Win leaves a past day on this device (a rollover).
/// The ledger providers watch it, so they load again.
final dayLedgerVersionProvider = StateProvider<int>((ref) => 0);

/// My ledger rows of the date [ymd].
///
/// With an account, the rows come from the server. In demo and local mode,
/// they come from [LocalDayLedgerStore]. Empty if the load fails.
final dayLedgerProvider = FutureProvider.autoDispose
    .family<List<DayLedgerEntry>, String>((ref, ymd) async {
  ref.watch(dayLedgerVersionProvider);
  final date = parseYmd(ymd);
  if (date == null) return const [];
  final repo = ref.watch(socialRepositoryProvider);
  if (repo != null) {
    if (ref.watch(socialUserIdProvider) == null) return const [];
    try {
      return await repo.myDayTaskLedger(date: date);
    } catch (_) {
      return const [];
    }
  }
  return ref.watch(localDayLedgerStoreProvider).forDate(date);
});
