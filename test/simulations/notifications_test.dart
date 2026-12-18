// Journey 5: notifications and local reminders (persona "Jo", said no to
// notifications at first, then changed their mind).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';

import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

final _morningSwitch = find.descendant(
  of: find.byKey(const Key('reminder_morning')),
  matching: find.byType(Switch),
);

Future<void> _openReminder(WidgetTester tester) async {
  await goTo(tester, '/settings');
  await tester.scrollUntilVisible(
    find.text('Reminders'),
    250,
    scrollable: find.byType(Scrollable).first,
  );
  await settle(tester);
  await tester.tap(find.text('Reminders'));
  await settle(tester);
  await tester.ensureVisible(find.text('Morning'));
  await settle(tester);
}

void main() {
  setUpAll(loadAuditFonts);

  testWidgets(
      'J5.1 reminder on with notifications denied: a message, the '
      'switch flips back, and an Open Settings button', (tester) async {
    // Fixed (F25): the section offers a way to the iOS Settings app.
    useDevice(tester, iphoneProMax);
    final n = SimNotifications(granted: false);
    await tester.pumpWidget(
      await simApp(
        userId: 'jo',
        repo: SimServer().repoFor('jo'),
        notifications: n,
      ),
    );
    await settle(tester);
    await _openReminder(tester);
    await tapAndSettle(tester, _morningSwitch);
    await shot(tester, 'j5-reminder-denied');
    expect(n.permissionRequests, 1);
    expect(find.textContaining('Notifications are off'), findsOneWidget);
    expect(tester.widget<Switch>(_morningSwitch).value, isFalse);
    expect(find.textContaining('Open Settings'), findsWidgets);
    // A second try asks iOS again, which shows nothing after the first
    // "Don't Allow"; the user gets the same message again.
    await tapAndSettle(tester, _morningSwitch);
    expect(n.permissionRequests, 2);
  });

  testWidgets(
      'J5.2 permission revoked later in iOS Settings: the tile '
      'should not say "Every day at 8:00 AM"', (tester) async {
    // Fixed (F22): the tile reads the iOS permission, not only the pref.
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(
      await simApp(
        userId: 'jo',
        repo: SimServer().repoFor('jo'),
        notifications: SimNotifications(granted: false),
        prefs: {
          'reminder.enabled': true,
          'reminder.hour': 8,
          'reminder.minute': 0,
        },
        overrides: [
          notificationAuthStatusProvider
              .overrideWith((ref) async => NotificationAuthStatus.denied),
        ],
      ),
    );
    await settle(tester);
    await _openReminder(tester);
    await shot(tester, 'j5-reminder-off-in-ios');
    expect(find.textContaining('Every day at'), findsNothing);
    expect(find.textContaining('Off in iOS Settings'), findsOneWidget);
  });

  test('J5.3 rescheduling never duplicates: one id for the reminder', () async {
    // OK: scheduleDailyReminder cancels id 1 and schedules id 1 again
    // (notification_service.dart:250), so a reinstall, a sign-out or each
    // cold start (bootstrap) cannot stack reminders.
    final n = SimNotifications();
    for (var i = 0; i < 3; i++) {
      await n.scheduleDailyReminder(hour: 8, minute: 0);
    }
    expect(n.pending.keys, [morningPromptNotificationId]);
  });

  test(
      'J5.4 sign-out keeps the daily reminder: the next account on the '
      'phone gets it', () async {
    // WEIRD (minor): reminder.* are device settings (sign_out_service.dart
    // deviceSettingKeys), and nothing cancels the scheduled notification.
    // After a sign-out, or after account deletion, the phone still says
    // "Plan your day" every morning.
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues(
      {'reminder.enabled': true, 'reminder.hour': 8, 'reminder.minute': 0},
    );
    final prefs = await SharedPreferences.getInstance();
    final n = SimNotifications();
    await n.scheduleDailyReminder(hour: 8, minute: 0);
    final dir = await Directory.systemTemp.createTemp('j54');
    await SignOutService(
      signOut: () async {},
      isSignedIn: () => false,
      cleaner: LocalUserDataCleaner(
        prefs: prefs,
        secureStorage: const FlutterSecureStorage(),
        photoStore: ClownPhotoStore(directory: () async => dir),
      ),
      resetUserState: () {},
    ).signOut();
    expect(prefs.getBool('reminder.enabled'), isTrue);
    expect(n.pending.keys, contains(morningPromptNotificationId));
  });

  test(
      'J5.5 sign-out removes the APNs device row before the auth session '
      'ends', () async {
    // Fixed (F2, privacy): the next user of this phone no longer gets the
    // pushes of the old user. The row must go while the session still
    // exists (RLS lets a user delete only the own rows).
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dir = await Directory.systemTemp.createTemp('j55');
    final order = <String>[];
    await SignOutService(
      signOut: () async => order.add('signOut'),
      isSignedIn: () => false,
      unregisterDevice: () async => order.add('unregisterDevice'),
      cleaner: LocalUserDataCleaner(
        prefs: prefs,
        secureStorage: const FlutterSecureStorage(),
        photoStore: ClownPhotoStore(directory: () async => dir),
      ),
      resetUserState: () {},
    ).signOut();
    expect(order, ['unregisterDevice', 'signOut']);
  });
}
