import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:win_flutter/features/social/clown_photo_store.dart';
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
  late ClownPhotoStore photoStore;

  Future<void> setUpContainer({
    Map<String, Object> initialPrefs = const {},
    FakeSocialRepository? repository,
    String? userId = 'me',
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
    final photoDir = await Directory.systemTemp.createTemp('clown_photos');
    addTearDown(() => photoDir.delete(recursive: true));
    photoStore = ClownPhotoStore(directory: () async => photoDir);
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
        socialUserIdProvider.overrideWithValue(userId),
        socialRepositoryProvider.overrideWithValue(repo),
        restrictionEngineProvider.overrideWithValue(engine),
        focusPolicyRepositoryProvider.overrideWithValue(policies),
        focusSessionRepositoryProvider.overrideWithValue(sessions),
        notificationServiceProvider.overrideWithValue(_Notifications()),
        crewTaskTitleReaderProvider.overrideWithValue(() => 'Write report'),
        clownPhotoStoreProvider.overrideWithValue(photoStore),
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
    final raw = prefs.getString('social.pendingEnds.me');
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
        'social.lastCrew.me': ['u2'],
        'social.hideTaskName.me': true,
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

  group('clown photo', () {
    final png = Uint8List.fromList([1, 2, 3]);

    test('photo_goes_up_before_the_early_end', () async {
      await setUpContainer();
      container.read(pendingCrewChoiceProvider.notifier).state = _crew;
      await service().onSessionStarted(session());
      await photoStore.savePending('s1', png);

      await service().onSessionEnded(
        session(),
        FocusSessionEndReason.userEarlyExit,
      );

      final upload = repo.calls.indexOf('upload:s1');
      final end = repo.calls.indexOf('end:s1:early');
      expect(upload, isNonNegative);
      expect(end, greaterThan(upload));
      expect(repo.calls, isNot(contains('attach:s1')));
      expect(repo.photos['s1'], png);
      expect(await photoStore.pending('s1'), isNull);
    });

    test('failed_upload_is_retried_and_attached_on_resume', () async {
      await setUpContainer();
      container.read(pendingCrewChoiceProvider.notifier).state = _crew;
      await service().onSessionStarted(session());
      await photoStore.savePending('s1', png);
      repo.failUploads = true;

      await service().onSessionEnded(
        session(),
        FocusSessionEndReason.userEarlyExit,
      );
      expect(repo.calls, contains('end:s1:early'));
      expect(await photoStore.pending('s1'), isNotNull);

      repo.failUploads = false;
      await service().onAppResumed();

      expect(repo.photos['s1'], png);
      expect(repo.calls.last, 'attach:s1');
      expect(await photoStore.pending('s1'), isNull);
      expect(prefs.getString('social.pendingPhotos.me'), isNull);
    });

    test('offline_end_sends_the_photo_before_the_queued_end', () async {
      await setUpContainer();
      container.read(pendingCrewChoiceProvider.notifier).state = _crew;
      await service().onSessionStarted(session());
      await photoStore.savePending('s1', png);
      repo.offline = true;

      await service().onSessionEnded(
        session(),
        FocusSessionEndReason.userEarlyExit,
      );

      repo.offline = false;
      repo.calls.clear();
      await service().onAppResumed();

      // The queued end attaches the photo. No separate attach call.
      expect(repo.calls.indexOf('upload:s1'), 0);
      expect(repo.calls, contains('end:s1:early'));
      expect(repo.calls, isNot(contains('attach:s1')));
    });

    test('photo_without_a_crew_is_deleted', () async {
      await setUpContainer();
      await photoStore.savePending('solo', png);

      await service().onSessionEnded(
        session('solo'),
        FocusSessionEndReason.userEarlyExit,
      );

      expect(repo.calls, isNot(contains('upload:solo')));
      expect(await photoStore.pending('solo'), isNull);
    });

    test('completed_end_sends_no_photo', () async {
      await setUpContainer();
      container.read(pendingCrewChoiceProvider.notifier).state = _crew;
      await service().onSessionStarted(session());
      await photoStore.savePending('s1', png);

      await service().onSessionEnded(session(), FocusSessionEndReason.completed);

      expect(repo.calls, isNot(contains('upload:s1')));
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
    expect(pendingEnds().map((e) => (e['id'], e['completed'])), [
      ('s1', false),
    ]);
    expect(pendingEnds().single['queuedAt'], isA<String>());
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

  test('end_with_expired_token_stays_queued', () async {
    final failing = _FailingEndRepository()
      ..endError = const PostgrestException(
        message: 'JWT expired',
        code: 'PGRST303',
      );
    await setUpContainer(repository: failing);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );
    expect(pendingEnds().map((e) => e['id']), ['s1']);

    // The flush keeps the end for each failure that a retry can fix.
    for (final error in const [
      PostgrestException(message: 'JWT expired', code: 'PGRST301'),
      PostgrestException(message: 'not_authenticated', code: '42501'),
      PostgrestException(message: 'serialization', code: '40001'),
      PostgrestException(message: 'timeout', code: '57014'),
      PostgrestException(message: 'connection', code: '08006'),
    ]) {
      failing.endError = error;
      await service().onAppResumed();
      expect(pendingEnds().map((e) => e['id']), ['s1'], reason: error.code);
    }

    failing.endError = null;
    await service().onAppResumed();
    expect(failing.calls, contains('end:s1:early'));
    expect(pendingEnds(), isEmpty);
  });

  test('queued_end_with_a_permanent_error_is_dropped', () async {
    final failing = _FailingEndRepository();
    await setUpContainer(
      repository: failing,
      initialPrefs: {
        'social.pendingEnds.me': jsonEncode([
          {
            'id': 's1',
            'completed': false,
            'queuedAt': DateTime.now().toUtc().toIso8601String(),
          },
        ]),
      },
    );

    failing.endError = const PostgrestException(
      message: 'invalid_reason',
      code: '22023',
    );
    await service().onAppResumed();

    expect(pendingEnds(), isEmpty);
  });

  test('queued_end_expires_after_7_days', () async {
    final now = DateTime.now().toUtc();
    await setUpContainer(
      initialPrefs: {
        'social.pendingEnds.me': jsonEncode([
          {
            'id': 'old',
            'completed': false,
            'queuedAt':
                now.subtract(const Duration(days: 8)).toIso8601String(),
          },
          {
            'id': 'new',
            'completed': false,
            'queuedAt':
                now.subtract(const Duration(days: 6)).toIso8601String(),
          },
        ]),
      },
    );

    await service().onAppResumed();

    expect(repo.calls, ['end:new:early']);
    expect(pendingEnds(), isEmpty);
  });

  test('start_with_an_ex_friend_retries_with_accepted_friends', () async {
    final rejecting = _MemberCheckRepository(allowed: {'u2'});
    await setUpContainer(repository: rejecting);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());

    expect(rejecting.calls, ['start:s1']);
    expect(rejecting.lastStartMemberIds, ['u2']);
    expect(rejecting.startAttempts, 2);
    expect(service().activeSessionId, 's1');
    expect(await service().startedCrew('s1'), ['u2']);
    final saved = await container.read(crewPreferencesProvider).load();
    expect(saved.memberIds, ['u2']);
  });

  test('start_with_no_friend_left_starts_no_crew_session', () async {
    final rejecting = _MemberCheckRepository(allowed: {});
    await setUpContainer(repository: rejecting);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());

    expect(rejecting.startAttempts, 1);
    expect(rejecting.calls, isEmpty);
    expect(service().activeSessionId, isNull);
    expect(await service().startedCrew('s1'), isNull);
    final saved = await container.read(crewPreferencesProvider).load();
    expect(saved.memberIds, isEmpty);
  });

  test('start_retries_only_once', () async {
    // u3 is an accepted friend, but the server still rejects it.
    final rejecting = _MemberCheckRepository(allowed: {'u2'})
      ..alwaysReject = true;
    await setUpContainer(repository: rejecting);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());

    expect(rejecting.startAttempts, 2);
    expect(service().activeSessionId, isNull);
  });

  test('start_with_unknown_result_is_retried_then_tracked', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    repo.offline = true;

    // Both attempts fail with a network error. The server can have saved
    // the session, thus the service keeps it and sends the end.
    await service().onSessionStarted(session());
    expect(service().activeSessionId, 's1');
    expect(await service().startedCrew('s1'), isNull);

    repo.offline = false;
    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );

    expect(repo.calls, ['end:s1:early']);
  });

  test('start_rejected_by_the_server_is_not_tracked', () async {
    final rejecting = _StartErrorRepository(
      const PostgrestException(message: 'invalid_planned_end', code: '22023'),
    );
    await setUpContainer(repository: rejecting);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());
    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );

    expect(rejecting.startAttempts, 1);
    expect(service().activeSessionId, isNull);
    expect(repo.calls, isEmpty);
    expect(pendingEnds(), isEmpty);
  });

  test('start_with_a_gateway_error_is_retried', () async {
    final failing = _StartErrorRepository(
      const PostgrestException(message: 'Gateway Timeout', code: '504'),
      failures: 1,
    );
    await setUpContainer(repository: failing);
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;

    await service().onSessionStarted(session());

    expect(failing.startAttempts, 2);
    expect(await service().startedCrew('s1'), ['u2', 'u3']);
  });

  test('a_null_user_id_never_reads_or_writes_the_queue', () async {
    final shared = {
      'social.activeCrewSession': 's1',
      'social.pendingEnds': jsonEncode([
        {'id': 's0', 'completed': false, 'queuedAt': '2026-12-01T00:00:00Z'},
      ]),
    };
    await setUpContainer(initialPrefs: shared, userId: null);

    expect(service().activeSessionId, isNull);
    await service().onAppStarted();
    await service().onSessionEnded(session(), FocusSessionEndReason.userEarlyExit);

    expect(repo.calls, isEmpty);
    expect(prefs.getKeys(), shared.keys.toSet());
    expect(prefs.getString('social.pendingEnds'), shared['social.pendingEnds']);
  });

  test('app_restart_resumes_heartbeat_and_sends_end', () async {
    await setUpContainer(initialPrefs: {'social.activeCrewSession.me': 's1'});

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
    expect(prefs.getString('social.activeCrewSession.me'), isNull);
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
    final id = container.read(activeFocusSessionProvider).value!.id;
    expect(repo.calls, ['start:$id']);

    engine.authorized = false;
    await service().onAppResumed();
    // The controller does not await the crew end, so that the end never
    // blocks the focus session. An early exit first checks the clown photo
    // on disk. That real file I/O can outlast pumpEventQueue, so wait for
    // the crew end itself.
    await controller.lastCrewEnd;

    expect(container.read(activeFocusSessionProvider).value, isNull);
    expect(sessions.history.first.endReason, FocusSessionEndReason.userEarlyExit);
    expect(repo.calls, ['start:$id', 'heartbeat:$id', 'end:$id:early']);
  });

  test('screen_time_never_authorized_does_not_end_session', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await setUpContainer();
    engine.authorized = false;
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    final controller = container.read(activeFocusSessionProvider.notifier);
    await container.read(activeFocusSessionProvider.future);
    final started = await controller.startSession(
      policyId: 'p1',
      duration: const Duration(minutes: 25),
    );
    expect(started, isTrue);
    await pumpEventQueue();
    final id = container.read(activeFocusSessionProvider).value!.id;

    await service().onAppResumed();
    await pumpEventQueue();

    expect(container.read(activeFocusSessionProvider).value, isNotNull);
    expect(repo.calls, ['start:$id', 'heartbeat:$id']);
  });

  test('end_sends_the_end_time', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    final before = DateTime.now().toUtc();
    await service().onSessionEnded(
      session(),
      FocusSessionEndReason.userEarlyExit,
    );

    expect(repo.lastEndedAt, isNotNull);
    expect(repo.lastEndedAt!.isBefore(before), isFalse);
  });

  test('end_sends_the_pause_time_of_the_device', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    // Two pauses: 60 s ended, and one that runs for about 30 s now.
    final paused = session().copyWith(
      pausedSeconds: 60,
      pauseCount: 2,
      pausedAt: DateTime.now().subtract(const Duration(seconds: 30)),
    );
    await service().onSessionEnded(paused, FocusSessionEndReason.completed);

    expect(repo.calls.last, 'end:s1:completed');
    expect(repo.lastPausedSeconds, inInclusiveRange(89, 91));
  });

  test('queued_end_keeps_the_pause_time', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    repo.offline = true;
    await service().onSessionEnded(
      session().copyWith(pausedSeconds: 45),
      FocusSessionEndReason.completed,
    );
    expect(pendingEnds().single['pausedSeconds'], 45);

    repo.offline = false;
    await service().onAppResumed();
    expect(repo.calls.last, 'end:s1:completed');
    expect(repo.lastPausedSeconds, 45);
  });

  test('an_end_queued_before_sign_out_is_sent_at_the_next_sign_in', () async {
    // Sign-out keeps social.pendingEnds.<uid> (isCrewOutboxKey). A new
    // service for the same user sends it when bootstrap calls
    // flushPendingEnds after the sign-in.
    await setUpContainer(
      initialPrefs: {
        'social.pendingEnds.me': jsonEncode([
          {
            'id': 's1',
            'completed': false,
            'reason': 'early_exit',
            'queuedAt': DateTime.now().toUtc().toIso8601String(),
          },
        ]),
        // The queue of another user stays untouched.
        'social.pendingEnds.other': jsonEncode([
          {'id': 's9', 'completed': false, 'reason': 'early_exit'},
        ]),
      },
    );

    await service().flushPendingEnds();

    expect(repo.calls, ['end:s1:early']);
    expect(pendingEnds(), isEmpty);
    expect(prefs.getString('social.pendingEnds.other'), isNotNull);
  });

  test('queued_end_sends_the_original_end_time', () async {
    // A whole second: the ISO text keeps the value exact.
    final now = DateTime.now().toUtc();
    final endedAt = DateTime.utc(now.year, now.month, now.day, now.hour)
        .subtract(const Duration(hours: 1));
    await setUpContainer(
      initialPrefs: {
        'social.pendingEnds.me': jsonEncode([
          {
            'id': 's1',
            'completed': false,
            'queuedAt': endedAt.toIso8601String(),
          },
        ]),
      },
    );

    await service().onAppStarted();

    expect(repo.calls, ['end:s1:early']);
    expect(repo.lastEndedAt, endedAt);
  });

  test('end_orphaned_session_sends_interrupted', () async {
    await setUpContainer(initialPrefs: {'social.activeCrewSession.me': 's1'});
    expect(service().activeSessionId, 's1');

    await service().endOrphanedSession();

    expect(repo.calls, ['end:s1:interrupted']);
    expect(service().activeSessionId, isNull);
    expect(prefs.getString('social.activeCrewSession.me'), isNull);

    // A second call does nothing.
    await service().endOrphanedSession();
    expect(repo.calls, ['end:s1:interrupted']);
  });

  test('offline_orphan_end_queues_interrupted', () async {
    await setUpContainer(initialPrefs: {'social.activeCrewSession.me': 's1'});
    repo.offline = true;

    await service().endOrphanedSession();

    expect(pendingEnds().single['reason'], 'interrupted');
    expect(pendingEnds().single['completed'], false);

    repo.offline = false;
    await service().onAppStarted();
    expect(repo.calls, ['end:s1:interrupted']);
    expect(pendingEnds(), isEmpty);
  });

  test('old_queue_entries_with_only_completed_still_send', () async {
    final now = DateTime.now().toUtc().toIso8601String();
    await setUpContainer(
      initialPrefs: {
        'social.pendingEnds.me': jsonEncode([
          {'id': 'a', 'completed': true, 'queuedAt': now},
          {'id': 'b', 'completed': false, 'queuedAt': now},
          {'id': 'c', 'completed': false, 'reason': 'bogus', 'queuedAt': now},
        ]),
      },
    );

    await service().onAppStarted();

    expect(repo.calls, ['end:a:completed', 'end:b:early', 'end:c:early']);
    expect(pendingEnds(), isEmpty);
  });

  test('focus_end_reasons_map_to_crew_end_reasons', () {
    expect(
      CrewSessionService.crewEndReasonFor(FocusSessionEndReason.completed),
      CrewEndReason.completed,
    );
    expect(
      CrewSessionService.crewEndReasonFor(FocusSessionEndReason.userEarlyExit),
      CrewEndReason.earlyExit,
    );
    expect(
      CrewSessionService.crewEndReasonFor(FocusSessionEndReason.approvedExit),
      CrewEndReason.approvedExit,
    );
    expect(
      CrewSessionService.crewEndReasonFor(FocusSessionEndReason.engineFailure),
      CrewEndReason.interrupted,
    );
  });

  test('approved_exit_ends_the_crew_session_as_approved', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());

    await service().onSessionEnded(session(), FocusSessionEndReason.approvedExit);

    expect(repo.calls.last, 'end:s1:approved');
  });

  test('approved_exit_end_survives_the_queue', () async {
    await setUpContainer();
    container.read(pendingCrewChoiceProvider.notifier).state = _crew;
    await service().onSessionStarted(session());
    repo.offline = true;

    await service().onSessionEnded(session(), FocusSessionEndReason.approvedExit);
    expect(pendingEnds().single['reason'], 'approved_exit');

    repo.offline = false;
    await service().onAppResumed();
    expect(repo.calls.last, 'end:s1:approved');
  });

  test('end_with_no_focus_session_ends_the_orphaned_crew_session', () async {
    await setUpContainer(initialPrefs: {'social.activeCrewSession.me': 's1'});
    final controller = container.read(activeFocusSessionProvider.notifier);
    expect(await container.read(activeFocusSessionProvider.future), isNull);

    await controller.endSession(reason: FocusSessionEndReason.userEarlyExit);
    // The end is fire-and-forget, and it deletes a leftover clown photo with
    // real file I/O first, which pumpEventQueue does not wait for.
    for (var i = 0; i < 200 && repo.calls.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(repo.calls, ['end:s1:interrupted']);
    expect(service().activeSessionId, isNull);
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
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
  }) {
    throw const PostgrestException(message: 'session_not_found', code: 'P0002');
  }
}

