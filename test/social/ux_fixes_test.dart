// Fixes from the crew v2 UX simulations (F3, F4, F10, F16-F20, F22, F25,
// F27).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/onboarding/reminder_settings_tile.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/alert_detail_screen.dart';
import 'package:win_flutter/features/social/ui/alerts_screen.dart';
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/features/social/ui/friends_screen.dart';
import 'package:win_flutter/features/social/ui/my_card.dart';
import 'package:win_flutter/features/social/ui/user_profile_sheet.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

import 'fake_push_service.dart';
import 'fake_social_repository.dart';

Profile _p(String id, {String? name}) => Profile(
      userId: id,
      username: id,
      displayName: name,
      discoverableByEmail: true,
    );

QuitAlert _alert(String id, Profile owner, {String? photoPath}) => QuitAlert(
      id: id,
      sessionId: 's-$id',
      owner: owner,
      kind: AlertKind.earlyExit,
      minutesLeft: 5,
      minutesIn: 10,
      taskTitle: null,
      createdAt: DateTime.now(),
      photoPath: photoPath,
    );

class _OfflineEdges extends FakeSocialRepository {
  _OfflineEdges({super.me});

  bool fail = true;

  @override
  Future<List<FriendEdge>> friendEdges() async {
    if (fail) throw const SocketException('offline');
    return super.friendEdges();
  }
}

class _OfflineAlert extends FakeSocialRepository {
  _OfflineAlert({super.me});

  @override
  Future<QuitAlert?> alert(String id) async =>
      throw const SocketException('offline');
}

class _BlockedRequest extends FakeSocialRepository {
  _BlockedRequest({super.me});

