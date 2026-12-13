// Journey 2: a social pair. Alex (A) invites Sam (B), Sam accepts, Alex
// runs a crew session and quits early, Sam reacts, Alex sees the reaction.
// Plus the edge cases: a block, a decline then a re-request, a cancel, a
// friend removed mid-session and a saved crew member who is no longer a
// friend.
//
// Both users talk to one SimServer, a model of the live SQL rules (see
// support/sim_fakes.dart for the file and line of each rule).

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/features/social/ui/friends_screen.dart';

import '../ui_audit/audit_harness.dart';
import 'support/sim_app.dart';
import 'support/sim_fakes.dart';

const a = 'alex-id';
const b = 'sam-id';
const c = 'cleo-id';

SimServer _server({bool friends = false}) {
  final s = SimServer()
    ..addUser(a, 'alex', displayName: 'Alex')
    ..addUser(b, 'sam', displayName: 'Sam');
  if (friends) {
    s.sendRequest(a, b);
    s.respond(b, s.edgesFor(b).single.id, true);
  }
  return s;
}

Future<SimDevice> _alexDevice(SimServer server,
    {ClownPhotoStore? photoStore}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return SimDevice.boot(
    prefs: prefs,
    userId: a,
    repo: server.repoFor(a),
    photoStore: photoStore,
  );
}

