import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/focus/focus_policy_repository.dart';
import 'package:win_flutter/data/focus/focus_session_repository.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/focus/crew_call_pause.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/features/focus/ui/crew_end_flow.dart';
import 'package:win_flutter/features/focus/ui/crew_exit_widgets.dart';
import 'package:win_flutter/features/focus/ui/session_ended_sheet.dart';
import 'package:win_flutter/features/account/sign_out_service.dart'
    show endActiveFocusSession;
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import '../social/fake_social_repository.dart';
import 'package:win_flutter/app/provider_retry.dart';

const _alex = Profile(
  userId: 'u2',
  username: 'alex',
  displayName: 'Alex',
  discoverableByEmail: true,
);

void main() {
  late FakeSocialRepository repo;
  late _MemSessionRepo sessions;
  late _Engine engine;
  late ProviderContainer container;
  late _FakePush push;

  Future<void> setUpContainer({
    FakeSocialRepository? repository,
    List<Duration>? resumeRetryDelays,
  }) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    repo = repository ?? FakeSocialRepository();
    repo.edges = [
      const FriendEdge(
        id: 'f1',
        other: _alex,
        status: FriendStatus.accepted,
        incoming: false,
      ),
    ];
    sessions = _MemSessionRepo();
    engine = _Engine();
    push = _FakePush();
    final policies = _MemPolicyRepo();
    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [AppIdentifier(platform: AppPlatform.ios, id: 'a')],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    container = ProviderContainer(
      retry: noProviderRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialUserIdProvider.overrideWithValue('me'),
        socialRepositoryProvider.overrideWithValue(repo),
        restrictionEngineProvider.overrideWithValue(engine),
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        notificationServiceProvider.overrideWithValue(_Notifications()),
        crewTaskTitleReaderProvider.overrideWithValue(() => 'Write report'),
        clownPhotoStoreProvider.overrideWithValue(_MemPhotoStore()),
        pushNotificationServiceProvider.overrideWithValue(push),
        if (resumeRetryDelays != null)
          crewCallPauseProvider.overrideWith((ref) {
            final pauser = CrewCallPause(ref, retryDelays: resumeRetryDelays);
            ref.onDispose(pauser.dispose);
            return pauser;
          }),
      ],
    );
    addTearDown(container.dispose);
  }

  /// Starts a focus session with a crew of Alex. Returns the session.
  Future<FocusSession> startCrewSession({bool crew = true}) async {
    if (crew) {
      container.read(pendingCrewChoiceProvider.notifier).state =
          const CrewChoice(memberIds: ['u2'], hideTaskName: false);
    }
    await container.read(activeFocusSessionProvider.future);
    final ok = await container
        .read(activeFocusSessionProvider.notifier)
        .startSession(policyId: 'p1', duration: const Duration(minutes: 25));
    expect(ok, isTrue);
    final s = container.read(activeFocusSessionProvider).value!;
    await container.read(crewSessionServiceProvider).startedCrew(s.id);
    return s;
  }

  FocusSession active() => container.read(activeFocusSessionProvider).value!;

  /// Pumps a button that runs [action] with a WidgetRef.
  Future<void> pumpHarness(
    WidgetTester tester,
    Future<void> Function(BuildContext context, WidgetRef ref) action,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => action(context, ref),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  group('emergency exit (R17)', () {
    testWidgets('approval ends the session as approved_exit', (tester) async {
      late FocusSession s;
      bool? ended;
      await setUpContainer();
      s = await startCrewSession();
      repo.emergencyLeft = 2;
      await pumpHarness(tester, (context, ref) async {
        ended = await runEmergencyExit(context, ref, s);
      });

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('2 emergency exits left this month'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('emergency_reason')),
        'My kid is sick',
      );
      await tester.tap(find.byKey(const Key('emergency_send')));
      await tester.pump();
      await tester.pump();
      expect(repo.calls, contains('requestExit:${s.id}:emergency'));
      final id = repo.exitRequests.keys.single;
      expect(repo.exitRequests[id]!.reason, 'My kid is sick');
      expect(find.byKey(const Key('emergency_waiting')), findsOneWidget);

      // Alex taps "Let go" on the lock screen.
      repo.addExitResponse(id, _alex, ExitResponseKind.release);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('emergency_approved')), findsOneWidget);
      expect(find.text('Alex excused you'), findsOneWidget);

      await tester.tap(find.byKey(const Key('emergency_end')));
      await tester.pumpAndSettle();
      // F24: a short result says what happened.
      expect(find.text('Your crew excused you.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(ended, isTrue);
      expect(repo.calls, contains('end:${s.id}:approved'));
      expect(repo.calls.where((c) => c.startsWith('end:')), hasLength(1));
      expect(
        sessions.history.first.endReason,
        FocusSessionEndReason.approvedExit,
      );
      expect(container.read(activeFocusSessionProvider).value, isNull);
    });

    testWidgets('the limit error shows clear copy and blocks the request',
        (tester) async {
      late FocusSession s;
      bool? ended;
      await setUpContainer(repository: _LimitRepository());
      s = await startCrewSession();
      await pumpHarness(tester, (context, ref) async {
        ended = await runEmergencyExit(context, ref, s);
      });

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      // The count says one is left, but the server knows better.
      await tester.tap(find.byKey(const Key('emergency_send')));
      await tester.pumpAndSettle();

      expect(find.text(emergencyLimitText), findsOneWidget);
      expect(find.text('No emergency exits left this month'), findsOneWidget);
      final send = tester.widget<FilledButton>(
        find.byKey(const Key('emergency_send')),
      );
      expect(send.enabled, isFalse);

      await tester.tap(find.text('Never mind, I’ll stay'));
      await tester.pumpAndSettle();
      expect(ended, isFalse);
      expect(container.read(activeFocusSessionProvider).value, isNotNull);
      expect(repo.calls.where((c) => c.startsWith('end:')), isEmpty);
    });

    testWidgets('no exits left: the button is off from the start',
        (tester) async {
      late FocusSession s;
      await setUpContainer();
      s = await startCrewSession();
      repo.emergencyLeft = 0;
      await pumpHarness(tester, (context, ref) async {
        await runEmergencyExit(context, ref, s);
      });
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      expect(find.text(emergencyLimitText), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('emergency_send')))
            .enabled,
        isFalse,
      );
      await tester.tap(find.text('Never mind, I’ll stay'));
      await tester.pumpAndSettle();
    });
  });

  group('crew end gate (R8)', () {
    testWidgets('no crew: the old flow runs at once', (tester) async {
      late FocusSession s;
      CrewEndGate? gate;
      await setUpContainer();
      s = await startCrewSession(crew: false);
      await pumpHarness(tester, (context, ref) async {
        gate = await runCrewEndGate(context, ref, s);
      });
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(gate, CrewEndGate.proceed);
      expect(repo.calls.where((c) => c.startsWith('requestExit')), isEmpty);
    });

    testWidgets('crew: the talk-down sheet shows the crew by name',
        (tester) async {
      late FocusSession s;
      CrewEndGate? gate;
      await setUpContainer();
      s = await startCrewSession();
      await pumpHarness(tester, (context, ref) async {
        gate = await runCrewEndGate(context, ref, s);
      });
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Alex'), findsOneWidget);

      await tester.tap(find.byKey(const Key('talk_down_stay')));
      await tester.pumpAndSettle();
      expect(gate, CrewEndGate.cancel);
      expect(container.read(activeFocusSessionProvider).value, isNotNull);
    });

    testWidgets('offline: the old flow runs', (tester) async {
      late FocusSession s;
      CrewEndGate? gate;
      await setUpContainer();
      s = await startCrewSession();
      repo.offline = true;
      await pumpHarness(tester, (context, ref) async {
        gate = await runCrewEndGate(context, ref, s);
      });
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(gate, CrewEndGate.proceed);
    });
  });

  group('UX fixes', () {
    test('F15: under 60 s left counts as completed', () {
      final now = DateTime(2026, 12, 13, 10);
      FocusSession at(Duration left, {Duration? pausedFor}) => FocusSession(
            id: 's',
            policyId: 'p',
            startedAt: now.subtract(const Duration(minutes: 25)),
            plannedEndAt: now.add(left),
            status: FocusSessionStatus.active,
            emergencyUnlocksUsed: 0,
            pausedAt: pausedFor == null ? null : now.subtract(pausedFor),
          );
      expect(endsAsCompleted(at(const Duration(seconds: 59)), now), isTrue);
      expect(endsAsCompleted(at(Duration.zero), now), isTrue);
      expect(endsAsCompleted(at(const Duration(seconds: 61)), now), isFalse);
      // A running pause moves the end.
      expect(
        endsAsCompleted(
          at(
            const Duration(seconds: 30),
            pausedFor: const Duration(minutes: 2),
          ),
          now,
        ),
        isFalse,
      );
    });

    test('F24: the result line names the crew', () {
      const sam = Profile(
        userId: 'u3',
        username: 'sam',
        displayName: 'Sam',
        discoverableByEmail: true,
      );
      expect(
        sessionEndedText(SessionEndedKind.earlyWithCrew, const [_alex, sam]),
        'Session ended early. Your crew (Alex, Sam) was told.',
      );
      expect(
        sessionEndedText(SessionEndedKind.earlyWithCrew, const []),
        'Session ended early. Your crew was told.',
      );
      expect(
        sessionEndedText(SessionEndedKind.excused, const []),
        'Your crew excused you.',
      );
      expect(
        sessionEndedText(SessionEndedKind.solo, const []),
        'Session ended.',
      );
    });

    test(
        'F7: a session that ended while the app was closed ends at its '
        'planned end', () async {
      await setUpContainer();
      final start = DateTime.now().subtract(const Duration(minutes: 205));
      sessions.active = FocusSession(
        id: 'old',
        policyId: 'p1',
        startedAt: start,
        plannedEndAt: start.add(const Duration(minutes: 25)),
        status: FocusSessionStatus.active,
        emergencyUnlocksUsed: 0,
      );

      expect(await container.read(activeFocusSessionProvider.future), isNull);
      final ended = sessions.history.single;
      expect(ended.endReason, FocusSessionEndReason.completed);
      expect(ended.endedAt, start.add(const Duration(minutes: 25)));
      expect(ended.endedAt!.difference(ended.startedAt).inMinutes, 25);
      expect(sessions.active, isNull);
    });

    test('F7: reconcile ends at the planned end, not now', () async {
      await setUpContainer();
      final s = await startCrewSession(crew: false);
      final past = s.copyWith(
        plannedEndAt: DateTime.now().subtract(const Duration(minutes: 3)),
      );
      sessions.active = past;
      // Load it without the build check (as if it expired while open).
      container.read(activeFocusSessionProvider.notifier).state =
          AsyncData(past);
      await container
          .read(activeFocusSessionProvider.notifier)
          .reconcileIfExpired();
      expect(sessions.history.single.endedAt, past.plannedEndAt);
    });

    test('F5: sign-out waits for the crew end call', () async {
      await setUpContainer(repository: _SlowEndRepository());
      final s = await startCrewSession();

      await endActiveFocusSession(container);

      expect(repo.calls, contains('end:${s.id}:early'));
    });
  });

  group('call pause (R16)', () {
    test('two pauses at most; the planned end moves by the pause', () async {
      await setUpContainer();
      final s = await startCrewSession();
      final pauser = container.read(crewCallPauseProvider);

      expect(s.pausesLeft, 2);
      expect(await pauser.pause(active()), CallPauseResult.paused);
      expect(repo.calls.last, 'pause:${s.id}');
      expect(active().isPaused, isTrue);
      expect(active().pausesLeft, 1);
      // A second pause while one runs is not allowed.
      expect(await pauser.pause(active()), CallPauseResult.notAllowed);

      // Pretend the pause started 3 minutes ago.
      final p = active();
      final backdated = p.copyWith(
        pausedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      );
      sessions.active = backdated;
      container.invalidate(activeFocusSessionProvider);
      await container.read(activeFocusSessionProvider.future);

      await pauser.resume(active());
      expect(repo.calls.last, 'resume:${s.id}');
      expect(active().isPaused, isFalse);
      final moved = active().plannedEndAt.difference(s.plannedEndAt);
      expect(moved.inSeconds, inInclusiveRange(179, 182));
      // The native end moved too.
      expect(engine.lastEndsAt, active().plannedEndAt);

      expect(await pauser.pause(active()), CallPauseResult.paused);
      await pauser.resume(active());
      expect(active().pausesLeft, 0);
      expect(await pauser.pause(active()), CallPauseResult.limit);
      expect(repo.calls.where((c) => c.startsWith('pause:')), hasLength(2));
    });

    test('the resume records the pause time; the end report sends it',
        () async {
      await setUpContainer();
      final s = await startCrewSession();
      final pauser = container.read(crewCallPauseProvider);
      expect(await pauser.pause(active()), CallPauseResult.paused);
      sessions.active = active().copyWith(
        pausedAt: DateTime.now().subtract(const Duration(minutes: 2)),
      );
      container.invalidate(activeFocusSessionProvider);
      await container.read(activeFocusSessionProvider.future);

      await pauser.resume(active());
      expect(active().pausedSeconds, inInclusiveRange(119, 121));

      await container
          .read(activeFocusSessionProvider.notifier)
          .endSession(reason: FocusSessionEndReason.completed);
      await container
          .read(activeFocusSessionProvider.notifier)
          .lastCrewEnd;
      expect(repo.calls.last, startsWith('end:${s.id}:'));
      expect(repo.lastPausedSeconds, inInclusiveRange(119, 121));
    });

    test('a failed server resume is tried again', () async {
      final failing = _ResumeFailRepository(failures: 2);
      await setUpContainer(
        repository: failing,
        resumeRetryDelays: const [
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
      );
      final s = await startCrewSession();
      final pauser = container.read(crewCallPauseProvider);
      expect(await pauser.pause(active()), CallPauseResult.paused);

      await pauser.resume(active());
      expect(active().isPaused, isFalse);
      expect(pauser.resumeRetryPending, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(failing.resumeTries, 3);
      expect(repo.calls.last, 'resume:${s.id}');
      expect(pauser.resumeRetryPending, isFalse);
    });

    test('a resume retry stops when the session pauses again', () async {
      final failing = _ResumeFailRepository(failures: 100);
      await setUpContainer(
        repository: failing,
        resumeRetryDelays: const [Duration(milliseconds: 20)],
      );
      await startCrewSession();
      final pauser = container.read(crewCallPauseProvider);
      expect(await pauser.pause(active()), CallPauseResult.paused);
      await pauser.resume(active());
      expect(failing.resumeTries, 1);
      // A second call pauses the session before the retry.
      expect(await pauser.pause(active()), CallPauseResult.paused);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(failing.resumeTries, 1);
    });

    test('a pause adds 10 minutes at most', () async {
      await setUpContainer();
      final s = await startCrewSession();
      await container.read(crewCallPauseProvider).pause(active());
      sessions.active = active().copyWith(
        pausedAt: DateTime.now().subtract(const Duration(minutes: 25)),
      );
      container.invalidate(activeFocusSessionProvider);
      await container.read(activeFocusSessionProvider.future);

      // The ticker calls this; a long pause ends on its own.
      await container
          .read(activeFocusSessionProvider.notifier)
          .reconcileIfExpired();

      expect(active().isPaused, isFalse);
      expect(
        active().plannedEndAt.difference(s.plannedEndAt),
        FocusSession.maxPause,
      );
    });

    test('the server pause_limit maps to limit; offline keeps running',
        () async {
      await setUpContainer(repository: _PauseLimitRepository());
      await startCrewSession();
      final pauser = container.read(crewCallPauseProvider);
      expect(await pauser.pause(active()), CallPauseResult.limit);
      expect(active().isPaused, isFalse);

      (repo as _PauseLimitRepository).limit = false;
      repo.offline = true;
      expect(await pauser.pause(active()), CallPauseResult.failed);
      expect(active().isPaused, isFalse);
    });

    test('solo session: no pause', () async {
      await setUpContainer();
      await startCrewSession(crew: false);
      expect(
        await container.read(crewCallPauseProvider).pause(active()),
        CallPauseResult.notAllowed,
      );
    });

    test('the pause fields survive the json round trip', () {
      final at = DateTime(2026, 12, 13, 10, 0, 0);
      final s = FocusSession(
        id: 's',
        policyId: 'p',
        startedAt: at,
        plannedEndAt: at.add(const Duration(minutes: 30)),
        status: FocusSessionStatus.active,
        emergencyUnlocksUsed: 0,
        pauseCount: 1,
        pausedAt: at.add(const Duration(minutes: 5)),
      );
      final back =
          FocusSession.fromJson(s.copyWith(pausedSeconds: 75).toJson());
      expect(back.pausedSeconds, 75);
      expect(back.pauseCount, 1);
      expect(back.pausedAt, s.pausedAt);
      // Old json has no pause fields.
      final old = FocusSession.fromJson({
        'id': 's',
        'policyId': 'p',
        'startedAt': at.toIso8601String(),
        'plannedEndAt': at.toIso8601String(),
        'status': 'active',
      });
      expect(old.pauseCount, 0);
      expect(old.pausedSeconds, 0);
      expect(old.isPaused, isFalse);
    });
  });

  group('call watcher (R16, iOS CXCallObserver)', () {
    test('a call pauses the crew session and its end resumes it', () async {
      await setUpContainer();
      final s = await startCrewSession();
      final watcher = container.read(crewCallWatcherProvider)..start();
      await pumpEventQueue();
      expect(push.observing, isTrue);

      push.calls.add(true);
      await pumpEventQueue();
      expect(active().isPaused, isTrue);
      expect(repo.calls, contains('pause:${s.id}'));

      push.calls.add(false);
      await pumpEventQueue();
      expect(active().isPaused, isFalse);
      expect(repo.calls.last, 'resume:${s.id}');
      expect(watcher, isNotNull);
    });

    test('a call end does not resume a pause that the user started', () async {
      await setUpContainer();
      await startCrewSession();
      container.read(crewCallWatcherProvider).start();
      await pumpEventQueue();
      await container.read(crewCallPauseProvider).pause(active());

      push.calls.add(true);
      await pumpEventQueue();
      push.calls.add(false);
      await pumpEventQueue();
      expect(active().isPaused, isTrue);
    });

    test('the observer stops when the session ends', () async {
      await setUpContainer();
      await startCrewSession();
      container.read(crewCallWatcherProvider).start();
      await pumpEventQueue();
      expect(push.observing, isTrue);

      await container
          .read(activeFocusSessionProvider.notifier)
          .endSession(reason: FocusSessionEndReason.completed);
      await pumpEventQueue();
      expect(push.observing, isFalse);
    });
  });
}

class _LimitRepository extends FakeSocialRepository {
  @override
  Future<int> emergencyExitsLeft() async => 1;

  @override
  Future<ExitRequest> requestExit(
    String sessionId,
    ExitRequestKind kind, {
    String? reason,
  }) async {
    throw const PostgrestException(message: 'emergency_limit', code: 'P0001');
  }
}

/// The first [failures] resume calls fail (no network).
class _ResumeFailRepository extends FakeSocialRepository {
  _ResumeFailRepository({required this.failures});

  final int failures;
  int resumeTries = 0;

  @override
  Future<void> resumeCrewSession(String sessionId) async {
    resumeTries++;
    if (resumeTries <= failures) throw const SocketException('offline');
    return super.resumeCrewSession(sessionId);
  }
}

class _PauseLimitRepository extends FakeSocialRepository {
  bool limit = true;

  @override
  Future<void> pauseCrewSession(String sessionId) async {
    if (limit) {
      throw const PostgrestException(message: 'pause_limit', code: 'P0001');
    }
    return super.pauseCrewSession(sessionId);
  }
}

class _FakePush implements PushNotificationService {
  final StreamController<bool> calls = StreamController.broadcast();
  bool observing = false;

  @override
  Stream<bool> get callStateChanges => calls.stream;

  @override
  Future<bool> startCallObserver() async {
    observing = true;
    return false;
  }

  @override
  Future<void> stopCallObserver() async => observing = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Engine implements RestrictionEngine {
  DateTime? lastEndsAt;

  @override
  Future<RestrictionPermissions> getPermissions() async {
    return const RestrictionPermissions(
      isSupported: true,
      isAuthorized: true,
      needsOnboarding: false,
      platformDetails: 'fake',
    );
  }

  @override
  Future<void> startSession({
    required DateTime endsAt,
    required List<AppIdentifier> allowedApps,
    required FocusFrictionSettings friction,
  }) async {
    lastEndsAt = endsAt;
  }

  @override
  Future<void> endSession() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Notifications extends NotificationService {
  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> scheduleFocusSessionComplete({
    required int notificationId,
    required DateTime endsAt,
    required String title,
    required String body,
    required String route,
  }) async {}
}

class _MemPolicyRepo implements FocusPolicyRepository {
  final Map<String, FocusPolicy> _byId = {};

  @override
  Future<void> deletePolicy(String id) async => _byId.remove(id);

  @override
  Future<FocusPolicy?> getPolicy(String id) async => _byId[id];

  @override
  Future<List<FocusPolicy>> listPolicies() async => _byId.values.toList();

  @override
  Future<void> upsertPolicy(FocusPolicy policy) async {
    _byId[policy.id] = policy;
  }
}

class _MemSessionRepo implements FocusSessionRepository {
  FocusSession? active;
  final List<FocusSession> history = [];

  @override
  Future<void> appendToHistory(FocusSession session) async {
    history.insert(0, session);
  }

  @override
  Future<void> clearActiveSession() async => active = null;

  @override
  Future<void> clearHistory() async => history.clear();

  @override
  Future<FocusSession?> getActiveSession() async => active;

  @override
  Future<List<FocusSession>> listHistory() async => List.of(history);

  @override
  Future<void> saveActiveSession(FocusSession session) async {
    active = session;
  }
}

class _MemPhotoStore extends ClownPhotoStore {
  final Map<String, Uint8List> _bytes = {};

  @override
  Future<void> savePending(String sessionId, Uint8List bytes) async =>
      _bytes[sessionId] = bytes;

  @override
  Future<Uint8List?> pending(String sessionId) async => _bytes[sessionId];

  @override
  Future<void> clear(String sessionId) async => _bytes.remove(sessionId);

  @override
  Future<void> deleteAll() async => _bytes.clear();
}

/// The crew end takes a moment (a slow network).
class _SlowEndRepository extends FakeSocialRepository {
  @override
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return super.endCrewSession(
      sessionId,
      completed: completed,
      endedAt: endedAt,
      reason: reason,
      pausedSeconds: pausedSeconds,
    );
  }
}