  @override
  Future<void> sendRequest(String userId) async =>
      throw const PostgrestException(message: 'not allowed', code: '42501');
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget child, {
  FakeSocialRepository? repo,
  Map<String, Object> prefs = const {},
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1320, 2868);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final p = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(p),
      socialUserIdProvider.overrideWithValue('me'),
      socialRepositoryProvider.overrideWithValue(repo),
      socialBadgePollIntervalProvider.overrideWithValue(null),
      ...overrides,
    ],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  test('F3_share_text_has_the_add_link_and_testflight', () {
    final text = inviteShareText('sam');
    expect(text, contains(inviteLinkFor('sam').toString()));
    expect(text, contains('testflight.apple.com'));
    expect(text, contains('@sam'));
  });

  testWidgets('F4_offline_friends_show_retry_not_empty', (tester) async {
    final repo = _OfflineEdges(me: _p('me', name: 'Me'));
    await _pump(tester, const FriendsScreen(), repo: repo);

    expect(find.byKey(const Key('friends_load_error')), findsOneWidget);
    expect(find.textContaining('No friends yet'), findsNothing);

    repo.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('friends_load_error')), findsNothing);
    expect(find.textContaining('No friends yet'), findsOneWidget);
  });

  testWidgets('F4_offline_crew_tab_shows_retry_not_invite', (tester) async {
    final repo = _OfflineEdges(me: _p('me', name: 'Me'));
    await _pump(tester, const CrewScreen(), repo: repo);

    expect(find.byKey(const Key('friends_load_error')), findsOneWidget);
    expect(find.byKey(const Key('crew_empty_state')), findsNothing);
  });

  testWidgets('F10_username_shows_after_claim', (tester) async {
    final repo = FakeSocialRepository();
    final c = await _pump(
      tester,
      const Column(children: [MyCard(), MyCardSettingsTile()]),
      repo: repo,
    );
    expect(find.byKey(const Key('my_card_choose_username')), findsOneWidget);

    // The username screen claims, then invalidates myProfileProvider.
    await repo.claimUsername('newbie', displayName: 'New Bie');
    c.invalidate(myProfileProvider);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('my_card_username')), findsOneWidget);
    expect(find.text('@newbie'), findsOneWidget);
    expect(find.text('@newbie · My card'), findsOneWidget);
  });

  testWidgets('F16_blocked_request_uses_neutral_copy', (tester) async {
    final repo = _BlockedRequest(me: _p('me'));
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => UserProfileSheet.show(context, _p('x', name: 'X')),
          child: const Text('open'),
        ),
      ),
      repo: repo,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add friend'));
    await tester.pumpAndSettle();

    expect(find.text("You can't add this person."), findsOneWidget);
    expect(find.text('That is not allowed.'), findsNothing);
  });

  testWidgets('F17_network_error_is_not_not_found', (tester) async {
    await _pump(
      tester,
      const AlertDetailScreen(alertId: 'a1'),
      repo: _OfflineAlert(me: _p('me')),
    );
    expect(find.textContaining('Could not load this alert'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('This alert is no longer available.'), findsNothing);
  });

  testWidgets('F18_photo_that_cannot_load_collapses', (tester) async {
    // The fake returns no URL for a photo path.
    final repo = FakeSocialRepository(
      me: _p('me'),
      alertList: [_alert('a1', _p('sam', name: 'Sam'), photoPath: 'x.jpg')],
    );
    await _pump(tester, const AlertDetailScreen(alertId: 'a1'), repo: repo);

    expect(find.byKey(const Key('photo_missing')), findsOneWidget);
    expect(find.text('Photo unavailable'), findsOneWidget);
    expect(find.byType(AspectRatio), findsNothing);
  });

  testWidgets('F19_alerts_open_on_the_tab_with_alerts', (tester) async {
    final repo = FakeSocialRepository(
      me: _p('me'),
      alertList: [_alert('a1', _p('sam', name: 'Sam'))],
    );
    await _pump(tester, const AlertsScreen(), repo: repo);

    expect(find.text('Sam quit focus 5 min early.'), findsOneWidget);
    expect(find.text('No alerts yet.'), findsNothing);
  });

  testWidgets('F20_remove_friend_asks_first', (tester) async {
    final sam = _p('sam', name: 'Sam');
    final repo = FakeSocialRepository(
      me: _p('me'),
      edges: [
        FriendEdge(
          id: 'f1',
          other: sam,
          status: FriendStatus.accepted,
          incoming: false,
        ),
      ],
    );
    await _pump(tester, const FriendsScreen(), repo: repo);
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove friend'));
    await tester.pumpAndSettle();

    expect(find.text('Remove Sam?'), findsOneWidget);
    expect(repo.calls, isNot(contains('remove:sam')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.calls, isNot(contains('remove:sam')));

    await tester.tap(find.text('Remove friend'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_remove_friend')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('remove:sam'));
  });

  testWidgets('F27_no_display_name_shows_the_handle_once', (tester) async {
    final repo = FakeSocialRepository(
      me: _p('me'),
      edges: [
        FriendEdge(
          id: 'f1',
          other: _p('sam'),
          status: FriendStatus.accepted,
          incoming: false,
        ),
      ],
    );
    await _pump(tester, const FriendsScreen(), repo: repo);
    expect(find.text('@sam'), findsOneWidget);

    await tester.tap(find.text('@sam'));
    await tester.pumpAndSettle();
    final inSheet = find.descendant(
      of: find.byType(UserProfileSheet),
      matching: find.text('@sam'),
    );
    expect(inSheet, findsOneWidget);
  });

  group('reminder tile (F22, F25)', () {
    Future<FakePushNotificationService> pumpTile(
      WidgetTester tester,
      NotificationAuthStatus status,
    ) async {
      final push = FakePushNotificationService(status: status);
      await _pump(
        tester,
        const ReminderSettingsTile(),
        prefs: {'reminder.enabled': true},
        overrides: [pushNotificationServiceProvider.overrideWithValue(push)],
      );
      return push;
    }

    testWidgets('denied_shows_off_in_ios_settings', (tester) async {
      final push = await pumpTile(tester, NotificationAuthStatus.denied);
      expect(find.text('Off in iOS Settings'), findsOneWidget);
      expect(find.textContaining('Every day at'), findsNothing);
      await tester.tap(find.byKey(const Key('reminder_open_settings')));
      await tester.pump();
      expect(push.settingsOpened, 1);
    });

    testWidgets('authorized_shows_the_time', (tester) async {
      await pumpTile(tester, NotificationAuthStatus.authorized);
      expect(find.textContaining('Every day at'), findsOneWidget);
      expect(find.text('Open Settings'), findsNothing);
    });
  });
}
