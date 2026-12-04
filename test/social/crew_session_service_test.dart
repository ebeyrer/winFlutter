import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import 'fake_social_repository.dart';

const _crew = CrewChoice(memberIds: ['u2', 'u3'], hideTaskName: false);

void main() {
  late SharedPreferences prefs;
  late FakeSocialRepository repo;
  late _Engine engine;
  late _MemSessionRepo sessions;
  late ProviderContainer container;

  Future<void> setUpContainer({
    Map<String, Object> initialPrefs = const {},
    FakeSocialRepository? repository,
  }) async {
    // Keep the test output clean. The service logs failures.
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);
    SharedPreferences.setMockInitialValues(initialPrefs);
    prefs = await SharedPreferences.getInstance();
    repo = repository ?? FakeSocialRepository();
    engine = _Engine();
    sessions = _MemSessionRepo();
    final policies = _MemPolicyRepo();
    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [
          AppIdentifier(platform: AppPlatform.ios, id: 'a'),
        ],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialRepositoryProvider.overrideWithValue(repo),
        restrictionEngineProvider.overrideWithValue(engine),
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        notificationServiceProvider.overrideWithValue(_Notifications()),
        crewTaskTitleReaderProvider.overrideWithValue(() => 'Write report'),
      ],
    );
    addTearDown(container.dispose);
  }

  CrewSessionService service() => container.read(crewSessionServiceProvider);

  FocusSession session([String id = 's1']) {
    final now = DateTime.now();
    return FocusSession(
      id: id,
      policyId: 'p1',
      startedAt: now,
      plannedEndAt: now.add(const Duration(minutes: 25)),
      status: FocusSessionStatus.active,
      emergencyUnlocksUsed: 0,
    );
  }

  List<Map<String, Object?>> pendingEnds() {
    final raw = prefs.getString('social.pendingEnds');
    if (raw == null) return const [];
    return (jsonDecode(raw) as List<Object?>).cast<Map<String, Object?>>();
  }

  test('empty_crew_makes_no_server_call', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = CrewChoice.none;

    await service().onSessionStarted(session());
    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );

    expect(repo.calls, isEmpty);
    expect(service().activeSessionId, isNull);
  });

  test('start_uses_pending_choice_then_saves_it', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());

    expect(repo.calls, ['start:s1']);
    expect(repo.lastStartMemberIds, ['u2', 'u3']);
    expect(repo.lastStartTaskTitle, 'Write report');
    expect(repo.lastStartHideTaskName, isFalse);
    final saved = await container.read(crewPreferencesProvider).load();
    expect(saved.memberIds, ['u2', 'u3']);
    expect(container.read(pendingCrewChoiceProvider), isNull);
    expect(service().activeSessionId, 's1');
  });

  test('remote_start_uses_last_crew', () async {
    await setUpContainer(
      initialPrefs: {
        'social.lastCrew': ['u2'],
        'social.hideTaskName': true,
      },
    );
    expect(container.read(pendingCrewChoiceProvider), isNull);

    await service().onSessionStarted(session(), taskTitle: 'Gym');

    expect(repo.calls, ['start:s1']);
    expect(repo.lastStartMemberIds, ['u2']);
    expect(repo.lastStartHideTaskName, isTrue);
    expect(repo.lastStartTaskTitle, 'Gym');
  });

  test('heartbeat_every_5_minutes', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    fakeAsync((async) {
      service().onSessionStarted(session()).ignore();
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 11));

      expect(repo.calls.where((c) => c == 'heartbeat:s1').length, 2);

      service()
          .onSessionEnded(session(), FocusSessionEndReason.completed)
          .ignore();
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 10));

      expect(repo.calls.where((c) => c == 'heartbeat:s1').length, 2);
      expect(async.periodicTimerCount, 0);
    });
  });

  test('end_completed_and_early', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());
    await service().onSessionEnded(session(), FocusSessionEndReason.completed);
    expect(repo.calls.last, 'end:s1:completed');

    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session('s2'));
    await service().onSessionEnded(
      session('s2'),
      FocusSessionEndReason.userEarlyExit,
    );
    expect(repo.calls.last, 'end:s2:early');
    expect(service().activeSessionId, isNull);
  });

  test('offline_end_is_queued_and_retried', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    repo.offline = true;
    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );
    expect(pendingEnds(), [
      {'id': 's1', 'completed': false},
    ]);
    expect(repo.calls, isNot(contains('end:s1:early')));

    repo.offline = false;
    await service().onAppResumed();

    expect(repo.calls, contains('end:s1:early'));
    expect(pendingEnds(), isEmpty);
  });

  test('end_rejected_by_the_server_is_dropped', () async {
    await setUpContainer(repository: _RejectingRepository());
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );

    expect(pendingEnds(), isEmpty);
  });

  test('failed_start_makes_no_heartbeat_and_no_end', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    repo.offline = true;

    fakeAsync((async) {
      service().onSessionStarted(session()).ignore();
      async.flushMicrotasks();
      repo.offline = false;
      async.elapse(const Duration(minutes: 11));
      service()
          .onSessionEnded(session(), FocusSessionEndReason.userEarlyExit)
          .ignore();
      async.flushMicrotasks();
    });

    expect(repo.calls, isEmpty);
    expect(pendingEnds(), isEmpty);
  });

  test('app_restart_resumes_heartbeat_and_sends_end', () async {
    await setUpContainer(initialPrefs: {'social.activeCrewSession': 's1'});

    fakeAsync((async) {
      service().onAppStarted().ignore();
      async.flushMicrotasks();
      expect(repo.calls, ['heartbeat:s1']);

      async.elapse(const Duration(minutes: 5));
      expect(repo.calls, ['heartbeat:s1', 'heartbeat:s1']);

      service()
          .onSessionEnded(session(), FocusSessionEndReason.completed)
          .ignore();
      async.flushMicrotasks();
    });

    expect(repo.calls.last, 'end:s1:completed');
    expect(prefs.getString('social.activeCrewSession'), isNull);
  });

  test('revoked_screen_time_ends_session_early', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    final controller = container.read(activeFocusSessionProvider.notifier);
    await container.read(activeFocusSessionProvider.future);
    final started = await controller.startSession(
      policyId: 'p1',
      duration: const Duration(minutes: 25),
    );
    expect(started, isTrue);
    await pumpEventQueue();
    final id = container.read(activeFocusSessionProvider).valueOrNull!.id;
    expect(repo.calls, ['start:$id']);

    engine.authorized = false;
    await service().onAppResumed();
    await pumpEventQueue();

    expect(container.read(activeFocusSessionProvider).valueOrNull, isNull);
    expect(sessions.history.first.endReason, FocusSessionEndReason.userEarlyExit);
    expect(repo.calls, ['start:$id', 'heartbeat:$id', 'end:$id:early']);
  });

  test('crew_start_notification_body_uses_labels_or_a_count', () {
    const friends = [
      Profile(
        userId: 'u2',
        username: 'ann',
        displayName: 'Ann',
        discoverableByEmail: true,
      ),
      Profile(
        userId: 'u3',
        username: 'bob',
        displayName: null,
        discoverableByEmail: true,
      ),
    ];
    expect(
      crewStartNotificationBody(['u2', 'u3'], friends),
      'Crew: Ann, @bob will know if you quit.',
    );
    expect(
      crewStartNotificationBody(['u2', 'u9'], friends),
      'Crew: 2 friends will know if you quit.',
    );
    expect(
      crewStartNotificationBody(['u9'], const []),
      'Crew: 1 friend will know if you quit.',
    );
  });
}

class _RejectingRepository extends FakeSocialRepository {
  @override
  Future<void> endCrewSession(String sessionId, {required bool completed}) {
    throw const PostgrestException(message: 'session_not_found', code: 'P0002');
  }
}

class _Engine implements RestrictionEngine {
  bool authorized = true;

  @override
  Future<RestrictionPermissions> getPermissions() async {
    return RestrictionPermissions(
      isSupported: true,
      isAuthorized: authorized,
      needsOnboarding: !authorized,
      platformDetails: 'fake',
    );
  }

  @override
  Future<void> startSession({
    required DateTime endsAt,
    required List<AppIdentifier> allowedApps,
    required FocusFrictionSettings friction,
  }) async {}

  @override
  Future<void> endSession() async {}

  // The other engine methods are not used here. They complete with no value.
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
