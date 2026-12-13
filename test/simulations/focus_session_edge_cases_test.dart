// Journey 3: focus session edge cases (persona "Alex", a crew session with
// Sam). Runs the real ActiveFocusSessionController and CrewSessionService on
// SimServer.
//
// Time: the app reads DateTime.now() directly (no injectable clock), and
// fake_async does not change DateTime.now(). So "time passed" is simulated
// by (a) a session saved in prefs with past timestamps, as a killed or
// backgrounded app leaves it, and (b) the SimServer clock, which a test can
// move. See the report, "What could not be simulated".

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/focus/local_focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/account/account_deletion_service.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/features/focus/focus_session_stats_controller.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';

import 'support/sim_fakes.dart';

const a = 'alex-id';
const b = 'sam-id';

SimServer _friends() {
  final s = SimServer()
    ..addUser(a, 'alex', displayName: 'Alex')
    ..addUser(b, 'sam', displayName: 'Sam');
  s.sendRequest(a, b);
  s.respond(b, s.edgesFor(b).single.id, true);
  return s;
}

Future<SharedPreferences> _freshPrefs([Map<String, Object> v = const {}]) async {
  SharedPreferences.setMockInitialValues(v);
  return SharedPreferences.getInstance();
}

/// Writes what a killed app leaves behind: an active local session and the
/// crew session id, both started [ago] for [length].
Future<FocusSession> _leaveRunningSession(
  SharedPreferences prefs,
  SimServer server, {
  required Duration ago,
  Duration length = const Duration(minutes: 25),
}) async {
  final start = DateTime.now().subtract(ago);
  final s = FocusSession(
    id: 'sess-${start.microsecondsSinceEpoch}',
    policyId: 'p1',
    startedAt: start,
    plannedEndAt: start.add(length),
    status: FocusSessionStatus.active,
    friction: FocusFrictionSettings.defaults,
    emergencyUnlocksUsed: 0,
  );
  await LocalFocusSessionRepository(prefs).saveActiveSession(s);
  await prefs.setString('${CrewSessionService.activeSessionKey}.$a', s.id);
  // The server saw the start at that time.
  final realNow = server.now;
  server.now = () => start;
  server.startCrew(a, s.id, s.plannedEndAt, [b], 'Write the essay');
  server.now = realNow;
  return s;
}

