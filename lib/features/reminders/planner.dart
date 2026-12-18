enum Reminder { morning, afternoon, evening }

typedef Slot = ({bool enabled, int minutes});
typedef Alert = ({DateTime at, String title, String body});
typedef Wins = ({int total, int open});

class ReminderPlanner {
  const ReminderPlanner(this.slots, this.quiet);
  final Map<Reminder, Slot> slots;
  final Set<int> quiet;

  // Reuse each weekday's three IDs as the seven-day window advances.
  static int id(int weekday, Reminder kind) =>
      5900 + (weekday - 1) * Reminder.values.length + kind.index;

  Map<int, Alert> plan({
    required DateTime now,
    required Map<DateTime, Wins> days,
    DateTime? focusUntil,
  }) {
    final result = <int, Alert>{};
    for (final day in days.keys) {
      if (quiet.contains(day.weekday)) continue;
      final wins = days[day]!;
      for (final kind in slots.keys) {
        final slot = slots[kind]!;
        if (!slot.enabled) continue;
        final at = DateTime(
          day.year,
          day.month,
          day.day,
          slot.minutes ~/ 60,
          slot.minutes % 60,
        );
        if (!at.isAfter(now) ||
            (focusUntil != null && at.isBefore(focusUntil))) {
          continue;
        }
        final copy = switch (kind) {
          Reminder.morning when wins.total == 0 => (
              'Pick today’s Must-Wins',
              'Choose up to three tasks to win the day.'
            ),
          Reminder.afternoon when wins.open > 0 => (
              '${wins.open} Must-Win${wins.open == 1 ? "" : "s"} left to win today',
              'Start a Focus session for the next one.'
            ),
          Reminder.evening => (
              'Close the day',
              'Check off your Must-Wins and reflect on today.'
            ),
          _ => null,
        };
        if (copy != null) {
          result[id(day.weekday, kind)] =
              (at: at, title: copy.$1, body: copy.$2);
        }
      }
    }
    return result;
  }
}
