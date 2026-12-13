// Journey 1: a brand-new user (persona "Nina", new account, no friends).
//
// First launch -> onboarding -> Today -> first focus session -> ends early.
// Also: does anything prompt for notifications, where is my username, and
// how many taps to reach "add a friend".
//
// Run with UI_AUDIT_OUT=/tmp/wty_shots/simulations for screenshots.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';

import 'package:win_flutter/features/today/today_models.dart';

import '../support_demo_day.dart';
import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

/// Prefs for a user who already finished the Focus setup and has a block list.
Map<String, Object> focusReadyPrefs() => {
      // Hold 3 s, then a 1 s delay sheet (the default is 10 s; the sheet
      // reads the wall clock, so the test waits in real time).
      'focus_policies_v1': FocusPolicy.listToJsonString([
        simPolicy(
          friction: FocusFrictionSettings.defaults
              .copyWith(holdToUnlockSeconds: 1, unlockDelaySeconds: 1),
        ),
      ]),
      'settings_dumb_phone_onboarding_complete_v1': true,
    };

Future<void> _finishOnboarding(WidgetTester tester, List<String> taps) async {
  await tapAndSettle(tester, find.text('Set up today'), taps: taps);
  await tester.enterText(
      find.widgetWithText(TextField, 'Must-Win 1'), 'Write the essay',);
  await tester.pump();
  await tapAndSettle(tester, find.text('Add to today'), taps: taps);
  await tapAndSettle(tester, find.text('No reminder'), taps: taps);
}

