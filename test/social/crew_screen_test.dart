// R4 + R6: the Crew tab and my card.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/features/social/ui/friends_screen.dart'
    show shareTextProvider;
import 'package:win_flutter/features/social/ui/my_card.dart';

import 'crew_fixtures.dart';
import 'fake_social_repository.dart';

Future<ProviderContainer> pump(
  WidgetTester tester,
  FakeSocialRepository repo, {
  Widget child = const CrewScreen(),
  List<String>? shared,
  List<String>? copied,
}) async {
  tester.view.physicalSize = const Size(440 * 3, 2400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      socialUserIdProvider.overrideWithValue('me'),
      socialRepositoryProvider.overrideWithValue(repo),
      socialBadgePollIntervalProvider.overrideWithValue(null),
      crewClockProvider.overrideWithValue(() => crewNow),
      shareTextProvider.overrideWithValue((t) async => shared?.add(t)),
      copyTextProvider.overrideWithValue((t) async => copied?.add(t)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  group('crew tab', () {
    testWidgets('sections_in_order', (tester) async {
      await pump(tester, fullRepo());

      final labels = [
        'Weekly wins',
        'Focusing now',
        'Alerts',
        'My card',
        'Requests',
        'Crew streaks',
        'Stakes',
        'Friends',
      ];
      final ys = [
        for (final l in labels) tester.getTopLeft(find.text(l).first).dy,
      ];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: labels[i]);
      }
    });

    testWidgets('focusingcrewNow_shows_task_countdown_and_paused',
        (tester) async {
      await pump(tester, fullRepo());
      expect(find.text('Write the essay'), findsOneWidget);
      expect(find.text('15:05 left'), findsOneWidget);
      expect(find.text('paused'), findsOneWidget);
    });

    testWidgets('alerts_show_escalation_expiry_and_muted_interrupt',
        (tester) async {
      await pump(tester, fullRepo());
      expect(find.text('Sam quit focus 12 min early.'), findsOneWidget);
      expect(find.text('2nd this week'), findsOneWidget);
      expect(find.text('3rd this week'), findsOneWidget);
      expect(find.text('Photo expired'), findsOneWidget);
      final muted = find.ancestor(
        of: find.byKey(const Key('crew_alert_a3')),
        matching: find.byType(Opacity),
      );
      expect(muted, findsOneWidget);
    });

    testWidgets('streaks_show_fire_best_and_broken_by', (tester) async {
      await pump(tester, fullRepo());
      expect(find.byKey(const Key('crew_streak_count_sam')), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Best 9'), findsOneWidget);
      expect(find.text('Best 4 · broken by @ana'), findsOneWidget);
    });

    testWidgets('stakes_owner_pays_and_referee_confirms', (tester) async {
      final repo = fullRepo();
      await pump(tester, repo);
      expect(find.text(r'You owe $10 to Red Cross'), findsOneWidget);
      expect(find.text(r'@ana says they paid $5 to UNICEF'), findsOneWidget);

      await tester.tap(find.text('I paid'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm paid'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stake_forgive_p2')));
      await tester.pumpAndSettle();
      expect(
        repo.calls,
        containsAll(['stakePaid:p1', 'stakeConfirm:p2', 'stakeForgive:p2']),
      );
    });

    testWidgets('requests_accept', (tester) async {
      final repo = fullRepo();
      await pump(tester, repo);
      await tester.tap(find.widgetWithText(FilledButton, 'Accept'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('respond:f-jo:true'));
    });

    testWidgets('opening_marks_alerts_seen_and_badge_drops', (tester) async {
      final repo = fullRepo();
      final c = await pump(tester, repo);
      expect(repo.calls, contains('markAlertsSeen'));
      final counts = await c.read(socialBadgeCountsProvider.future);
      expect(counts.total, 1); // only the request is left
    });

    testWidgets('no_friends_shows_invite_empty_state', (tester) async {
      final shared = <String>[];
      await pump(tester, FakeSocialRepository(me: crewMe), shared: shared);
      expect(find.byKey(const Key('crew_empty_state')), findsOneWidget);
      // The hero has the only share button; the panel hides its own.
      expect(find.text('Share invite link'), findsOneWidget);
      await tester.tap(find.byKey(const Key('crew_invite_share')));
      await tester.pumpAndSettle();
      expect(shared.single, contains('@me'));
    });

    testWidgets('demo_mode_shows_account_hint', (tester) async {
      tester.view.physicalSize = const Size(1320, 2868);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            socialRepositoryProvider.overrideWithValue(null),
          ],
          child: const MaterialApp(home: CrewScreen()),
        ),
      );
      await tester.pumpAndSettle();
      // No server: an explanation with a way out, not a dead end.
      expect(find.text('Crew can’t connect right now'), findsOneWidget);
      expect(find.text('Go to Today'), findsOneWidget);
    });
  });

  group('my card', () {
    testWidgets('shows_name_username_qr_copy_share', (tester) async {
      final shared = <String>[];
      final copied = <String>[];
      await pump(
        tester,
        FakeSocialRepository(me: crewMe),
        child: const MyCard(),
        shared: shared,
        copied: copied,
      );
      expect(find.text('Evan'), findsOneWidget);
      expect(find.text('@me'), findsOneWidget);
      expect(find.byKey(const Key('my_card_qr')), findsOneWidget);

      await tester.tap(find.byKey(const Key('my_card_copy')));
      await tester.pumpAndSettle();
      expect(copied, ['@me']);
      expect(find.text('Copied @me'), findsOneWidget);

      await tester.tap(find.byKey(const Key('my_card_share')));
      await tester.pumpAndSettle();
      expect(shared.single, contains('@me'));
    });

    testWidgets('no_username_shows_cta', (tester) async {
      await pump(tester, FakeSocialRepository(), child: const MyCard());
      expect(find.byKey(const Key('my_card_choose_username')), findsOneWidget);
    });

    testWidgets('settings_tile_shows_username', (tester) async {
      await pump(
        tester,
        FakeSocialRepository(me: crewMe),
        child: const MyCardSettingsTile(),
      );
      expect(find.text('Evan'), findsOneWidget);
      expect(find.text('@me · My card'), findsOneWidget);
    });
  });

  test('labels', () {
    expect(escalationLabel(1), isNull);
    expect(escalationLabel(2), '2nd this week');
    expect(escalationLabel(3), '3rd this week');
    expect(countdownText(const Duration(minutes: 5, seconds: 3)), '5:03 left');
    expect(
      countdownText(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03 left',
    );
    expect(countdownText(Duration.zero), 'ending');
  });
}
