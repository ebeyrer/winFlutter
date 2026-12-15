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
import 'package:win_flutter/features/social/ui/friends_screen.dart'
    show shareTextProvider;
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
  VoidCallback? onStartSolo,
  List<String>? shared,
  Map<String, Object> extraPrefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({
    userScopedKey(CrewPreferences.lastCrewKey, _userId)!: saved,
    userScopedKey(CrewPreferences.hideTaskNameKey, _userId)!: hide,
    ...extraPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final repo = FakeSocialRepository(me: me, edges: _edges(friends));
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => Scaffold(
          body: SingleChildScrollView(child: CrewRow(onStartSolo: onStartSolo)),
        ),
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
      shareTextProvider.overrideWithValue((text) async => shared?.add(text)),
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

    expect(find.text('3 friends invited. Those who say yes see if you quit.'), findsOneWidget);
  });

  testWidgets('one_friend_uses_singular_text', (tester) async {
    await _pump(tester, me: _me, friends: [_ana, _bo], saved: ['ana-id']);

    expect(find.text('1 friend invited. If they say yes, they see if you quit.'), findsOneWidget);
  });

  testWidgets('zero_crew_shows_going_solo_with_add_crew', (tester) async {
    await _pump(tester, me: _me, friends: [_ana]);

    expect(
      find.text('Just you today. That counts.'),
      findsOneWidget,
    );
    expect(find.text('Add crew'), findsOneWidget);
    expect(find.text('Invite a friend'), findsNothing);
    // The plain test row has no start callback, so no "Start solo".
    expect(find.text('Start solo'), findsNothing);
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

    expect(find.text('2 friends invited. Those who say yes see if you quit.'), findsOneWidget);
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

    await tester.tap(find.text('3 friends invited. Those who say yes see if you quit.'));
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
    expect(find.text('2 friends invited. Those who say yes see if you quit.'), findsOneWidget);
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

    await tester.tap(find.text('1 friend invited. If they say yes, they see if you quit.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // R2: the primer first, then the system prompt.
    expect(find.text('Let your crew reach you'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notification_primer_enable')));
    await tester.pumpAndSettle();
    expect(push.permissionRequests, 1);
  });

  testWidgets('done_with_an_empty_crew_does_not_ask_for_push_permission',
      (tester) async {
    final push = FakePushNotificationService();
    await _pump(tester, me: _me, friends: [_ana, _bo], push: push);

    await tester.tap(find.byKey(const Key('crew_row_add_crew')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Let your crew reach you'), findsNothing);
    expect(push.statusChecks, 0);
    expect(push.permissionRequests, 0);
  });

  testWidgets('no_profile_hides_row', (tester) async {
    final visited = <String>[];
    await _pump(tester, friends: [_ana], visited: visited);

    expect(find.text('Set up a username to add a crew'), findsOneWidget);
    await tester.tap(find.text('Set up a username to add a crew'));
    await tester.pumpAndSettle();

    expect(visited, ['/social/username']);
  });

  group('start solo (R13)', () {
    testWidgets('start_solo_sets_an_empty_crew_and_starts', (tester) async {
      var started = 0;
      final container = await _pump(
        tester,
        me: _me,
        friends: [_ana],
        onStartSolo: () => started++,
      );

      await tester.tap(find.byKey(const Key('crew_row_start_solo')));
      await tester.pump();

      expect(started, 1);
      expect(container.read(pendingCrewChoiceProvider)?.memberIds, isEmpty);
    });

    testWidgets('zero_friends_offers_invite_a_friend', (tester) async {
      final shared = <String>[];
      await _pump(tester, me: _me, onStartSolo: () {}, shared: shared);

      expect(find.text('Invite a friend'), findsOneWidget);
      expect(find.text('Add crew'), findsNothing);
      expect(find.text('Start solo'), findsOneWidget);

      await tester.tap(find.text('Invite a friend'));
      await tester.pumpAndSettle();
      expect(shared.single, contains('@me_x'));
    });

    testWidgets('a_crew_shows_avatars_and_no_solo_buttons', (tester) async {
      await _pump(
        tester,
        me: _me,
        friends: [_ana, _bo],
        saved: ['ana-id', 'bo-id'],
        onStartSolo: () {},
      );

      expect(find.text('2 friends invited. Those who say yes see if you quit.'), findsOneWidget);
      expect(find.text('Start solo'), findsNothing);
      expect(find.text('A'), findsOneWidget); // Ana's initials
      expect(find.text('B'), findsOneWidget);
    });

    testWidgets('avatars_show_at_most_five', (tester) async {
      final many = [
        for (var i = 0; i < 7; i++) _profile('u$i', 'user$i', 'Q$i'),
      ];
      await _pump(
        tester,
        me: _me,
        friends: many,
        saved: [for (final p in many) p.userId],
      );

      expect(find.text('7 friends invited. Those who say yes see if you quit.'), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
    });
  });

  group('stake (R11)', () {
    test('stake_validation', () {
      String? err(int? c, String ch, String? ref) => stakeError(
            amountCents: c,
            charity: ch,
            refereeId: ref,
            crewIds: const ['a', 'b'],
          );
      expect(err(1000, 'Red Cross', 'a'), isNull);
      expect(err(100, 'Red Cross', 'b'), isNull);
      expect(err(10000, 'Red Cross', 'a'), isNull);
      expect(err(99, 'Red Cross', 'a'), contains('\$1 to \$100'));
      expect(err(10001, 'Red Cross', 'a'), contains('\$1 to \$100'));
      expect(err(null, 'Red Cross', 'a'), isNotNull);
      expect(err(1000, '   ', 'a'), 'Name the charity.');
      expect(err(1000, 'x' * 81, 'a'), contains('80'));
      expect(err(1000, 'Red Cross', 'z'), contains('referee'));
      expect(err(1000, 'Red Cross', null), contains('referee'));
    });

    test('parse_and_format_dollars', () {
      expect(parseStakeDollars('12'), 1200);
      expect(parseStakeDollars('12.5'), 1250);
      expect(parseStakeDollars(r'$7'), 700);
      expect(parseStakeDollars(''), isNull);
      expect(parseStakeDollars('abc'), isNull);
      expect(formatStakeCents(1000), r'$10');
      expect(formatStakeCents(1250), r'$12.50');
    });

    testWidgets('picker_stake_goes_into_the_choice', (tester) async {
      final container = await _pump(
        tester,
        me: _me,
        friends: [_ana, _bo],
        saved: ['ana-id', 'bo-id'],
      );

      await tester.tap(find.text('2 friends invited. Those who say yes see if you quit.'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('stake_switch')),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const Key('stake_switch')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Win the Year never charges you. If you quit early, you owe this '
          'to the charity and your referee checks.',
        ),
        findsOneWidget,
      );

      // No charity yet: Done is off and the form says why.
      expect(find.text('Name the charity.'), findsOneWidget);
      final done = find.byKey(const Key('crew_picker_done'));
      expect(tester.widget<FilledButton>(done).onPressed, isNull);

      await tester.tap(find.byKey(const Key('stake_chip_2000')));
      await tester.enterText(
        find.byKey(const Key('stake_charity_field')),
        'Red Cross',
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
      await tester.tap(done);
      await tester.pumpAndSettle();

      final stake = container.read(pendingCrewChoiceProvider)?.stake;
      expect(stake?.amountCents, 2000);
      expect(stake?.charity, 'Red Cross');
      expect(stake?.refereeId, 'ana-id'); // the first crew member
      expect(find.byKey(const Key('crew_row_stake')), findsOneWidget);
      expect(find.text(r'$20 to Red Cross if you quit'), findsOneWidget);
    });

    testWidgets('custom_amount_out_of_range_blocks_done', (tester) async {
      await _pump(tester, me: _me, friends: [_ana], saved: ['ana-id']);

      await tester.tap(find.text('1 friend invited. If they say yes, they see if you quit.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stake_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stake_chip_custom')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('stake_custom_field')),
        '150',
      );
      await tester.enterText(
        find.byKey(const Key('stake_charity_field')),
        'Oxfam',
      );
      await tester.pumpAndSettle();

      expect(find.text(r'Pick an amount from $1 to $100.'), findsOneWidget);
      final done = find.byKey(const Key('crew_picker_done'));
      expect(tester.widget<FilledButton>(done).onPressed, isNull);
    });

    testWidgets('saved_stake_loads_when_referee_is_in_the_crew',
        (tester) async {
      String k(String base) => userScopedKey(base, _userId)!;
      final container = await _pump(
        tester,
        me: _me,
        friends: [_ana, _bo],
        saved: ['ana-id', 'bo-id'],
        extraPrefs: {
          k(CrewPreferences.stakeOnKey): true,
          k(CrewPreferences.stakeCentsKey): 500,
          k(CrewPreferences.stakeCharityKey): 'UNICEF',
          k(CrewPreferences.stakeRefereeKey): 'bo-id',
        },
      );

      expect(find.text(r'$5 to UNICEF if you quit'), findsOneWidget);
      final saved = await container.read(crewPreferencesProvider).load();
      expect(saved.stake?.refereeId, 'bo-id');
      // A crew without the referee drops the stake.
      expect(saved.withMembers(['ana-id']).stake, isNull);
    });
  });
}