class _FailingEndRepository extends FakeSocialRepository {
  PostgrestException? endError;

  @override
  Future<void> endCrewSession(
    String sessionId, {
    required bool completed,
    DateTime? endedAt,
    CrewEndReason? reason,
    int? pausedSeconds,
  }) {
    final e = endError;
    if (e != null) throw e;
    return super.endCrewSession(
      sessionId,
      completed: completed,
      endedAt: endedAt,
      reason: reason,
      pausedSeconds: pausedSeconds,
    );
  }
}

/// The first [failures] start calls throw [error].
class _StartErrorRepository extends FakeSocialRepository {
  _StartErrorRepository(this.error, {this.failures = 1 << 30});

  final Object error;
  final int failures;
  int startAttempts = 0;

  @override
  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  }) {
    startAttempts++;
    if (startAttempts <= failures) throw error;
    return super.startCrewSession(
      sessionId: sessionId,
      plannedEndAt: plannedEndAt,
      memberIds: memberIds,
      taskTitle: taskTitle,
      hideTaskName: hideTaskName,
    );
  }
}

/// The server rejects a crew with a member that is not in [allowed].
class _MemberCheckRepository extends FakeSocialRepository {
  _MemberCheckRepository({required Set<String> allowed})
      : _allowed = allowed,
        super(
          edges: [
            for (final id in allowed)
              FriendEdge(
                id: 'f_$id',
                other: Profile(
                  userId: id,
                  username: 'user_$id',
                  displayName: null,
                  discoverableByEmail: true,
                ),
                status: FriendStatus.accepted,
                incoming: false,
              ),
            const FriendEdge(
              id: 'f_pending',
              other: Profile(
                userId: 'u3',
                username: 'user_u3',
                displayName: null,
                discoverableByEmail: true,
              ),
              status: FriendStatus.pending,
              incoming: true,
            ),
          ],
        );

  final Set<String> _allowed;
  int startAttempts = 0;
  bool alwaysReject = false;

  @override
  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  }) {
    startAttempts++;
    if (alwaysReject || !memberIds.every(_allowed.contains)) {
      throw const PostgrestException(
        message: 'member_not_allowed',
        code: '42501',
      );
    }
    return super.startCrewSession(
      sessionId: sessionId,
      plannedEndAt: plannedEndAt,
      memberIds: memberIds,
      taskTitle: taskTitle,
      hideTaskName: hideTaskName,
    );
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
