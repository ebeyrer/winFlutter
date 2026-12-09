import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/errors.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/focus/focus_policy_repository.dart';
import 'package:win_flutter/data/focus/focus_session_repository.dart';
import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/focus/focus_policy_controller.dart';
import 'package:win_flutter/features/focus/focus_providers.dart';
import 'package:win_flutter/features/focus/focus_session_controller.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';

import '../social/fake_social_repository.dart';

void main() {
  test('start_without_blocked_apps_keeps_the_start_card_and_explains',
      () async {
    final policies = _MemPolicyRepo();
    final engine = _FakeEngine()
      ..startError = PlatformException(
        code: 'NO_SELECTION',
        message: 'No blocked apps selected. Call configureApps first.',
      );
    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(_MemSessionRepo()),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider
            .overrideWithValue(_FakeNotificationService()),
        crewSessionServiceProvider
            .overrideWithValue(_FakeCrewSessionService()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(activeFocusSessionProvider.future);

    final started =
        await container.read(activeFocusSessionProvider.notifier).startSession(
              policyId: 'p1',
              duration: const Duration(minutes: 25),
            );

    expect(started, isFalse);
    // The failure is not a load failure: the dashboard still shows Start.
    final state = container.read(activeFocusSessionProvider);
    expect(state.hasError, isFalse);
    expect(state.valueOrNull, isNull);
    final error = container.read(focusStartErrorProvider);
    expect(error, isNotNull);
    expect(friendlyError(error!, debug: false), kNoBlockedAppsMessage);
  });

  test('a_new_start_clears_the_old_start_error', () async {
    final policies = _MemPolicyRepo();
    final engine = _FakeEngine()
      ..startError = PlatformException(code: 'NO_SELECTION');
    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(_MemSessionRepo()),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider
            .overrideWithValue(_FakeNotificationService()),
        crewSessionServiceProvider
            .overrideWithValue(_FakeCrewSessionService()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(activeFocusSessionProvider.future);
    final notifier = container.read(activeFocusSessionProvider.notifier);
    await notifier.startSession(
      policyId: 'p1',
      duration: const Duration(minutes: 25),
    );
    expect(container.read(focusStartErrorProvider), isNotNull);

    engine.startError = null;
    final started = await notifier.startSession(
      policyId: 'p1',
      duration: const Duration(minutes: 25),
    );

    expect(started, isTrue);
    expect(container.read(focusStartErrorProvider), isNull);
  });

  test('startSession persists active and endSession moves it to history',
      () async {
    final policies = _MemPolicyRepo();
    final sessions = _MemSessionRepo();
    final engine = _FakeEngine();
    final notifications = _FakeNotificationService();
    final crew = _FakeCrewSessionService();

    final policy = FocusPolicy(
      id: 'p1',
      name: 'Policy',
      allowedApps: const [
        AppIdentifier(platform: AppPlatform.android, id: 'a'),
      ],
      friction: FocusFrictionSettings.defaults,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    await policies.upsertPolicy(policy);

    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider.overrideWithValue(notifications),
        crewSessionServiceProvider.overrideWithValue(crew),
      ],
    );
    addTearDown(container.dispose);

    // Seed policy list.
    await container.read(focusPolicyListProvider.future);

    await container.read(activeFocusSessionProvider.notifier).startSession(
          policyId: 'p1',
          duration: const Duration(minutes: 1),
        );

    final active = container.read(activeFocusSessionProvider).valueOrNull;
    expect(active, isNotNull);
    expect(sessions.active, isNotNull);
    expect(engine.started, true);
    expect(crew.events, ['started:${active!.id}']);

    await container
        .read(activeFocusSessionProvider.notifier)
        .endSession(reason: FocusSessionEndReason.userEarlyExit);

    expect(container.read(activeFocusSessionProvider).valueOrNull, isNull);
    expect(sessions.active, isNull);
    expect(sessions.history, isNotEmpty);
    expect(engine.ended, true);
    expect(crew.events, [
      'started:${active.id}',
      'ended:${active.id}:userEarlyExit',
    ]);
  });

  test('startSession respects explicit endsAt', () async {
    final policies = _MemPolicyRepo();
    final sessions = _MemSessionRepo();
    final engine = _FakeEngine();
    final notifications = _FakeNotificationService();
    final crew = _FakeCrewSessionService();

    final policy = FocusPolicy(
      id: 'p1',
      name: 'Policy',
      allowedApps: const [
        AppIdentifier(platform: AppPlatform.android, id: 'a'),
      ],
      friction: FocusFrictionSettings.defaults,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    await policies.upsertPolicy(policy);

    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider.overrideWithValue(notifications),
        crewSessionServiceProvider.overrideWithValue(crew),
      ],
    );
    addTearDown(container.dispose);

    // Seed policy list.
    await container.read(focusPolicyListProvider.future);

    final now = DateTime.now();
    final endsAt = now.add(const Duration(minutes: 5));

    await container.read(activeFocusSessionProvider.notifier).startSession(
          policyId: 'p1',
          endsAt: endsAt,
        );

    final active = container.read(activeFocusSessionProvider).valueOrNull;
    expect(active, isNotNull);
    expect(active?.plannedEndAt, endsAt);
    expect(engine.started, true);
  });

  test('remote_stop_sends_one_early_exit', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final social = FakeSocialRepository();
    final policies = _MemPolicyRepo();
    final sessions = _MemSessionRepo();
    final engine = _FakeEngine();

    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [
          AppIdentifier(platform: AppPlatform.android, id: 'a'),
        ],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );

    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider
            .overrideWithValue(_FakeNotificationService()),
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialRepositoryProvider.overrideWithValue(social),
        crewTaskTitleReaderProvider.overrideWithValue(() => null),
      ],
    );
    addTearDown(container.dispose);

    container.read(pendingCrewChoiceProvider.notifier).state =
        const CrewChoice(memberIds: ['u2'], hideTaskName: false);
    final notifier = container.read(activeFocusSessionProvider.notifier);
    await container.read(activeFocusSessionProvider.future);
    await notifier.startSession(
      policyId: 'p1',
      duration: const Duration(minutes: 25),
    );
    final id = container.read(activeFocusSessionProvider).valueOrNull!.id;

    // The UI tap and the remote stop arrive at the same time.
    await Future.wait([
      notifier.endSession(reason: FocusSessionEndReason.userEarlyExit),
      notifier.endSession(reason: FocusSessionEndReason.userEarlyExit),
    ]);
    await pumpEventQueue();

    expect(social.calls.where((c) => c.startsWith('end:')), ['end:$id:early']);
    expect(social.calls.first, 'start:$id');
  });

  test('sign_out_helper_ends_the_active_session_and_its_shields', () async {
    final policies = _MemPolicyRepo();
    final sessions = _MemSessionRepo();
    final engine = _FakeEngine();
    await policies.upsertPolicy(
      FocusPolicy(
        id: 'p1',
        name: 'Policy',
        allowedApps: const [
          AppIdentifier(platform: AppPlatform.android, id: 'a'),
        ],
        friction: FocusFrictionSettings.defaults,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        restrictionEngineProvider.overrideWithValue(engine),
        notificationServiceProvider
            .overrideWithValue(_FakeNotificationService()),
        crewSessionServiceProvider
            .overrideWithValue(_FakeCrewSessionService()),
      ],
    );
    addTearDown(container.dispose);

    // No session: the helper does nothing.
    await endActiveFocusSession(container);
    expect(engine.ended, isFalse);

    await container.read(activeFocusSessionProvider.future);
    await container.read(activeFocusSessionProvider.notifier).startSession(
          policyId: 'p1',
          duration: const Duration(minutes: 25),
        );

    await endActiveFocusSession(container);

    expect(engine.ended, isTrue);
    expect(sessions.active, isNull);
    expect(container.read(activeFocusSessionProvider).valueOrNull, isNull);
  });
}

