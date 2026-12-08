import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/ui/crew_picker_sheet.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

import 'fake_push_service.dart';
import 'fake_social_repository.dart';

Profile _profile(String id, String username, String name) => Profile(
      userId: id,
      username: username,
      displayName: name,
      discoverableByEmail: true,
    );

final _me = _profile('me-id', 'me_x', 'Me Myself');
final _ana = _profile('ana-id', 'ana', 'Ana');
final _bo = _profile('bo-id', 'bo_x', 'Bo');
final _cy = _profile('cy-id', 'cy_y', 'Cy');

List<FriendEdge> _edges(List<Profile> friends) => [
      for (final f in friends)
        FriendEdge(
          id: 'f-${f.userId}',
          other: f,
          status: FriendStatus.accepted,
          incoming: false,
        ),
    ];

/// The signed-in user. The crew keys have this id.
const _userId = 'me-id';

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Profile? me,
  List<Profile> friends = const [],
  List<String> saved = const [],
  bool hide = false,
  List<String>? visited,
  FakePushNotificationService? push,
}) async {
  SharedPreferences.setMockInitialValues({
    userScopedKey(CrewPreferences.lastCrewKey, _userId)!: saved,
    userScopedKey(CrewPreferences.hideTaskNameKey, _userId)!: hide,
  });
  final prefs = await SharedPreferences.getInstance();
  final repo = FakeSocialRepository(me: me, edges: _edges(friends));
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: CrewRow()),
      ),
      GoRoute(
        path: '/social/username',
        builder: (_, __) {
          visited?.add('/social/username');
          return const Scaffold(body: Text('username screen'));
        },
      ),
      GoRoute(
        path: '/social/friends',
        builder: (_, __) {
          visited?.add('/social/friends');
          return const Scaffold(body: Text('friends screen'));
        },
      ),
    ],
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      socialUserIdProvider.overrideWithValue(_userId),
      socialRepositoryProvider.overrideWithValue(repo),
      if (push != null) pushNotificationServiceProvider.overrideWithValue(push),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('row_defaults_to_last_crew', (tester) async {
    await _pump(
      tester,
      me: _me,
      friends: [_ana, _bo, _cy],
      saved: ['ana-id', 'bo-id', 'cy-id'],
    );

    expect(find.text('3 friends will know if you quit.'), findsOneWidget);
  });

  testWidgets('one_friend_uses_singular_text', (tester) async {
    await _pump(tester, me: _me, friends: [_ana, _bo], saved: ['ana-id']);

    expect(find.text('1 friend will know if you quit.'), findsOneWidget);
  });

  testWidgets('zero_crew_text', (tester) async {
    await _pump(tester, me: _me, friends: [_ana]);

    expect(find.text('No crew. Quits stay private.'), findsOneWidget);
  });

  testWidgets('ex_friend_is_filtered_out_of_the_pending_choice',
      (tester) async {
    final container = await _pump(
      tester,
      me: _me,
      friends: [_ana, _bo],
      saved: ['ana-id', 'bo-id', 'gone-id'],
      hide: true,
    );

    expect(find.text('2 friends will know if you quit.'), findsOneWidget);
    final pending = container.read(pendingCrewChoiceProvider);
    expect(pending?.memberIds, ['ana-id', 'bo-id']);
    expect(pending?.hideTaskName, isTrue);
  });

  testWidgets('picker_updates_pending_choice', (tester) async {
    final container = await _pump(
      tester,
      me: _me,
      friends: [_ana, _bo, _cy],
      saved: ['ana-id', 'bo-id', 'cy-id'],
    );

    await tester.tap(find.text('3 friends will know if you quit.'));
    await tester.pumpAndSettle();
    expect(find.text('@ana'), findsOneWidget);

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Bo'));
    await tester.tap(find.widgetWithText(SwitchListTile, 'Hide task name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final pending = container.read(pendingCrewChoiceProvider);
    expect(pending?.memberIds, ['ana-id', 'cy-id']);
    expect(pending?.hideTaskName, isTrue);
    expect(find.text('2 friends will know if you quit.'), findsOneWidget);
  });

  testWidgets('done_with_a_crew_asks_for_push_permission_once', (tester) async {
    final push = FakePushNotificationService();
    await _pump(
      tester,
      me: _me,
      friends: [_ana, _bo],
      saved: ['ana-id'],
      push: push,
    );

    await tester.tap(find.text('1 friend will know if you quit.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 1);
  });

  testWidgets('done_with_an_empty_crew_does_not_ask_for_push_permission',
      (tester) async {
    final push = FakePushNotificationService();
    await _pump(tester, me: _me, friends: [_ana], push: push);

    await tester.tap(find.text('No crew. Quits stay private.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, 0);
  });

  testWidgets('picker_without_friends_links_to_friends_screen',
      (tester) async {
    final visited = <String>[];
    await _pump(tester, me: _me, visited: visited);

    await tester.tap(find.text('No crew. Quits stay private.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find friends'));
    await tester.pumpAndSettle();

    expect(visited, ['/social/friends']);
  });

  testWidgets('no_profile_hides_row', (tester) async {
    final visited = <String>[];
    await _pump(tester, friends: [_ana], visited: visited);

    expect(find.text('Set up a username to add a crew'), findsOneWidget);
    await tester.tap(find.text('Set up a username to add a crew'));
    await tester.pumpAndSettle();

    expect(visited, ['/social/username']);
  });
}