void main() {
  setUpAll(loadAuditFonts);

  testWidgets(
      'J1.1 first launch: onboarding to Today never prompts for push; '
      'the reminder prompt only shows on request', (tester) async {
    useDevice(tester, iphoneProMax);
    final server = SimServer();
    final notifications = SimNotifications(granted: false);
    final push = installPushSpy(tester);
    await tester.pumpWidget(await simApp(
      userId: 'nina',
      repo: server.repoFor('nina'),
      accountCreatedAt: DateTime.now().toUtc(),
      notifications: notifications,
    ),);
    await settle(tester);
    expect(find.text('How a day is won'), findsOneWidget);
    final taps = <String>[];
    await _finishOnboarding(tester, taps);
    expect(find.text('Add the people who keep you honest'), findsOneWidget);
    await tapAndSettle(tester, find.text('Go to today'), taps: taps);
    expect(find.text('0 of 1 Must-Win done.'), findsOneWidget);
    await shot(tester, 'j1-today-after-onboarding');

    // Expected (CREW_V2_SPEC R2): never a prompt at first launch. Actual: none.
    expect(notifications.permissionRequests, 0);
    expect(push.permissionPrompts, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS),);

  testWidgets(
      'J1.2 the onboarding promises a clown photo on every early exit, but '
      'the photo check is off by default', (tester) async {
    // WEIRD: onboarding step 1 says "If you end a session early, you take a
    // clown photo and your crew gets an alert." Step 4 says the crew gets
    // "a push alert with your clown photo". The photo check pref
    // (settings_dumb_phone_require_selfie_to_end_early_v1) defaults to false,
    // so the first early exit has no photo step at all (see J1.4).
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await simApp(
      userId: 'nina',
      repo: SimServer().repoFor('nina'),
      accountCreatedAt: DateTime.now().toUtc(),
    ),);
    await settle(tester);
    expect(
      find.textContaining('you take a clown photo and your crew gets an alert'),
      findsOneWidget,
    );
  });

  testWidgets(
      'J1.3 a new user with no username: taps from Today to "Add friend"; '
      'the username is not shown anywhere after it is claimed',
      (tester) async {
    useDevice(tester, iphoneProMax);
    final server = SimServer()..addUser('sam-id', 'sam');
    await tester.pumpWidget(await simApp(
      userId: 'nina',
      repo: server.repoFor('nina'),
    ),);
    await settle(tester);

    final taps = <String>[];
    await tapAndSettle(tester, find.text('Settings').last,
        taps: taps, label: 'Settings tab',);
    await tapAndSettle(tester, find.text('Add friends and answer requests'),
        taps: taps, label: 'Friends row',);
    // A user with no profile lands on the username screen first.
    expect(find.text('Choose a username'), findsWidgets);
    await tester.enterText(
        find.widgetWithText(TextField, 'Username'), 'nina_writes',);
    taps.add('type username');
    await tester.pump();
    await tapAndSettle(tester, find.text('Save'), taps: taps, label: 'Save');
    expect(find.text('Friends'), findsWidgets);
    await tester.enterText(find.byKey(const Key('friend_search_field')), 'sam');
    taps.add('type search');
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    // POLISH: a user with no display name shows "@sam" twice (title and
    // subtitle) in the result row.
    expect(find.text('@sam'), findsNWidgets(2));
    await shot(tester, 'j1-search-duplicate-handle');
    await tapAndSettle(tester, find.text('@sam').first,
        taps: taps, label: 'result',);
    expect(find.text('Add friend'), findsOneWidget);
    await shot(tester, 'j1-add-friend-sheet');
    await tapAndSettle(tester, find.text('Add friend'),
        taps: taps, label: 'Add friend',);
    expect(server.pushes.single.type, 'friend_request');

    // 7 actions (5 taps + 2 typing steps) from Today to a sent request.
    expect(taps, hasLength(7), reason: taps.join(' > '));

    // Where would Nina find her own @username to tell a friend? Not on
    // Friends, not on Settings (Settings shows the email).
    await tester.pageBack();
    await settle(tester);
    final onFriends = find.textContaining('nina_writes').evaluate().isNotEmpty;
    await goTo(tester, '/settings');
    final onSettings = find.textContaining('nina_writes').evaluate().isNotEmpty;
    expect(onFriends || onSettings, isFalse,
        reason: 'documents the current gap (see J1.3b)',);
  });

  testWidgets(
      'J1.3b my @username shows on Friends or Settings after the claim',
      (tester) async {
    // WEIRD (CREW_V2_SPEC R4 is not built here): after the claim, the app
    // never shows "@nina_writes" again. "Share invite link" is the only way
    // to pass it on.
    useDevice(tester, iphoneProMax);
    final server = SimServer()..addUser('nina', 'nina_writes');
    await tester.pumpWidget(
        await simApp(userId: 'nina', repo: server.repoFor('nina')),);
    await settle(tester);
    await goTo(tester, '/social/friends');
    await shot(tester, 'j1-friends-no-own-username');
    expect(find.textContaining('nina_writes'), findsWidgets);
  }, skip: true,); // BUG: own @username is shown nowhere (R4 not built)

  testWidgets(
      'J1.4 first focus session from Today, ended early: what Nina sees',
      (tester) async {
    useDevice(tester, iphoneProMax);
    final engine = SimEngine();
    final notifications = SimNotifications();
    await tester.pumpWidget(await simApp(
      userId: 'nina',
      repo: SimServer().repoFor('nina'),
      engine: engine,
      notifications: notifications,
      prefs: {
        ...focusReadyPrefs(),
        ..._todayWithMustWin(),
      },
    ),);
    await settle(tester);

    // Today: the focus lane is below the fold, behind "Get started".
    await tester.scrollUntilVisible(find.text('Get started'), 300,
        scrollable: find.byType(Scrollable).first,);
    await tapAndSettle(tester, find.text('Get started'));
    await tester.scrollUntilVisible(find.text('25'), 200,
        scrollable: find.byType(Scrollable).first,);
    await tapAndSettle(tester, find.text('25'));
    expect(find.text('Start a 25-minute focus session?'), findsOneWidget);
    // The dialog says "To end early, use the Focus tab." It does not say
    // what an early end costs (photo, crew alert).
    await tapAndSettle(tester, find.text('Start'));
    expect(engine.calls, contains('start'));
    expect(notifications.pending, hasLength(1),
        reason: 'the "Focus session complete" notification is scheduled',);

    // End early from the Focus tab: hold, then the delay sheet.
    await tapAndSettle(tester, find.text('Focus').last);
    final hold = find.text('Hold to end early');
    expect(hold, findsOneWidget);
    await holdButton(tester, hold, const Duration(milliseconds: 1200));
    await shot(tester, 'j1-shame-delay');
    expect(find.text('You chose to quit. Now wait.'), findsOneWidget);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1300)),);
    await settle(tester);
    await shot(tester, 'j1-after-early-end');

    expect(engine.calls, contains('end'));
    expect(notifications.pending, isEmpty);
    // Actual: the dashboard goes straight back to the start card. No line
    // says "Session ended early" or what happened (no crew, no photo).
    expect(find.textContaining('ended early'), findsNothing);
  });
}

Map<String, Object> _todayWithMustWin() {
  final day = demoDay(DateTime.now(), [
    ('Write the essay', TodayTaskType.mustWin, false),
  ]);
  return {day.key: day.value};
}
