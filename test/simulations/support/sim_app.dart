// Pumps the full app (AppRoot) as a signed-in, non-demo user with fakes.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/data/social/social_repository.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/score/timezone_sync.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../../ui_audit/audit_harness.dart';
import 'sim_fakes.dart';

/// Counts the calls on the iOS push channel (push permission prompts).
class PushChannelSpy {
  final List<String> calls = [];
  int get permissionPrompts =>
      calls.where((c) => c == 'requestAlertPermission').length;
}

const _pushChannel = MethodChannel('win_flutter/push_notifications');

PushChannelSpy installPushSpy(WidgetTester tester) {
  final spy = PushChannelSpy();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_pushChannel,
      (call) async {
    spy.calls.add(call.method);
    return call.method == 'requestAlertPermission' ? false : null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(_pushChannel, null),);
  return spy;
}

/// The full app for [userId], wrapped in the audit screenshot boundary.
Future<Widget> simApp({
  required String userId,
  required SocialRepository? repo,
  DateTime? accountCreatedAt,
  Map<String, Object> prefs = const {},
  NotificationService? notifications,
  RestrictionEngine? engine,
  bool screenTimeAuthorized = true,
  List<Override> overrides = const [],
  bool dark = false,
}) async {
  final photoDir = Directory.systemTemp.createTempSync('sim_photos');
  final auth = AuthState.signedIn(
    isDemo: false,
    userId: userId,
    email: '$userId@example.com',
    accountCreatedAt: accountCreatedAt ?? DateTime.utc(2026, 1, 1),
  );
  return auditScope(
    prefs: {
      // The last user id: no user-change wipe on start.
      'auth.last_user_id_v1': userId,
      ...prefs,
    },
    dark: dark,
    overrides: [
      envProvider.overrideWithValue(
        Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: false),
      ),
      authStateProvider.overrideWith((ref) => Stream.value(auth)),
      socialRepositoryProvider.overrideWithValue(repo),
      notificationServiceProvider
          .overrideWithValue(notifications ?? SimNotifications()),
      restrictionEngineProvider.overrideWithValue(engine ?? SimEngine()),
      restrictionPermissionsProvider.overrideWith(
        (ref) async => RestrictionPermissions(
          isSupported: true,
          isAuthorized: screenTimeAuthorized,
          needsOnboarding: !screenTimeAuthorized,
          platformDetails: 'sim',
        ),
      ),
      clownPhotoStoreProvider
          .overrideWithValue(ClownPhotoStore(directory: () async => photoDir)),
      deviceTimezoneProvider.overrideWithValue(() async => 'America/New_York'),
      ...overrides,
    ],
  );
}

/// All visible Text strings, for debugging and loose asserts.
List<String> visibleTexts(WidgetTester tester) => [
      for (final w in tester.widgetList<Text>(find.byType(Text)))
        if (w.data != null) w.data!,
    ];

/// Taps [finder] and settles; counts the tap in [taps].
Future<void> tapAndSettle(WidgetTester tester, Finder finder,
    {List<String>? taps, String? label,}) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  taps?.add(label ?? finder.toString());
  await settle(tester);
}

/// Holds [finder] for [d] of wall-clock time. The hold buttons and the
/// delay sheet read DateTime.now(), so fake time alone does not move them.
Future<void> holdButton(WidgetTester tester, Finder finder, Duration d) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  final gesture = await tester.startGesture(tester.getCenter(finder));
  await tester.pump(const Duration(milliseconds: 20));
  await tester.runAsync(() => Future<void>.delayed(d));
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 300));
}
