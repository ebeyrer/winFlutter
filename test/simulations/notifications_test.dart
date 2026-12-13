// Journey 5: notifications and local reminders (persona "Jo", said no to
// notifications at first, then changed their mind).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';

import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

final _sheetSwitch = find.descendant(
    of: find.byType(BottomSheet), matching: find.byType(Switch),);

Future<void> _openReminder(WidgetTester tester) async {
  await goTo(tester, '/settings');
  await tapAndSettle(tester, find.text('Daily reminder'));
}

void main() {
  setUpAll(loadAuditFonts);

  testWidgets('J5.1 reminder on with notifications denied: a message, the '
      'switch flips back, no way to open iOS Settings', (tester) async {
    // POLISH: the copy says "Turn them on in the iOS Settings app" but the
    // sheet has no button for it (the onboarding step has the same gap).
    useDevice(tester, iphoneProMax);
    final n = SimNotifications(granted: false);
    await tester.pumpWidget(await simApp(
        userId: 'jo', repo: SimServer().repoFor('jo'), notifications: n,),);
    await settle(tester);
    await _openReminder(tester);
    await tapAndSettle(tester, _sheetSwitch);
    await shot(tester, 'j5-reminder-denied');
    expect(n.permissionRequests, 1);
    expect(find.textContaining('Notifications are off'), findsOneWidget);
    expect(tester.widget<Switch>(_sheetSwitch).value, isFalse);
    expect(find.textContaining('Open Settings'), findsNothing);
    // A second try asks iOS again, which shows nothing after the first
    // "Don't Allow"; the user gets the same message again.
    await tapAndSettle(tester, _sheetSwitch);
    expect(n.permissionRequests, 2);
  });

  testWidgets('J5.2 permission revoked later in iOS Settings: the tile '
      'should not say "Every day at 8:00 AM"', (tester) async {
    // BUG (minor): the tile reads only the saved pref. After the user turns
    // notifications off in iOS Settings, Settings still says the reminder
    // is on, and the bootstrap reschedule fails silently
    // (scheduleDailyReminder returns false).
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await simApp(
      userId: 'jo',
      repo: SimServer().repoFor('jo'),
      notifications: SimNotifications(granted: false),
      prefs: {'reminder.enabled': true, 'reminder.hour': 8, 'reminder.minute': 0},
    ),);
    await settle(tester);
    await goTo(tester, '/settings');
    await shot(tester, 'j5-reminder-stale');
    expect(find.textContaining('Every day at'), findsNothing);
  }, skip: true,); // BUG: reminder tile shows "on" when iOS notifications are off

  testWidgets('J5.2b (actual) the tile says "Every day at 8:00 AM" with '
      'notifications off', (tester) async {
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await simApp(
      userId: 'jo',
      repo: SimServer().repoFor('jo'),
      notifications: SimNotifications(granted: false),
      prefs: {'reminder.enabled': true, 'reminder.hour': 8, 'reminder.minute': 0},
    ),);
    await settle(tester);
    await goTo(tester, '/settings');
    await shot(tester, 'j5-reminder-stale');
    expect(find.textContaining('Every day at'), findsOneWidget);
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

  test('J5.4 sign-out keeps the daily reminder: the next account on the '
      'phone gets it', () async {
    // WEIRD (minor): reminder.* are device settings (sign_out_service.dart
    // deviceSettingKeys), and nothing cancels the scheduled notification.
    // After a sign-out, or after account deletion, the phone still says
    // "Plan your day" every morning.
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues(
        {'reminder.enabled': true, 'reminder.hour': 8, 'reminder.minute': 0},);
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

  test('J5.5 sign-out does not remove the APNs device row', () {
    // BUG (privacy): SignOutService has no step that deletes this device's
    // row in user_devices (only delete_my_account does). After Alex signs
    // out and Jo signs in on the same phone, the server still has Alex's
    // row for this token, so Alex's quit alerts, reactions and friend
    // requests are pushed to Jo's lock screen. Code evidence:
    // lib/features/account/sign_out_service.dart (signOut) and
    // lib/platform/push/push_notification_service.dart:161 (upsert only).
    final source =
        File('lib/features/account/sign_out_service.dart').readAsStringSync();
    expect(source.contains('user_devices'), isTrue);
  }, skip: 'BUG: sign-out keeps this phone in user_devices for the old user',);
}