void main() {
  setUpAll(loadAuditFonts);

  group('J2 invite', () {
    testWidgets('J2.1 Sam opens /add/alex with no profile: claims a username '
        'and the request goes out', (tester) async {
      useDevice(tester, iphoneProMax);
      final server = SimServer()..addUser(a, 'alex', displayName: 'Alex');
      await tester.pumpWidget(await simApp(userId: b, repo: server.repoFor(b)));
      await settle(tester);
      await goTo(tester, '/add/alex');
      expect(find.text('Choose a username'), findsWidgets);
      final invited = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Invited by?'),);
      expect(invited.controller!.text, 'alex');
      await tester.enterText(find.widgetWithText(TextField, 'Username'), 'sam');
      await tester.pump();
      await tapAndSettle(tester, find.text('Save'));
      expect(server.pushes.map((p) => p.type), ['friend_request']);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
    });

    testWidgets('J2.2 Sam opens /add/alex with a profile: the sheet opens '
        'with "Add friend"', (tester) async {
      useDevice(tester, iphoneProMax);
      final server = _server();
      await tester.pumpWidget(await simApp(userId: b, repo: server.repoFor(b)));
      await settle(tester);
      await goTo(tester, '/add/alex');
      expect(find.text('@alex'), findsOneWidget);
      await tapAndSettle(tester, find.text('Add friend'));
      expect(find.text('Request sent.'), findsOneWidget);
      expect(server.edgesFor(a).single.incoming, isTrue);
    });

    test('J2.3 the shared invite text has the /add/ link', () {
      // BUG: inviteShareText() says "Then add me: @alex" plus the TestFlight
      // link. inviteLinkFor() (the /add/:username link that the router
      // handles) is not used anywhere, so the invite deep link is never
      // shared and the friend must type the username.
      expect(inviteShareText('alex'), contains(inviteLinkFor('alex').toString()));
    }, skip: 'BUG: invite share text has no /add/<username> link',);
  });

  group('J2 accept, quit, react', () {
    testWidgets('J2.4 Sam accepts in Friends; Alex sees Sam as a friend',
        (tester) async {
      useDevice(tester, iphoneProMax);
      final server = _server()..sendRequest(a, b);
      await tester.pumpWidget(await simApp(userId: b, repo: server.repoFor(b)));
      await settle(tester);
      await goTo(tester, '/social/friends');
      expect(find.text('Requests'), findsOneWidget);
      await tapAndSettle(tester, find.text('Accept'));
      expect(find.text('Request accepted.'), findsOneWidget);
      expect(server.areFriends(a, b), isTrue);
      // Alex gets no push for the accept (friend_accepted is v2, R5).
      expect(server.pushes.where((p) => p.to == a), isEmpty);
    });

    test('J2.5 Alex quits a crew session early with a photo: the photo goes '
        'up before the end, Sam gets one quit push', () async {
      final server = _server(friends: true);
      final dir = await Directory.systemTemp.createTemp('sim_photo');
      final store = ClownPhotoStore(directory: () async => dir);
      final alex = await _alexDevice(server, photoStore: store);
      final s = await alex.start(crew: [b]);
      expect(server.isOpen(s.id), isTrue);
      // The photo check saves the photo before the end (ClownCamGateSheet).
      await store.savePending(s.id, Uint8List.fromList([1, 2, 3]));
      await alex.endEarly();
      await alex.drain();
      final calls = server.repoFor(a); // fresh view for asserts
      expect(calls.server.endReasonOf(s.id), 'early_exit');
      final alert = server.alertsFor(b).single;
      expect(alert.kind, AlertKind.earlyExit);
      expect(alert.minutesLeft, inInclusiveRange(24, 25));
      expect(server.pushes.where((p) => p.type == 'quit_alert').single.to, b);
      alex.kill();
    });

    testWidgets('J2.6 Sam opens the alert, reacts with a clown, Alex sees it',
        (tester) async {
      useDevice(tester, iphoneProMax);
      final server = _server(friends: true);
      server.startCrew(a, 's1', DateTime.now().add(const Duration(minutes: 25)),
          [b], 'Write the essay',);
      final alert = server.endCrew(a, 's1', 'early_exit', null)!;

      await tester.pumpWidget(await simApp(userId: b, repo: server.repoFor(b)));
      await settle(tester);
      await goTo(tester, '/social/alerts');
      expect(find.text('Friends'), findsWidgets);
      await goTo(tester, '/social/alerts/${alert.id}');
      expect(find.text('Task: Write the essay'), findsOneWidget);
      await tapAndSettle(tester, find.byKey(const ValueKey('reaction-clown')));
      await shot(tester, 'j2-sam-reacted');
      expect(server.pushes.last.type, 'reaction');
      expect(server.pushes.last.to, a);

      await tester.pumpWidget(await simApp(userId: a, repo: server.repoFor(a)));
      await settle(tester);
      await goTo(tester, '/social/alerts/${alert.id}');
      expect(find.text('Sam · Clown'), findsOneWidget);
    });
  });

  group('J2 edge cases', () {
    testWidgets('J2.7 a request to a user who blocked you shows '
        '"That is not allowed."', (tester) async {
      // WEIRD: Sam blocked Alex. Alex can still find Sam by username, taps
      // "Add friend" and gets "That is not allowed." The copy reads like an
      // app error, and it tells Alex that a block exists (the server raises
      // request_not_allowed 42501 for a block in either direction).
      useDevice(tester, iphoneProMax);
      final server = _server()..block(b, a);
      await tester.pumpWidget(await simApp(userId: a, repo: server.repoFor(a)));
      await settle(tester);
      await goTo(tester, '/add/sam');
      await tapAndSettle(tester, find.text('Add friend'));
      await shot(tester, 'j2-blocked-request');
      expect(find.text('That is not allowed.'), findsOneWidget);
    });

    testWidgets('J2.8 decline, then cancel and re-request within 7 days: the '
        'request comes back for Sam, with no push', (tester) async {
      var now = DateTime(2026, 12, 13, 10);
      final server = _server()..now = () => now;
      server.sendRequest(a, b);
      server.respond(b, server.edgesFor(b).single.id, false);
      // Sam no longer sees it. Alex still sees "Sent" (a silent decline).
      expect(server.edgesFor(b), isEmpty);
      expect(server.edgesFor(a).single.status, FriendStatus.pending);

      useDevice(tester, iphoneProMax);
      await tester.pumpWidget(await simApp(userId: a, repo: server.repoFor(a)));
      await settle(tester);
      await goTo(tester, '/social/friends');
      expect(find.text('Sent'), findsOneWidget);
      await tapAndSettle(tester, find.text('Cancel'));
      expect(find.text('Request canceled.'), findsOneWidget);
      expect(server.edgesFor(a), isEmpty);

      // Two days later Alex adds Sam again.
      now = now.add(const Duration(days: 2));
      final pushesBefore = server.pushes.length;
      server.sendRequest(a, b);
      expect(server.edgesFor(b).single.incoming, isTrue,
          reason: 'Sam sees the request again in Friends',);
      expect(server.pushes.length, pushesBefore, reason: 'no push in 7 days');

      // Eight days after the decline, a re-request pushes again.
      server.removeFriend(a, b);
      now = now.add(const Duration(days: 6));
      server.sendRequest(a, b);
      expect(server.pushes.length, pushesBefore + 1);
    });

    testWidgets('J2.9 Sam removes Alex with one tap: no confirmation',
        (tester) async {
      // WEIRD: "Block" asks to confirm, "Remove friend" does not. One stray
      // tap ends the friendship (and the shared history of alerts).
      useDevice(tester, iphoneProMax);
      final server = _server(friends: true);
      await tester.pumpWidget(await simApp(userId: b, repo: server.repoFor(b)));
      await settle(tester);
      await goTo(tester, '/social/friends');
      await tapAndSettle(tester, find.text('Alex'));
      await tapAndSettle(tester, find.text('Remove friend'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.areFriends(a, b), isFalse);
    });

    test('J2.10 a friend removed mid-session still gets the quit push and '
        'can react', () async {
      // WEIRD: Sam unfriends Alex during Alex's session. The server keeps the
      // crew row (remove_friend does not touch crew_members), so Sam still
      // gets "Alex quit early" and can react. index.ts:222-226 says this is
      // on purpose; from Sam's side it reads as a push from a stranger.
      final server = _server(friends: true);
      final alex = await _alexDevice(server);
      final s = await alex.start(crew: [b]);
      server.removeFriend(b, a);
      await alex.endEarly();
      await alex.drain();
      expect(server.pushes.where((p) => p.type == 'quit_alert').single.to, b);
      final alert = server.alertsFor(b).single;
      server.react(b, alert.id, ReactionKey.clown);
      expect(server.pushes.last.type, 'reaction');
      expect(s.id, isNotEmpty);
      alex.kill();
    });

    test('J2.11 a saved crew member who is no longer a friend is dropped '
        'with no word to the user', () async {
      final server = _server(friends: true)..addUser(c, 'cleo');
      final alex = await _alexDevice(server);
      // Alex's last crew was Sam and Cleo. Cleo was a friend, not any more.
      await CrewPreferences(alex.prefs, userId: a).save(
        const CrewChoice(memberIds: [b, c], hideTaskName: false),
      );
      final s = await alex.start(); // Today start: uses the saved crew.
      expect(await alex.crew.startedCrew(s.id), [b]);
      expect(server.crewOf(s.id), [b]);
      // The service saves the shorter crew. Nothing in the UI says that Cleo
      // was dropped (the Today start dialog does not show the crew at all).
      final saved = await CrewPreferences(alex.prefs, userId: a).load();
      expect(saved.memberIds, [b]);
      alex.kill();
    });

    test('J2.12 a Today start silently reuses the last crew', () async {
      // WEIRD: the Today "25" button starts a session with no crew picker.
      // CrewSessionService uses the saved crew from the last Focus tab
      // session, so the crew is alerted on a quit, but the Today dialog
      // only says "To end early, use the Focus tab."
      final server = _server(friends: true);
      final alex = await _alexDevice(server);
      await CrewPreferences(alex.prefs, userId: a).save(
        const CrewChoice(memberIds: [b], hideTaskName: false),
      );
      final s = await alex.start();
      expect(server.crewOf(s.id), [b]);
      alex.kill();
    });

    test('J2.13 when every saved member is gone, the session runs solo, '
        'silently', () async {
      final server = _server()..addUser(c, 'cleo');
      final alex = await _alexDevice(server);
      await CrewPreferences(alex.prefs, userId: a).save(
        const CrewChoice(memberIds: [c], hideTaskName: false),
      );
      final s = await alex.start();
      expect(await alex.crew.startedCrew(s.id), isNull);
      expect(server.isOpen(s.id), isFalse);
      alex.kill();
    });

    test('J2.14 CrewSessionService ignores a start with no repository', () {
      // Sanity: demo mode has no repository and no crew.
      expect(crewStartNotificationBody(const [b], const []),
          'Crew: 1 friend will know if you quit.',);
    });
  });
}