void main() {
  group('J3 time', () {
    test(
        'J3.1 a session that ends while the app is in the background is '
        'recorded with its planned end, not with the next app open', () async {
      // BUG: reconcileIfExpired() ends the session with endedAt =
      // DateTime.now(), the time the user next opens Today or Focus. A
      // 25-minute session opened 3 hours later counts as 205 focus minutes
      // in the history and the stats (focus_session_controller.dart:232).
      final server = _friends();
      final prefs = await _freshPrefs();
      await _leaveRunningSession(prefs, server,
          ago: const Duration(hours: 3, minutes: 25),);
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      await alex.focus.reconcileIfExpired();
      await alex.drain();
      final history =
          await alex.container.read(focusSessionHistoryProvider.future);
      final stats = computeStats(history);
      expect(history.single.endReason, FocusSessionEndReason.completed);
      expect(stats.totalFocusMinutes, 25);
      alex.kill();
    }, skip: 'BUG: a session that ended in the background counts until the next app open',);

    test(
        'J3.2 a session that completes while the phone is in a pocket for '
        '30+ min makes a "never checked in" alert for the crew', () async {
      // BUG (high): nothing reports the natural end of a crew session until
      // the app runs reconcileIfExpired() on Today or Focus. iOS suspends
      // the app, so the heartbeat stops. detect_went_dark runs each minute
      // and, 30 min after the planned end, pushes "Alex never checked in
      // from focus" to Sam, for a session that Alex completed.
      final server = _friends();
      final prefs = await _freshPrefs();
      final s = await _leaveRunningSession(prefs, server,
          ago: const Duration(minutes: 60),);
      server.runWentDarkJob(); // planned end + 35 min
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      await alex.focus.reconcileIfExpired();
      await alex.drain();
      expect(server.endReasonOf(s.id), 'completed');
      expect(server.alertsFor(b), isEmpty,
          reason: 'a completed session must not alert the crew',);
      alex.kill();
    }, skip: 'BUG: a completed crew session whose app stays closed 30 min gets a went_dark alert',);

    test('J3.2b (actual) the went_dark alert reaches Sam', () async {
      final server = _friends();
      final prefs = await _freshPrefs();
      await _leaveRunningSession(prefs, server, ago: const Duration(minutes: 60));
      server.runWentDarkJob();
      expect(server.alertsFor(b).single.kind, AlertKind.wentDark);
      expect(server.pushes.last.text, contains('never checked in'));
    });

    test(
        'J3.3 the persisted session has no time zone: a relaunch after '
        'travel moves the planned end', () async {
      // BUG: FocusSession.toJson() writes local times with no offset
      // ("2026-12-13T10:25:00.000"). After a flight to another zone, a
      // relaunch parses the same digits as the new local time. The countdown
      // on Today and Focus then shifts by the zone change, while the iOS
      // block ends on the real time. The crew queue already uses UTC.
      final s = FocusSession(
        id: 'x',
        policyId: 'p1',
        startedAt: DateTime(2026, 12, 13, 10),
        plannedEndAt: DateTime(2026, 12, 13, 10, 25),
        status: FocusSessionStatus.active,
        emergencyUnlocksUsed: 0,
      );
      final raw = s.toJson()['plannedEndAt']! as String;
      expect(raw.endsWith('Z') || RegExp(r'[+-]\d\d:\d\d$').hasMatch(raw),
          isTrue, reason: raw,);
    }, skip: 'BUG: focus session times are saved without a zone',);

    test(
        'J3.4 device clock 1 h ahead: the local session "completes" at once, '
        'the server still sends a quit alert', () async {
      // WEIRD: with the clock moved forward, Today/Focus see the time as up
      // and end the session as completed (a W celebration can play). The
      // server corrects the clock with p_client_now and turns the end into
      // an early exit with an alert. The user sees a win, the crew a quit.
      final server = _friends();
      final prefs = await _freshPrefs();
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      final s = await alex.start(crew: [b]);
      // From now on the device is 1 h ahead of the server.
      final realNow = server.now;
      server.now = () => realNow().subtract(const Duration(hours: 1));
      await alex.focus
          .endSession(reason: FocusSessionEndReason.completed);
      await alex.drain();
      expect(server.endReasonOf(s.id), 'early_exit');
      expect(server.alertsFor(b), hasLength(1));
      alex.kill();
    });

    test(
        'J3.5 ending by hand with 50 s left still sends a quit alert '
        '(the 60 s grace is only for "completed")', () async {
      // WEIRD: end_crew_session forgives an end up to 60 s early only when
      // the client says "completed". "Hold to end early" in the last minute
      // sends early_exit, so the crew gets "Alex quit, 1 min left".
      final server = _friends();
      final alex = await SimDevice.boot(
          prefs: await _freshPrefs(), userId: a, repo: server.repoFor(a),);
      final s = await alex.start(
          crew: [b], duration: const Duration(seconds: 50),);
      await alex.endEarly();
      await alex.drain();
      expect(server.endReasonOf(s.id), 'early_exit');
      expect(server.alertsFor(b).single.minutesLeft, 1);
      alex.kill();
    });

    test('J3.6 a session across midnight counts on the day it started',
        () {
      // OK: the stats bucket a session by startedAt. Score and day results do
      // not use focus sessions, so midnight changes nothing there.
      final s = FocusSession(
        id: 'm',
        policyId: 'p1',
        startedAt: DateTime(2026, 12, 12, 23, 55),
        plannedEndAt: DateTime(2026, 12, 13, 0, 20),
        status: FocusSessionStatus.ended,
        endedAt: DateTime(2026, 12, 13, 0, 20),
        endReason: FocusSessionEndReason.completed,
        emergencyUnlocksUsed: 0,
      );
      final stats = computeStats([s]);
      expect(stats.totalFocusMinutes, 25);
      expect(stats.mostProductiveDayOfWeek, DateTime(2026, 12, 12).weekday);
    });
  });

  group('J3 kill, double end, offline', () {
    test('J3.7 app killed mid-session and relaunched: the session and the '
        'crew session come back', () async {
      final server = _friends();
      final prefs = await _freshPrefs();
      final s = await _leaveRunningSession(prefs, server,
          ago: const Duration(minutes: 5),);
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      expect(alex.session?.id, s.id);
      expect(alex.crew.activeSessionId, s.id);
      await alex.crew.onAppStarted();
      expect(server.repoFor(a).calls, isEmpty); // fresh view
      await alex.endEarly();
      await alex.drain();
      expect(server.endReasonOf(s.id), 'early_exit');
      alex.kill();
    });

    test('J3.8 orphan: a crew session with no local session is ended as '
        '"completed" and the server decides', () async {
      final server = _friends();
      final prefs = await _freshPrefs();
      final s = await _leaveRunningSession(prefs, server,
          ago: const Duration(minutes: 5),);
      await prefs.remove('focus_active_session_v1'); // local session lost
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      expect(alex.session, isNull);
      // Only an "end" with no local session ends the orphan. The dashboard
      // shows the start card, so in practice only a remote stop or a
      // sign-out reach this path; else the went_dark job does it.
      await alex.focus.endSession(reason: FocusSessionEndReason.userEarlyExit);
      await alex.drain();
      expect(server.endReasonOf(s.id), 'early_exit',
          reason: '20 min early: the server turns "completed" into a quit',);
      alex.kill();
    });

    test('J3.9 two rapid End taps, or End + a remote stop: one alert, one '
        'history row', () async {
      // OK: _crewEndedSessionId guards the crew report, and the second
      // endSession() sees no active session after the first await.
      final server = _friends();
      final alex = await SimDevice.boot(
          prefs: await _freshPrefs(), userId: a, repo: server.repoFor(a),);
      await alex.start(crew: [b]);
      await Future.wait([
        alex.endEarly(),
        // A remote stop from another device arrives at the same time.
        alex.focus.endSession(reason: FocusSessionEndReason.userEarlyExit),
      ]);
      await alex.drain();
      final history =
          await alex.container.read(focusSessionHistoryProvider.future);
      expect(server.alertsFor(b), hasLength(1));
      expect(history, hasLength(1));
      alex.kill();
    });

    test('J3.10 offline end: queued with the real end time, sent on resume',
        () async {
      final server = _friends();
      final repo = server.repoFor(a);
      final alex = await SimDevice.boot(
          prefs: await _freshPrefs(), userId: a, repo: repo,);
      final s = await alex.start(crew: [b]);
      repo.offline = true;
      await alex.endEarly();
      await alex.drain();
      expect(server.isOpen(s.id), isTrue);
      expect(
          alex.prefs.getString('${CrewSessionService.pendingEndsKey}.$a'),
          isNotNull,);
      repo.offline = false;
      // Network is back. Nothing sends until the app goes to the background
      // and back (onAppResumed) or restarts.
      await alex.drain();
      expect(server.isOpen(s.id), isTrue);
      await alex.crew.onAppResumed();
      expect(server.endReasonOf(s.id), 'early_exit');
      expect(server.alertsFor(b).single.minutesLeft, inInclusiveRange(24, 25));
      alex.kill();
    });
  });

  group('J3 account', () {
    test(
        'J3.11 sign-out mid-session counts as a quit for the crew, and a slow '
        'network loses the end', () async {
      // WEIRD: SignOutService ends the focus session as userEarlyExit, so a
      // sign-out alerts the crew "Alex quit early". With a slow network the
      // end call is still in flight when the token goes away; the queued end
      // is written after the local wipe or wiped with it. The next user's
      // sign-in clears it again, so the server session stays open until
      // went_dark.
      FlutterSecureStorage.setMockInitialValues({});
      final server = _friends();
      final repo = server.repoFor(a)..endLatency = const Duration(milliseconds: 50);
      final prefs = await _freshPrefs();
      final alex = await SimDevice.boot(prefs: prefs, userId: a, repo: repo);
      final s = await alex.start(crew: [b]);
      final dir = await Directory.systemTemp.createTemp('so');
      final service = SignOutService(
        signOut: () async => repo.offline = true, // the token is revoked
        isSignedIn: () => false,
        cleaner: LocalUserDataCleaner(
          prefs: prefs,
          secureStorage: const FlutterSecureStorage(),
          photoStore: ClownPhotoStore(directory: () async => dir),
        ),
        resetUserState: () {},
        endFocusSession: () => endActiveFocusSession(alex.container),
      );
      await service.signOut();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(server.isOpen(s.id), isTrue,
          reason: 'the end never reached the server',);
      // Then Sam's friend Jo signs in on this phone: a different user.
      final jo = await SimDevice.boot(
          prefs: prefs, userId: 'jo-id', repo: server.repoFor('jo-id'),);
      expect(jo.session, isNull);
      expect(jo.crew.activeSessionId, isNull, reason: 'no crew state leaks');
      alex.kill();
      jo.kill();
    });

    test('J3.11b (fast network) a sign-out mid-session alerts the crew as a '
        'quit', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final server = _friends();
      final repo = server.repoFor(a);
      final prefs = await _freshPrefs();
      final alex = await SimDevice.boot(prefs: prefs, userId: a, repo: repo);
      final s = await alex.start(crew: [b]);
      final dir = await Directory.systemTemp.createTemp('so2');
      await SignOutService(
        signOut: () async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          repo.offline = true;
        },
        isSignedIn: () => false,
        cleaner: LocalUserDataCleaner(
          prefs: prefs,
          secureStorage: const FlutterSecureStorage(),
          photoStore: ClownPhotoStore(directory: () async => dir),
        ),
        resetUserState: () {},
        endFocusSession: () => endActiveFocusSession(alex.container),
      ).signOut();
      expect(server.endReasonOf(s.id), 'early_exit');
      expect(server.alertsFor(b), hasLength(1));
      alex.kill();
    });

    test(
        'J3.12 account deletion mid-session cancels the "Focus session '
        'complete" notification', () async {
      // BUG (minor): AccountDeletionService wipes prefs and releases the
      // block, but never calls endSession(), so the scheduled local
      // notification still fires "Focus session complete" for a deleted
      // account. (The server deletes the crew session with no alert: Sam is
      // never told.)
      FlutterSecureStorage.setMockInitialValues({});
      final server = _friends();
      final prefs = await _freshPrefs();
      final alex = await SimDevice.boot(
          prefs: prefs, userId: a, repo: server.repoFor(a),);
      final s = await alex.start(crew: [b]);
      final dir = await Directory.systemTemp.createTemp('del');
      final cleaner = LocalUserDataCleaner(
        prefs: prefs,
        secureStorage: const FlutterSecureStorage(),
        photoStore: ClownPhotoStore(directory: () async => dir),
        releaseRestrictions: () => releaseFocusRestrictions(alex.engine),
      );
      final deletion = AccountDeletionService.withSteps(
        deleteRemote: () async => server.deleteAccount(a),
        signOut: () async {},
        clearLocalData: cleaner.clear,
      );
      await deletion.deleteAccount();
      expect(server.isOpen(s.id), isFalse);
      expect(alex.engine.calls.last, 'end');
      expect(alex.notifications.pending.keys,
          isNot(contains(notificationIdForFocusSession(s.id))),);
      alex.kill();
    }, skip: 'BUG: account deletion leaves the focus-complete notification scheduled',);
  });
}
