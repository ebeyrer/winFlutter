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
