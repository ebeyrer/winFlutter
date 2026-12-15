import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/today/today_date_label.dart';

void main() {
  final now = DateTime(2026, 1, 29, 15, 30);

  group('todayHeaderLabel', () {
    test('shows relative labels near today', () {
      expect(todayHeaderLabel(DateTime(2026, 1, 29), now), 'Today');
      expect(todayHeaderLabel(DateTime(2026, 1, 28), now), 'Yesterday');
      expect(todayHeaderLabel(DateTime(2026, 1, 30), now), 'Tomorrow');
    });

    test('shows weekday and date without the current year', () {
      expect(todayHeaderLabel(DateTime(2026, 2, 5), now), 'Thu, Feb 5');
    });

    test('adds the year for other years', () {
      expect(todayHeaderLabel(DateTime(2025, 12, 1), now), 'Mon, Dec 1, 2025');
    });

    test('handles month and year edges', () {
      final jan1 = DateTime(2026, 1, 1, 9);
      expect(todayHeaderLabel(DateTime(2025, 12, 31), jan1), 'Yesterday');
    });
  });

  group('todayHeaderSubtitle', () {
    test('gives the full date for relative labels', () {
      expect(
        todayHeaderSubtitle(DateTime(2026, 1, 29), now),
        'Thursday, January 29',
      );
      expect(
        todayHeaderSubtitle(DateTime(2026, 1, 28), now),
        'Wednesday, January 28',
      );
    });

    test('adds the year across a year end', () {
      final jan1 = DateTime(2026, 1, 1, 9);
      expect(
        todayHeaderSubtitle(DateTime(2025, 12, 31), jan1),
        'Wednesday, December 31, 2025',
      );
    });

    test('gives the distance for other dates', () {
      expect(todayHeaderSubtitle(DateTime(2026, 1, 26), now), '3 days ago');
      expect(todayHeaderSubtitle(DateTime(2026, 2, 3), now), 'In 5 days');
      expect(todayHeaderSubtitle(DateTime(2026, 2, 12), now), 'In 2 weeks');
      expect(todayHeaderSubtitle(DateTime(2026, 2, 13), now), 'In 15 days');
    });

    test('counts calendar days across a daylight saving change', () {
      final march = DateTime(2026, 3, 7, 23, 30);
      expect(todayHeaderSubtitle(DateTime(2026, 3, 10), march), 'In 3 days');
    });
  });

  group('shiftCalendarDays', () {
    test('moves by calendar day across month and year ends', () {
      expect(shiftCalendarDays(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 1));
      expect(
        shiftCalendarDays(DateTime(2026, 1, 1), -1),
        DateTime(2025, 12, 31),
      );
    });

    test('keeps midnight across a daylight saving change', () {
      // In US time zones, DST starts on 2026-03-08.
      final next = shiftCalendarDays(DateTime(2026, 3, 8), 1);
      expect(next, DateTime(2026, 3, 9));
      expect(next.hour, 0);
      final back = shiftCalendarDays(DateTime(2026, 11, 2), -1);
      expect(back, DateTime(2026, 11, 1));
      expect(back.hour, 0);
    });
  });
}
