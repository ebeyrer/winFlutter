import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/social/social_models.dart';
import '../../data/social/social_providers.dart';
import '../../utils/ymd_utils.dart';
import '../rollups/progress_providers.dart';
import '../today/today_controller.dart';
import '../today/today_date_label.dart' show shiftCalendarDays;
import 'day_ledger.dart';
import 'day_score.dart';

/// The number of days of server results that the app loads.
const int dayResultsWindow = 400;

/// My settled day results, newest first. Empty if the server is not
/// available or the load fails: the score card then uses only local data.
final myDayResultsProvider =
    FutureProvider.autoDispose<List<DayResult>>((ref) async {
  final uid = ref.watch(socialUserIdProvider);
  final repo = ref.watch(socialRepositoryProvider);
  if (uid == null || repo == null) return const [];
  final since = shiftCalendarDays(DateTime.now(), -dayResultsWindow);
  try {
    return await repo.dayResults([uid], since: since);
  } catch (_) {
    return const [];
  }
});

class ScoreSummary {
  const ScoreSummary({
    required this.today,
    required this.tally,
    required this.streak,
    required this.week,
    this.hasEverWon = false,
  });

  final DateTime today;
  final DayTally tally;
  final int streak;
  final List<({DateTime date, DayState state})> week;

  /// True if the user has won at least one day (in the loaded results,
  /// yesterday's local tasks or today). A new user sees a first goal
  /// instead of a streak of 0.
  final bool hasEverWon;
}

/// The score of today, the streak and the last 7 days.
///
/// The key is the ymd of today, so that the value changes with the date.
final scoreSummaryProvider =
    Provider.autoDispose.family<ScoreSummary, String>((ref, todayYmd) {
  final today = parseYmd(todayYmd) ?? DateTime.now();
  final yesterdayYmd = formatYmd(shiftCalendarDays(today, -1));
  final todayTasks = ref.watch(
    todayControllerProvider(todayYmd).select((d) => d.tasks),
  );
  final yesterdayTasks = ref.watch(
    todayControllerProvider(yesterdayYmd).select((d) => d.tasks),
  );
  // With an account these are the server results. In demo and local mode
  // they come from the tasks on the device, as on the Progress screen, so
  // the streak and the last 7 days agree with Progress.
  final settled = ref.watch(progressDayResultsProvider).value ?? const [];
  final ledger = ref.watch(dayLedgerProvider(yesterdayYmd)).value;
  final tally = DayTally.of(todayTasks);
  // A Must-Win that moved off yesterday before 03:00 still counts there.
  final yesterday =
      tallyWithLedger(tasks: yesterdayTasks, ledger: ledger ?? const []);
  final hasEverWon = tally.todayState == DayState.won ||
      yesterday.pastState == DayState.won ||
      settled.any((r) => r.won);
  return ScoreSummary(
    today: today,
    tally: tally,
    hasEverWon: hasEverWon,
    streak: currentStreak(
      today: today,
      todayTally: tally,
      settled: settled,
      yesterday: yesterday,
    ),
    week: lastSevenDays(
      today: today,
      todayTally: tally,
      settled: settled,
      yesterday: yesterday,
    ),
  );
});

/// The day results of my friends, newest first. Empty if the load fails.
final friendDayResultsProvider =
    FutureProvider.autoDispose<List<DayResult>>((ref) async {
  final repo = ref.watch(socialRepositoryProvider);
  if (repo == null) return const [];
  final friends = await ref.watch(acceptedFriendsProvider.future);
  if (friends.isEmpty) return const [];
  final since = shiftCalendarDays(DateTime.now(), -dayResultsWindow);
  try {
    return await repo.dayResults(
      [for (final f in friends) f.userId],
      since: since,
    );
  } catch (_) {
    return const [];
  }
});

/// The streak of each friend who shares day results, by user id.
/// A friend with no shared results is not in the map.
final friendStreaksProvider = Provider.autoDispose<Map<String, int>>((ref) {
  final results = ref.watch(friendDayResultsProvider).value ?? const [];
  final byUser = <String, List<DayResult>>{};
  for (final r in results) {
    byUser.putIfAbsent(r.userId, () => []).add(r);
  }
  final today = DateTime.now();
  return {
    for (final e in byUser.entries) e.key: friendStreak(e.value, today: today),
  };
});
