// The Mac companion: the iPhone session on the Mac, crew starts from the
// Mac, and Mac notifications for crew events.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/focus/supabase_focus_session_sync.dart';
import 'package:win_flutter/data/focus/synced_focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/focus_ticker_provider.dart';
import 'package:win_flutter/features/focus/remote_focus_session_provider.dart';
import 'package:win_flutter/features/focus/ui/companion_session_card.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/mac_crew_alerts.dart';

import '../social/fake_social_repository.dart';

class _FakeSync implements SupabaseFocusSessionSync {
  RemoteFocusSession? row;
  Object? error;
  final List<String> cleared = [];
  final List<String> saved = [];

  @override
  Future<RemoteFocusSession?> getActiveSession() async {
    if (error != null) throw error!;
    return row;
  }

  @override
  Future<void> saveActiveSession(
    FocusSession session, {
    required String sourcePlatform,
  }) async {
    saved.add(session.id);
  }

  @override
  Future<void> clearActiveSession({required String sessionId}) async {
    cleared.add(sessionId);
  }
}

Profile _p(String id, String name) => Profile(
      userId: id,
      username: id,
      displayName: name,
      discoverableByEmail: true,
    );

RemoteFocusSession _remote({
  String id = 's1',
  String platform = 'iOS',
  Duration left = const Duration(minutes: 20),
}) {
  final now = DateTime.now();
  return RemoteFocusSession(
    sessionId: id,
    policyId: 'p',
    startedAt: now.subtract(const Duration(minutes: 5)),
    plannedEndAt: now.add(left),
    emergencyUnlocksUsed: 0,
    sourcePlatform: platform,
    updatedAt: now,
  );
}

FocusSession _local(String id) {
  final now = DateTime.now();
  return FocusSession(
    id: id,
    policyId: 'p',
    startedAt: now,
    plannedEndAt: now.add(const Duration(minutes: 25)),
    status: FocusSessionStatus.active,
    emergencyUnlocksUsed: 0,
  );
}

