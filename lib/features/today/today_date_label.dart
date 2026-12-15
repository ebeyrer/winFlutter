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

/// Returns the small second line under the Today date header.
///
/// For "Today", "Yesterday" and "Tomorrow" it gives the full date, for
/// example "Thursday, January 29". For other dates the main label already
/// has the date, so it gives the distance from [now]: "3 days ago" or
/// "In 5 days". The year shows only when it is not the current year.
String todayHeaderSubtitle(DateTime date, DateTime now) {
  final d = DateTime(date.year, date.month, date.day);
  final n = DateTime(now.year, now.month, now.day);
  // Count calendar days in UTC, so a daylight saving change does not give
  // 23 or 25 hour days.
  final days = DateTime.utc(d.year, d.month, d.day)
      .difference(DateTime.utc(n.year, n.month, n.day))
      .inDays;
  if (days.abs() <= 1) {
    return d.year == n.year
        ? DateFormat('EEEE, MMMM d').format(d)
        : DateFormat('EEEE, MMMM d, y').format(d);
  }
  final count = days.abs();
  final unit =
      count >= 14 && count % 7 == 0 ? '${count ~/ 7} weeks' : '$count days';
  return days < 0 ? '$unit ago' : 'In $unit';
}