class _FakeCrewSessionService implements CrewSessionService {
  final List<String> events = [];

  @override
  Future<void> onSessionStarted(FocusSession s, {String? taskTitle}) async {
    events.add('started:${s.id}');
  }

  @override
  Future<void> onSessionEnded(
    FocusSession s,
    FocusSessionEndReason r,
  ) async {
    events.add('ended:${s.id}:${r.name}');
  }

  // The other members are not used by the controller.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemPolicyRepo implements FocusPolicyRepository {
  final Map<String, FocusPolicy> _byId = {};

  @override
  Future<void> deletePolicy(String id) async {
    _byId.remove(id);
  }

  @override
  Future<FocusPolicy?> getPolicy(String id) async => _byId[id];

  @override
  Future<List<FocusPolicy>> listPolicies() async =>
      _byId.values.toList(growable: false);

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
  Future<void> clearActiveSession() async {
    active = null;
  }

  @override
  Future<void> clearHistory() async {
    history.clear();
  }

  @override
  Future<FocusSession?> getActiveSession() async => active;

  @override
  Future<List<FocusSession>> listHistory() async => List.of(history);

  @override
  Future<void> saveActiveSession(FocusSession session) async {
    active = session;
  }
}

class _FakeEngine implements RestrictionEngine {
  bool started = false;
  Object? startError;
  bool ended = false;

  @override
  Future<void> endSession() async {
    ended = true;
  }

  @override
  Future<void> setCardRequired({required bool required}) async {}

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
  Future<void> requestPermissions() async {}

  @override
  Future<void> configureApps() async {}

  @override
  Future<void> syncShieldConfig({
    required String? topTaskTitle,
    required DateTime? sessionEndsAt,
    required bool isSessionActive,
  }) async {}

  @override
  Future<void> startEmergencyException({required Duration duration}) async {}

  @override
  Future<void> startSession({
    required DateTime endsAt,
    required List<AppIdentifier> allowedApps,
    required FocusFrictionSettings friction,
  }) async {
    if (startError case final e?) throw e;
    started = true;
  }
}

class _FakeNotificationService extends NotificationService {
  @override
  Future<void> cancel(int notificationId) async {}

  @override
  Future<void> init({required void Function(String route) onDeepLink}) async {}

  @override
  Future<void> scheduleFocusSessionComplete({
    required int notificationId,
    required DateTime endsAt,
    required String title,
    required String body,
    required String route,
  }) async {}

  @override
  Future<bool> scheduleDailyReminder({
    required int hour,
    required int minute,
  }) async =>
      true;
}