void main() {
  group('crew wire form of a remote start', () {
    test('round trip keeps members, hidden task and stake', () {
      const choice = CrewChoice(
        memberIds: ['sam', 'ana'],
        hideTaskName: true,
        stake: CrewStake(amountCents: 1000, charity: 'Food bank', refereeId: 'sam'),
      );
      final back = crewChoiceFromWire(crewChoiceToWire(choice))!;
      expect(back.memberIds, ['sam', 'ana']);
      expect(back.hideTaskName, isTrue);
      expect(back.stake?.amountCents, 1000);
      expect(back.stake?.charity, 'Food bank');
      expect(back.stake?.refereeId, 'sam');
    });

    test('null keeps the iPhone crew; an empty list is solo', () {
      expect(crewChoiceFromWire(null), isNull);
      expect(crewChoiceFromWire({'hide_task_name': true}), isNull);
      final solo = crewChoiceFromWire(crewChoiceToWire(CrewChoice.none))!;
      expect(solo.memberIds, isEmpty);
    });

    test('a stake with a referee outside the crew is dropped', () {
      final c = crewChoiceFromWire({
        'member_ids': ['ana'],
        'stake': {'amount_cents': 500, 'charity': 'X', 'referee_id': 'sam'},
      })!;
      expect(c.memberIds, ['ana']);
      expect(c.stake, isNull);
    });
  });

  group('fetchCompanionSession', () {
    test('an iPhone session comes with its crew', () async {
      final sync = _FakeSync()..row = _remote();
      final repo = FakeSocialRepository()
        ..ownCrewSessions['s1'] = OwnCrewSession(
          sessionId: 's1',
          memberIds: const ['sam'],
          plannedEndAt: DateTime.now(),
          pausedAt: DateTime.now(),
        );
      final c = (await fetchCompanionSession(sync, repo))!;
      expect(c.session.sessionId, 's1');
      expect(c.isCrew, isTrue);
      expect(c.isPaused, isTrue);
    });

    test('a solo session has no crew', () async {
      final sync = _FakeSync()..row = _remote();
      final c = (await fetchCompanionSession(sync, FakeSocialRepository()))!;
      expect(c.isCrew, isFalse);
    });

    test('a stale Mac row, an ended row and an error give null', () async {
      final sync = _FakeSync()..row = _remote(platform: 'macOS');
      expect(await fetchCompanionSession(sync, null), isNull);

      sync.row = _remote(left: const Duration(minutes: -1));
      expect(await fetchCompanionSession(sync, null), isNull);

      sync
        ..row = _remote()
        ..error = Exception('offline');
      expect(await fetchCompanionSession(sync, null), isNull);
    });

    test('an ended crew session is not shown as crew', () async {
      final sync = _FakeSync()..row = _remote();
      final repo = FakeSocialRepository()
        ..ownCrewSessions['s1'] = OwnCrewSession(
          sessionId: 's1',
          memberIds: const ['sam'],
          plannedEndAt: DateTime.now(),
          endedAt: DateTime.now(),
        );
      final c = (await fetchCompanionSession(sync, repo))!;
      expect(c.isCrew, isFalse);
    });
  });

  group('SyncedFocusSessionRepository', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('the Mac never takes the iPhone session as its own', () async {
      final sync = _FakeSync()..row = _remote();
      final repo = SyncedFocusSessionRepository(prefs: prefs, remoteSync: sync);
      expect(await repo.getActiveSession(), isNull);
    });

    test('a clear removes only this device row', () async {
      final sync = _FakeSync()..row = _remote();
      final repo = SyncedFocusSessionRepository(prefs: prefs, remoteSync: sync);

      // No local session: the row belongs to another device.
      await repo.clearActiveSession();
      expect(sync.cleared, isEmpty);

      await repo.saveActiveSession(_local('mac-1'));
      await repo.clearActiveSession();
      expect(sync.cleared, ['mac-1']);
    });
  });

  group('MacCrewAlerts', () {
    late FakeSocialRepository repo;
    late List<CrewEventNotice> shown;
    late MacCrewAlerts alerts;

    setUp(() {
      repo = FakeSocialRepository(me: _p('me', 'Evan'));
      shown = [];
      alerts = MacCrewAlerts(
        repository: repo,
        myUserId: 'me',
        notify: (n) async => shown.add(n),
      );
    });

    QuitAlert alert(String id, Profile owner) => QuitAlert(
          id: id,
          sessionId: 's-$id',
          owner: owner,
          kind: AlertKind.earlyExit,
          minutesLeft: 12,
          minutesIn: 13,
          taskTitle: 'Deck',
          createdAt: DateTime.now().add(const Duration(seconds: 5)),
        );

    test('the first counts are the baseline and show nothing', () async {
      repo.alertList = [alert('old', _p('sam', 'Sam'))];
      await alerts.onCounts(const SocialBadgeCounts(unseenAlerts: 1));
      expect(shown, isEmpty);
    });

    test('a new quit alert of a friend shows the push text', () async {
      await alerts.onCounts(SocialBadgeCounts.zero);
      repo.alertList = [alert('a1', _p('sam', 'Sam')), alert('a2', _p('me', 'Evan'))];
      await alerts.onCounts(const SocialBadgeCounts(unseenAlerts: 2));
      expect(shown.map((n) => n.body), ['Sam quit focus 12 min early. Task: Deck.']);
      expect(shown.single.route, '/social/alerts/a1');

      // The same alert never shows twice.
      await alerts.onCounts(const SocialBadgeCounts(unseenAlerts: 3));
      expect(shown, hasLength(1));
    });

    test('exit requests, friend requests and crew starts show', () async {
      await alerts.onCounts(SocialBadgeCounts.zero);
      final now = DateTime.now();
      repo.activityList = [
        CrewActivity(
          sessionId: 'x1',
          owner: _p('ana', 'Ana'),
          startedAt: now,
          plannedEndAt: now.add(const Duration(minutes: 25)),
        ),
      ];
      await alerts.onCounts(
        const SocialBadgeCounts(openExitRequests: 1, incomingRequests: 1),
      );
      expect(shown.map((n) => n.body), [
        'A friend wants to leave focus. Stay or let go?',
        'Someone wants to be your accountability friend.',
        'Ana started 25 min of focus. You are on the crew.',
      ]);
    });
  });

  group('companion card', () {
    test('crew text and time format', () {
      final friends = [_p('sam', 'Sam'), _p('ana', 'Ana'), _p('jo', 'Jo')];
      expect(
        companionCrewText(const ['sam', 'ana', 'jo'], friends),
        'Sam, Ana and Jo will know if you quit.',
      );
      expect(companionCrewText(const ['sam', 'zz'], friends),
          '2 friends will know if you quit.',);
      expect(formatCompanionRemaining(const Duration(minutes: 24, seconds: 9)),
          '24:09',);
      expect(
        formatCompanionRemaining(const Duration(hours: 1, minutes: 5, seconds: 9)),
        '1:05:09',
      );
      expect(formatCompanionRemaining(const Duration(seconds: -3)), '0:00');
    });

    Future<void> pump(
      WidgetTester tester,
      CompanionSession c, {
      required List<String> stops,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nowTickerProvider
                .overrideWith((ref) => Stream.value(DateTime.now())),
            acceptedFriendsProvider.overrideWith((ref) async => [_p('sam', 'Sam')]),
            companionStopSenderProvider.overrideWithValue(() async {
              stops.add('stop');
            }),
          ],
          child: MaterialApp(
            home: Scaffold(body: CompanionSessionCard(companion: c)),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a crew session cannot be stopped from the Mac', (tester) async {
      final stops = <String>[];
      await pump(
        tester,
        CompanionSession(
          session: _remote(),
          crew: OwnCrewSession(
            sessionId: 's1',
            memberIds: const ['sam'],
            plannedEndAt: DateTime.now(),
            stakeCents: 1000,
            stakeCharity: 'Food bank',
          ),
        ),
        stops: stops,
      );
      expect(find.text('Focus is running on your iPhone'), findsOneWidget);
      expect(find.text('Sam will know if you quit.'), findsOneWidget);
      expect(find.text('\$10 to Food bank if you quit'), findsOneWidget);
      expect(find.byKey(const Key('companion_session_stop')), findsNothing);
      expect(find.byKey(const Key('companion_session_crew_note')), findsOneWidget);
    });

    testWidgets('a solo session can be stopped from the Mac', (tester) async {
      final stops = <String>[];
      await pump(tester, CompanionSession(session: _remote()), stops: stops);
      expect(find.text('Solo session'), findsOneWidget);
      await tester.tap(find.byKey(const Key('companion_session_stop')));
      await tester.pump();
      expect(stops, ['stop']);
      expect(find.text('Waiting for your iPhone…'), findsOneWidget);
    });

    testWidgets('a paused crew session shows the pause', (tester) async {
      final now = DateTime.now();
      await pump(
        tester,
        CompanionSession(
          session: _remote(),
          crew: OwnCrewSession(
            sessionId: 's1',
            memberIds: const ['sam'],
            plannedEndAt: now,
            pausedAt: now,
          ),
        ),
        stops: [],
      );
      expect(find.text('Paused for a call'), findsOneWidget);
    });
  });
}
