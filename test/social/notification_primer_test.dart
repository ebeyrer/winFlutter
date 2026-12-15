// R2: the push permission primer.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/ui/notification_primer.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

import 'fake_push_service.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;

  Future<NotificationPrimerController> controller(
    FakePushNotificationService push, {
    String? userId = 'me',
  }) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 13, 9);
    return NotificationPrimerController(
      push: push,
      prefs: prefs,
      userId: userId,
      clock: () => now,
    );
  }

  group('controller', () {
    test('not_determined_shows_enable', () async {
      final c = await controller(FakePushNotificationService());
      expect(await c.variantToShow(), NotificationPrimerVariant.enable);
    });

    test('denied_shows_open_settings', () async {
      final c = await controller(
        FakePushNotificationService(status: NotificationAuthStatus.denied),
      );
      expect(await c.variantToShow(), NotificationPrimerVariant.openSettings);
    });

    test('authorized_and_unsupported_show_nothing', () async {
      for (final s in [
        NotificationAuthStatus.authorized,
        NotificationAuthStatus.provisional,
        NotificationAuthStatus.ephemeral,
        NotificationAuthStatus.unsupported,
      ]) {
        final c = await controller(FakePushNotificationService(status: s));
        expect(await c.variantToShow(), isNull, reason: s.name);
      }
    });

    test('accept_enable_asks_the_system', () async {
      final push = FakePushNotificationService();
      final c = await controller(push);
      expect(await c.accept(NotificationPrimerVariant.enable), isTrue);
      expect(push.permissionRequests, 1);
      expect(await c.variantToShow(), isNull);
    });

    test('accept_open_settings_opens_settings', () async {
      final push =
          FakePushNotificationService(status: NotificationAuthStatus.denied);
      final c = await controller(push);
      await c.accept(NotificationPrimerVariant.openSettings);
      expect(push.settingsOpened, 1);
      expect(push.permissionRequests, 0);
    });

    test('not_now_snoozes_for_3_days_per_user', () async {
      final push = FakePushNotificationService();
      final c = await controller(push);
      await c.notNow();
      expect(prefs.getInt('${NotificationPrimerController.snoozeKeyBase}.me'),
          isNotNull,);

      now = now.add(const Duration(days: 2, hours: 23));
      expect(await c.variantToShow(), isNull);
      expect(push.statusChecks, 0, reason: 'a snooze skips the native call');

      now = now.add(const Duration(hours: 1));
      expect(await c.variantToShow(), NotificationPrimerVariant.enable);

      // Another user on the same device is not snoozed.
      await c.notNow();
      final other = NotificationPrimerController(
        push: push,
        prefs: prefs,
        userId: 'other',
        clock: () => now,
      );
      expect(await other.variantToShow(), NotificationPrimerVariant.enable);
    });

    test('status_from_wire', () {
      expect(NotificationAuthStatus.fromWire('denied'),
          NotificationAuthStatus.denied,);
      expect(NotificationAuthStatus.fromWire('weird'),
          NotificationAuthStatus.unsupported,);
      expect(NotificationAuthStatus.fromWire(null),
          NotificationAuthStatus.unsupported,);
    });
  });

  group('sheet', () {
    Future<void> pump(
      WidgetTester tester,
      FakePushNotificationService push,
    ) async {
      NotificationPrimer.resetForTest();
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            socialUserIdProvider.overrideWithValue('me'),
            pushNotificationServiceProvider.overrideWithValue(push),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => primeNotifications(context),
                  child: const Text('trigger'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('enable_flow', (tester) async {
      final push = FakePushNotificationService();
      await pump(tester, push);
      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Let your crew reach you'), findsOneWidget);
      expect(find.text('Turn on notifications'), findsOneWidget);
      expect(find.textContaining('friend request'), findsOneWidget);
      expect(find.textContaining('clown photo'), findsOneWidget);
      expect(find.textContaining('cheers'), findsOneWidget);

      await tester.tap(find.text('Turn on notifications'));
      await tester.pumpAndSettle();
      expect(push.permissionRequests, 1);
      expect(find.text('Let your crew reach you'), findsNothing);
    });

    testWidgets('denied_variant_opens_settings', (tester) async {
      final push =
          FakePushNotificationService(status: NotificationAuthStatus.denied);
      await pump(tester, push);
      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Open Settings'), findsOneWidget);
      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      expect(push.settingsOpened, 1);
      expect(push.permissionRequests, 0);
    });

    testWidgets('not_now_hides_the_primer_next_time', (tester) async {
      final push = FakePushNotificationService();
      await pump(tester, push);
      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(push.permissionRequests, 0);

      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();
      expect(find.text('Let your crew reach you'), findsNothing);
    });

    testWidgets('authorized_shows_nothing', (tester) async {
      final push = FakePushNotificationService(
        status: NotificationAuthStatus.authorized,
      );
      await pump(tester, push);
      await tester.tap(find.text('trigger'));
      await tester.pumpAndSettle();
      expect(find.text('Let your crew reach you'), findsNothing);
      expect(push.statusChecks, 1);
    });
  });
}
