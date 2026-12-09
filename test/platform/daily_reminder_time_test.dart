import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:win_flutter/platform/notifications/notification_service.dart';

void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('a time later today stays today', () {
    final ny = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(ny, 2026, 12, 8, 7, 0);
    final next = NotificationService.nextDailyTime(now, 8, 30);
    expect(next, tz.TZDateTime(ny, 2026, 12, 8, 8, 30));
  });

  test('a time already past moves to tomorrow', () {
    final ny = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(ny, 2026, 12, 8, 9, 0);
    final next = NotificationService.nextDailyTime(now, 8, 30);
    expect(next, tz.TZDateTime(ny, 2026, 12, 9, 8, 30));
  });

  test('the next day keeps the clock time across the fall DST change', () {
    final ny = tz.getLocation('America/New_York');
    // 2026-11-01 is the fall-back day in New York.
    final now = tz.TZDateTime(ny, 2026, 10, 31, 9, 0);
    final next = NotificationService.nextDailyTime(now, 8, 0);
    expect(next.day, 1);
    expect(next.hour, 8);
    expect(next.minute, 0);
  });
}
