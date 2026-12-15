// Renders the crew v2 end-flow states (talk-down, emergency, call pause,
// the crew member exit request screen) in the full app.
//
// Run with UI_AUDIT_OUT=<folder> to also write screenshots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/focus/focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/restriction_permissions_provider.dart';
import 'package:win_flutter/features/focus/ui/emergency_exit_sheet.dart';
import 'package:win_flutter/features/focus/ui/session_ended_sheet.dart';
import 'package:win_flutter/features/focus/ui/talk_down_sheet.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../social/fake_social_repository.dart';
import 'audit_harness.dart';

const _sessionId = 'shot-session';

Profile _p(String id, String name) => Profile(
      userId: id,
      username: name.toLowerCase(),
      displayName: name,
      discoverableByEmail: true,
    );

final _alex = _p('u2', 'Alex');
final _sam = _p('u3', 'Sam');
final _jordan = _p('u4', 'Jordan');

const _authorized = RestrictionPermissions(
  isSupported: true,
  isAuthorized: true,
  needsOnboarding: false,
  platformDetails: 'test',
);

/// Note: the test engine has no emoji font, so 💪 shows as a box in the
/// pictures. On a device it renders normally.
///
/// Loads the Material icons from the Flutter SDK in use (the harness looks
/// in an fvm folder that may not exist).
Future<void> _loadIcons() async {
  if (auditOut == null) return;
  final home = Platform.environment['HOME']!;
  for (final path in [
    '$home/development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ]) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
    await loader.load();
  }
}

class _MemSessions implements FocusSessionRepository {
  _MemSessions(this.active);

  FocusSession? active;

  @override
  Future<void> appendToHistory(FocusSession session) async {}

  @override
  Future<void> clearActiveSession() async => active = null;

  @override
  Future<void> clearHistory() async {}

  @override
  Future<FocusSession?> getActiveSession() async => active;

  @override
  Future<List<FocusSession>> listHistory() async => const [];

  @override
  Future<void> saveActiveSession(FocusSession session) async =>
      active = session;
}

/// A crew service that reports an active crew of three.
class _ShotCrewService extends CrewSessionService {
  _ShotCrewService(SharedPreferences prefs)
      : super(
          prefs: prefs,
          userId: 'me',
          repository: () => null,
          crewPreferences: () => CrewPreferences(prefs, userId: 'me'),
          takePendingChoice: () => null,
          taskTitle: () => null,
          engine: () => throw UnimplementedError(),
          endFocusSessionEarly: () async {},
        );

  @override
  String? get activeSessionId => _sessionId;

  @override
  Future<List<String>?> startedCrew(String sessionId) async =>
      ['u2', 'u3', 'u4'];
}

class _Engine implements RestrictionEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  final log = <String>[];
  tearDownAll(() {
    expect(log, isEmpty, reason: log.join('\n'));
  });

  late FakeSocialRepository repo;

  FocusSession session({Duration? pausedFor}) {
    final now = DateTime.now();
    return FocusSession(
      id: _sessionId,
      policyId: 'none',
      startedAt: now.subtract(const Duration(minutes: 28)),
      plannedEndAt: now.add(const Duration(minutes: 22)),
      status: FocusSessionStatus.active,
      emergencyUnlocksUsed: 0,
      pauseCount: pausedFor == null ? 0 : 1,
      pausedAt: pausedFor == null ? null : now.subtract(pausedFor),
    );
  }

  Future<void> pumpApp(
    WidgetTester tester,
    FocusSession? active,
  ) async {
    repo = FakeSocialRepository(me: _p('me', 'Evan'));
    repo.edges = [
      for (final f in [_alex, _sam, _jordan])
        FriendEdge(
          id: 'f-${f.userId}',
          other: f,
          status: FriendStatus.accepted,
          incoming: false,
        ),
    ];
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      await auditScope(
        prefs: {'settings_dumb_phone_onboarding_complete_v1': true},
        overrides: [
          restrictionPermissionsProvider
              .overrideWith((ref) async => _authorized),
          restrictionEngineProvider.overrideWithValue(_Engine()),
          socialRepositoryProvider.overrideWithValue(repo),
          socialUserIdProvider.overrideWithValue('me'),
          focusSessionRepositoryProvider
              .overrideWithValue(_MemSessions(active)),
          crewSessionServiceProvider.overrideWithValue(_ShotCrewService(prefs)),
        ],
      ),
    );
    await settle(tester);
  }

  BuildContext appContext(WidgetTester tester) =>
      tester.element(find.byType(Scaffold).last);

  Future<void> run(
    WidgetTester tester,
    String name,
    Future<void> Function() body,
  ) async {
    final errors = await collectErrors(body);
    for (final e in errors.toSet()) {
      log.add('$name: $e');
    }
  }

  for (final device in [iphoneSe, iphoneProMax]) {
    final tag = device.name;

    testWidgets('crew end flow $tag', (tester) async {
      await loadAuditFonts();
      await _loadIcons();
      useDevice(tester, device);

      await run(tester, 'talk-down', () async {
        await pumpApp(tester, session());
        await goTo(tester, '/focus');
        TalkDownSheet.show(
          appContext(tester),
          repository: repo,
          sessionId: _sessionId,
          crew: [_alex, _sam, _jordan],
          plannedEndAt: DateTime.now().add(const Duration(minutes: 18)),
        ).ignore();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 600));
        await shot(tester, 'end_flow/$tag-talkdown-1-waiting');

        final id = repo.exitRequests.keys.single;
        repo.addExitResponse(id, _alex, ExitResponseKind.stay);
        await tester.pump(const Duration(seconds: 15));
        await tester.pump(const Duration(milliseconds: 600));
        await shot(tester, 'end_flow/$tag-talkdown-2-stay');

        repo.addExitResponse(id, _sam, ExitResponseKind.release);
        await tester.pump(const Duration(seconds: 50));
        await tester.pump(const Duration(milliseconds: 600));
        await shot(tester, 'end_flow/$tag-talkdown-3-window-ended');
        await tester.ensureVisible(find.byKey(const Key('talk_down_stay')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('talk_down_stay')));
        await settle(tester);
      });

      await run(tester, 'emergency', () async {
        await pumpApp(tester, session());
        await goTo(tester, '/focus');
        repo.emergencyLeft = 2;
        EmergencyExitSheet.show(
          appContext(tester),
          repository: repo,
          sessionId: _sessionId,
        ).ignore();
        await settle(tester);
        await shot(tester, 'end_flow/$tag-emergency-0-compose');
        await tester.enterText(
          find.byKey(const Key('emergency_reason')),
          'My kid is sick at school, I need to pick her up.',
        );
        await tester.tap(find.byKey(const Key('emergency_send')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 600));
        // Hide the keyboard focus for the picture.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump(const Duration(milliseconds: 300));
        await shot(tester, 'end_flow/$tag-emergency-1-pending');

        final id = repo.exitRequests.keys.single;
        repo.addExitResponse(id, _sam, ExitResponseKind.release);
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 600));
        await shot(tester, 'end_flow/$tag-emergency-2-approved');
        await tester.ensureVisible(find.text('End my session'));
        await tester.pump();
        await tester.tap(find.text('End my session'));
        await settle(tester);
      });

      await run(tester, 'paused', () async {
        await pumpApp(
          tester,
          session(pausedFor: const Duration(minutes: 1, seconds: 48)),
        );
        await goTo(tester, '/focus');
        await shot(tester, 'end_flow/$tag-session-paused');
        if (await scrollToEnd(tester)) {
          await shot(tester, 'end_flow/$tag-session-paused-end');
        }
      });

      await run(tester, 'active-tools', () async {
        await pumpApp(tester, session());
        await goTo(tester, '/focus');
        await scrollToEnd(tester);
        await shot(tester, 'end_flow/$tag-session-crew-tools');
      });

      await run(tester, 'ended', () async {
        await pumpApp(tester, null);
        await goTo(tester, '/focus');
        showSessionEndedSheet(
          appContext(tester),
          kind: SessionEndedKind.earlyWithCrew,
          crew: [_alex, _sam],
        ).ignore();
        await settle(tester);
        await shot(tester, 'end_flow/$tag-session-ended-early');
        await tester.tap(find.text('OK'));
        await settle(tester);
      });

      await run(tester, 'exit-request', () async {
        await pumpApp(tester, null);
        repo.activityList = [
          CrewActivity(
            sessionId: 'sx',
            owner: _sam,
            startedAt: DateTime.now().subtract(const Duration(minutes: 28)),
            plannedEndAt:
                DateTime.now().add(const Duration(minutes: 22, seconds: 30)),
          ),
        ];
        repo.exitRequests['r1'] = ExitRequest(
          id: 'r1',
          kind: ExitRequestKind.talkDown,
          status: ExitRequestStatus.pending,
          expiresAt: DateTime.now().add(const Duration(seconds: 50)),
          sessionId: 'sx',
          ownerId: 'u3',
          responses: [
            ExitResponse(
              member: _jordan,
              response: ExitResponseKind.stay,
              createdAt: DateTime.now(),
            ),
          ],
        );
        await goTo(tester, '/crew/exit/r1');
        await shot(tester, 'end_flow/$tag-crew-exit-request');
        await tester.ensureVisible(find.byKey(const Key('exit_request_stay')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('exit_request_stay')));
        await settle(tester);
        await shot(tester, 'end_flow/$tag-crew-exit-request-answered');
      });

      // Leave no timers behind.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    });
  }
}
