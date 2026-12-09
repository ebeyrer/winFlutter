import '../features/today/today_models.dart';

/// Returns the task that matches [query], or null.
///
/// An exact title match (case is ignored) wins. If there is no exact match,
/// the shortest title that contains [query] wins.
TodayTask? matchTaskByTitle(List<TodayTask> tasks, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return null;

  for (final t in tasks) {
    if (t.title.trim().toLowerCase() == q) return t;
  }

  final matches = <TodayTask>[];
  for (final t in tasks) {
    if (t.title.trim().toLowerCase().contains(q)) matches.add(t);
  }
  if (matches.isEmpty) return null;
  matches.sort((a, b) => a.title.length.compareTo(b.title.length));
  return matches.first;
}

String? matchTaskIdByTitle(List<TodayTask> tasks, String query) =>
    matchTaskByTitle(tasks, query)?.id;

/// Returns the habit that matches [query], or null. The rules are the same
/// as for [matchTaskByTitle].
TodayHabit? matchHabitByName(List<TodayHabit> habits, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return null;

  for (final h in habits) {
    if (h.name.trim().toLowerCase() == q) return h;
  }

  final matches = <TodayHabit>[];
  for (final h in habits) {
    if (h.name.trim().toLowerCase().contains(q)) matches.add(h);
  }
  if (matches.isEmpty) return null;
  matches.sort((a, b) => a.name.length.compareTo(b.name.length));
  return matches.first;
}

String? matchHabitIdByName(List<TodayHabit> habits, String query) =>
    matchHabitByName(habits, query)?.id;

/// True when [matched] is equal to [query] (case and outer spaces ignored).
bool isExactMatch(String matched, String query) =>
    matched.trim().toLowerCase() == query.trim().toLowerCase();
