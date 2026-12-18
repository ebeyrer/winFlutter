// Crew consent: models, copy, the lock
// screen answers and the Crew tab widgets.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/social_badge.dart';
import 'package:win_flutter/features/social/ui/crew_consent_widgets.dart';
import 'package:win_flutter/features/social/ui/crew_picker_sheet.dart'
    show crewRowText, refereeCandidates;
import 'package:win_flutter/features/social/ui/crew_screen.dart';
import 'package:win_flutter/platform/push/notification_action_router.dart';

import 'package:win_flutter/features/social/ui/alerts_screen.dart';

import 'crew_fixtures.dart';
import 'fake_social_repository.dart';

const _sam = Profile(
  userId: 'sam',
  username: 'sam',
  displayName: 'Sam',
  discoverableByEmail: true,
);

CrewInvite _invite({bool referee = false, String id = 's9'}) => CrewInvite(
      sessionId: id,
      owner: _sam,
      startedAt: crewNow,
      plannedEndAt: crewNow.add(const Duration(minutes: 50)),
      taskTitle: 'Deck',
      isReferee: referee,
      stakeCents: referee ? 1000 : null,
      stakeCharity: referee ? 'Red Cross' : null,
      stakeState: referee ? CrewStakeState.pending : CrewStakeState.none,
    );

Future<void> _pump(WidgetTester tester, FakeSocialRepository repo,
    {Widget child = const CrewScreen(),}) async {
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
}

void main() {
  group('models', () {
    test('CrewInvite reads the referee question', () {
      final i = CrewInvite.fromJson({
        'session_id': 's1',
        'owner_id': 'sam',
        'username': 'sam',
        'display_name': 'Sam',
        'started_at': '2026-12-14T10:00:00Z',
        'planned_end_at': '2026-12-14T10:50:00Z',
        'task_title': null,
        'status': 'invited',
        'is_referee': true,
        'stake_cents': 1000,
        'stake_charity': 'Red Cross',
        'stake_status': 'pending',
        'stake_answer_by': '2026-12-14T10:10:00Z',
      });
      expect(i.minutes, 50);
      expect(i.asksReferee, isTrue);
      expect(crewInviteTitle(i), 'Sam wants you on a 50-min session');
      expect(crewInviteRefereeText(i), contains(r'$10 stake to Red Cross'));
    });

    test('CrewRsvps reads the answers and the stake', () {
      final r = CrewRsvps.fromJson({
        'session_id': 's1',
        'stake_status': 'expired',
        'members': [
          {
            'member_id': 'a',
            'username': 'a',
            'display_name': null,
            'status': 'in',
            'is_referee': true,
          },
          {'member_id': 'b', 'username': 'b', 'status': 'invited'},
        ],
      });
      expect(r.count(CrewRsvp.inCrew), 1);
      expect(r.count(CrewRsvp.invited), 1);
      expect(r.stakeState.isOff, isTrue);
      expect(stakeStateText(r.stakeState), contains('did not answer'));
    });

    test('the badge counts crew invites', () {
      final b = SocialBadgeCounts.fromJson({
        'incoming_requests': 1,
        'unseen_alerts': 0,
        'open_exit_requests': 0,
        'crew_invites': 2,
      });
      expect(b.crewInvites, 2);
      expect(b.total, 3);
    });
  });

  group('crew picker copy', () {
    test('the crew row says friends are invited', () {
      expect(crewRowText(1), startsWith('1 friend invited'));
      expect(crewRowText(3), startsWith('3 friends invited'));
    });

    test('friends who never referee are not candidates', () {
      final ana = _sam.copyWithId('ana');
      expect(
        refereeCandidates([_sam, ana], {'sam'}).map((p) => p.userId),
        ['ana'],
      );
    });
  });

  group('lock screen answers', () {
    late FakeSocialRepository repo;
    late NotificationActionRouter router;

    setUp(() {
      repo = FakeSocialRepository(me: crewMe);
      router = NotificationActionRouter(() => repo);
    });

    test('CREW_* actions answer the invite of the session', () async {
      for (final action in ['CREW_IN', 'CREW_DECLINE', 'CREW_REFEREE']) {
        expect(
          await router.handle(
            NotificationAction(action: action, sessionId: 's1'),
          ),
          isTrue,
        );
      }
      expect(repo.calls, [
        'answerInvite:s1:true:null',
        'answerInvite:s1:false:null',
        'answerInvite:s1:true:true',
      ]);
    });

    test('the native map carries session_id', () {
      final a = NotificationAction.fromMap({
        'action': 'CREW_IN',
        'session_id': ' s1 ',
        'uid': 'u1',
      });
      expect(a?.sessionId, 's1');
    });

    test('an action with no session id is dropped', () async {
      expect(await router.handle(const NotificationAction(action: 'CREW_IN')),
          isTrue,);
      expect(repo.calls, isEmpty);
    });

    test('offline: the action stays queued', () async {
      repo.offline = true;
      expect(
        await router.handle(
          const NotificationAction(action: 'CREW_IN', sessionId: 's1'),
        ),
        isFalse,
      );
    });
  });

  group('crew tab', () {
    testWidgets('an invite says yes', (tester) async {
      final repo = fullRepo()..inviteList = [_invite()];
      await _pump(tester, repo);
      expect(find.text('Invites'), findsOneWidget);
      expect(find.text('Sam wants you on a 50-min session'), findsOneWidget);
      await tester.tap(find.text("I'm in"));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('answerInvite:s9:true:null'));
      expect(find.text('Invites'), findsNothing);
    });

    testWidgets('the referee accepts the stake', (tester) async {
      final repo = fullRepo()..inviteList = [_invite(referee: true)];
      await _pump(tester, repo);
      expect(find.textContaining('as referee'), findsOneWidget);
      await tester.tap(find.text("I'm in + referee"));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('answerInvite:s9:true:true'));
      expect(find.text('You are in, and you are the referee.'), findsOneWidget);
    });

    testWidgets('not tonight declines', (tester) async {
      final repo = fullRepo()..inviteList = [_invite(referee: true)];
      await _pump(tester, repo);
      await tester.tap(find.text('Not tonight'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('answerInvite:s9:false:null'));
    });

    testWidgets('leave an ongoing session', (tester) async {
      final repo = fullRepo();
      await _pump(tester, repo);
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave this crew'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Leave'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('leaveCrew:x1'));
      expect(find.text('Write the essay'), findsNothing);
    });

    testWidgets('tell me when friends struggle is off by default',
        (tester) async {
      final repo = fullRepo();
      await _pump(tester, repo, child: const AlertsScreen());
      await tester.tap(find.byTooltip('Crew notifications'));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(
        SwitchListTile,
        'Tell me when friends struggle',
      );
      await tester.ensureVisible(tile);
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('friendStruggles:true'));
    });
  });

  testWidgets('per-friend settings', (tester) async {
    final repo = fullRepo();
    await _pump(
      tester,
      repo,
      child: const FriendSettingsTiles(friend: _sam),
    );
    await tester.tap(find.text('Never make me referee'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(repo.calls, [
      'friendSettings:sam:false:false:true',
      'friendSettings:sam:true:false:true',
    ]);
    expect(repo.friendSettingsById['sam']?.muted, isTrue);
  });
}

extension on Profile {
  Profile copyWithId(String id) => Profile(
        userId: id,
        username: id,
        displayName: displayName,
        discoverableByEmail: true,
      );
}
