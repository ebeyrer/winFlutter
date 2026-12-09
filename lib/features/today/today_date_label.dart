import 'package:intl/intl.dart';

/// Returns the label for the date header on the Today screen.
///
/// The label is "Today", "Yesterday" or "Tomorrow" when [date] is near
/// [now]. Other dates show as "Thu, Jan 29". The year shows only when it is
/// not the current year.
String todayHeaderLabel(DateTime date, DateTime now) {
  final d = DateTime(date.year, date.month, date.day);
  final n = DateTime(now.year, now.month, now.day);
  if (d == n) return 'Today';
  if (d == DateTime(n.year, n.month, n.day - 1)) return 'Yesterday';
  if (d == DateTime(n.year, n.month, n.day + 1)) return 'Tomorrow';
  if (d.year == n.year) return DateFormat('EEE, MMM d').format(d);
  return DateFormat('EEE, MMM d, y').format(d);
}

/// Returns [date] moved by [days] calendar days.
///
/// This uses calendar arithmetic, not [Duration], so a daylight saving
/// change does not move the result to the wrong day.
DateTime shiftCalendarDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);
