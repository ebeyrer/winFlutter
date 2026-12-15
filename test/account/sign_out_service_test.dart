import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/linear_integration_controller.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/tasks/tasks_providers.dart';
import 'package:win_flutter/data/tasks/tasks_schema.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

/// User data and device settings, as a real device has them.
const Map<String, Object> _initialPrefs = {
  // Device settings.
  'app_theme_mode': 'ocean',
  'app_theme_brightness': 'dark',
  'reminder.enabled': true,
  'reminder.hour': 7,
  'reminder.minute': 30,
  'settings_one_hand_mode_enabled': true,
  'onboarding.completed.user-a': true,
  // User data.
  'habits_v1': '[]',
  'habits_completed_2026-12-08': '[]',
  'today_reflection_2026-12-08': 'Secret',
  'today_reflection.user-a.2026-12-08': 'Secret',
  'focus_active_session_v1': '{}',
  'focus_session_history_v1': '[]',
  'focus_policies_v1': '[]',
  'focus_pomodoro_timer_v1': '{}',
  'focus_active_session_task_unlock_v1': '{}',
  'today_focus_enabled_2026-12-08': true,
  'today_active_timer_2026-12-08': '{}',
  'today_day_2026-12-08': '{}',
  'all_tasks_sort_field': 'date',
  'today_dashboard_section_order_v1': '[]',
  'settings_morning_wizard_last_shown_ymd_v1': '2026-12-08',
  'settings_dumb_phone_onboarding_complete_v1': true,
  'linear_last_sync_at_ms_v1': 1,
  'score.celebrated.user-a.2026-12-08': true,
  // The crew outbox of user A: a queued early exit and its clown photo.
  'social.pendingEnds.user-a':
      '[{"id":"s1","completed":false,"reason":"early_exit","queuedAt":"2026-12-08T10:00:00.000Z"}]',
  'social.pendingPhotos.user-a': '{"s1":"2026-12-08T10:00:00.000Z"}',
  'social.activeCrewSession.user-a': 's1',
  lastUserIdKey: 'user-a',
};

/// The crew outbox keys stay after sign-out (crew integrity fix 1).
const Set<String> _outboxKeys = {
  'social.pendingEnds.user-a',
  'social.pendingPhotos.user-a',
};

const Set<String> _deviceKeys = {
  'app_theme_mode',
  'app_theme_brightness',
  'reminder.enabled',
  'reminder.hour',
  'reminder.minute',
  'settings_one_hand_mode_enabled',
  'onboarding.completed.user-a',
};

void main() {
  late SharedPreferences prefs;
  late FlutterSecureStorage secure;
  late Directory supportDir;
  late LocalUserDataCleaner cleaner;
  late int resets;
  late List<String> events;

  setUp(() async {
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);

    SharedPreferences.setMockInitialValues(_initialPrefs);
    prefs = await SharedPreferences.getInstance();
    FlutterSecureStorage.setMockInitialValues({
      LinearIntegrationController.apiKeyStorageKey: 'lin_api_secret',
    });
    secure = const FlutterSecureStorage();

    supportDir = await Directory.systemTemp.createTemp('sign_out_test');
    addTearDown(() async {
      if (await supportDir.exists()) await supportDir.delete(recursive: true);
    });
    final photos = Directory('${supportDir.path}/clown_photos');
    await photos.create();
    await File('${photos.path}/s1.png').writeAsBytes([1, 2, 3]);
    await File('${photos.path}/s2.png').writeAsBytes([4, 5, 6]);

    events = [];
    cleaner = LocalUserDataCleaner(
      prefs: prefs,
      secureStorage: secure,
      photoStore: ClownPhotoStore(directory: () async => supportDir),
      releaseRestrictions: () async {
        // The shields go after the session data is gone.
        final cleared = !prefs.containsKey('focus_active_session_v1');
        events.add(cleared ? 'release' : 'release:before-clear');
      },
    );
    resets = 0;
  });

  SignOutService service({
    Object? signOutError,
    bool signedInAfter = false,
    Future<void> Function()? endFocusSession,
  }) {
    return SignOutService(
      signOut: () async {
        events.add('signOut');
        if (signOutError != null) throw signOutError;
      },
      isSignedIn: () => signedInAfter,
      cleaner: cleaner,
      resetUserState: () => resets++,
      endFocusSession: endFocusSession,
    );
  }

  /// The user data is gone. The crew outbox (the queued end and the queued
  /// photo s1) stays; the photo s2 that waits for no end is gone.
  Future<void> expectUserDataCleared() async {
    expect(prefs.getKeys(), {..._deviceKeys, ..._outboxKeys});
    expect(
      prefs.getString('social.pendingEnds.user-a'),
      _initialPrefs['social.pendingEnds.user-a'],
    );
    expect(prefs.getString('app_theme_mode'), 'ocean');
    expect(prefs.getInt('reminder.hour'), 7);
    expect(
      await secure.read(key: LinearIntegrationController.apiKeyStorageKey),
      isNull,
    );
    final photos = '${supportDir.path}/clown_photos';
    expect(await File('$photos/s1.png').readAsBytes(), [1, 2, 3]);
    expect(await File('$photos/s2.png').exists(), isFalse);
  }

  group('SignOutService', () {
    test('clears_user_keys_keeps_device_settings_and_deletes_secrets',
        () async {
      await service().signOut();

      await expectUserDataCleared();
      expect(resets, 1);
    });

    test('a_server_error_after_the_local_sign_out_still_clears', () async {
      await expectLater(
        service(signOutError: StateError('offline')).signOut(),
        throwsStateError,
      );

      await expectUserDataCleared();
      expect(resets, 1);
    });

    test('a_failed_sign_out_with_a_live_session_keeps_the_data', () async {
      await expectLater(
        service(signOutError: StateError('offline'), signedInAfter: true)
            .signOut(),
        throwsStateError,
      );

      expect(prefs.getKeys(), _initialPrefs.keys.toSet());
      expect(resets, 0);
    });

    test('sign_out_ends_the_focus_session_first_and_releases_shields',
        () async {
      await service(
        endFocusSession: () async {
          // The session data is still there when the session ends.
          expect(prefs.containsKey('focus_active_session_v1'), isTrue);
          events.add('endFocus');
        },
      ).signOut();

      expect(events, ['endFocus', 'signOut', 'release']);
      await expectUserDataCleared();
    });

    test('a_failed_focus_session_end_does_not_stop_the_sign_out', () async {
      await service(
        endFocusSession: () async => throw StateError('engine down'),
      ).signOut();

      expect(events, ['signOut', 'release']);
      await expectUserDataCleared();
      expect(resets, 1);
    });

    test('a_failed_shield_release_does_not_stop_the_clear', () async {
      final failing = LocalUserDataCleaner(
        prefs: prefs,
        secureStorage: secure,
        photoStore: ClownPhotoStore(directory: () async => supportDir),
        releaseRestrictions: () async => throw StateError('engine down'),
      );
      await failing.clear();

      await expectUserDataCleared();
    });

    test('sign_out_flushes_the_crew_outbox_while_signed_in', () async {
      await SignOutService(
        signOut: () async => events.add('signOut'),
        isSignedIn: () => false,
        cleaner: cleaner,
        resetUserState: () => resets++,
        endFocusSession: () async => events.add('endFocus'),
        flushCrewOutbox: () async {
          // The queue is still there, and the user is still signed in.
          expect(prefs.containsKey('social.pendingEnds.user-a'), isTrue);
          events.add('flush');
        },
      ).signOut();

      expect(events, ['endFocus', 'flush', 'signOut', 'release']);
    });

    test('a_failed_crew_outbox_flush_does_not_stop_the_sign_out', () async {
      await SignOutService(
        signOut: () async => events.add('signOut'),
        isSignedIn: () => false,
        cleaner: cleaner,
        resetUserState: () => resets++,
        flushCrewOutbox: () async => throw const SocketException('offline'),
      ).signOut();

      expect(events, ['signOut', 'release']);
      await expectUserDataCleared();
    });

    test('account_deletion_clear_drops_the_crew_outbox', () async {
      await service().clearUserData(keepCrewOutbox: false);

      expect(prefs.getKeys(), _deviceKeys);
      expect(
        await Directory('${supportDir.path}/clown_photos').exists(),
        isFalse,
      );
    });

    test('crew_outbox_keys_are_scoped_by_user', () {
      expect(isCrewOutboxKey('social.pendingEnds.user-a'), isTrue);
      expect(isCrewOutboxKey('social.pendingPhotos.user-a'), isTrue);
      expect(isCrewOutboxKey('social.activeCrewSession.user-a'), isFalse);
      expect(isCrewOutboxKey('social.pendingEnds'), isFalse);
    });

    test('release_focus_restrictions_ends_shields_and_clears_shield_text',
        () async {
      final engine = _RecordingEngine(failEnd: true);
      await releaseFocusRestrictions(engine);

      expect(engine.calls, ['endSession', 'syncShieldConfig:false:null']);
    });

    test('device_setting_keys_are_the_allowlist', () {
      expect(isDeviceSettingKey('app_theme_mode'), isTrue);
      expect(isDeviceSettingKey('onboarding.completed.any-user'), isTrue);
      expect(isDeviceSettingKey('habits_v1'), isFalse);
      expect(isDeviceSettingKey(lastUserIdKey), isFalse);
    });
  });

  group('UserChangeGuard', () {
    UserChangeGuard guard() => UserChangeGuard(
          prefs: prefs,
          cleaner: cleaner,
          resetUserState: () => resets++,
        );

    test('the_same_user_keeps_the_data', () async {
      expect(await guard().onUser('user-a'), isFalse);

      expect(prefs.getKeys(), _initialPrefs.keys.toSet());
      expect(resets, 0);
    });

    test('a_signed_out_state_keeps_the_data', () async {
      expect(await guard().onUser(null), isFalse);

      expect(prefs.getKeys(), _initialPrefs.keys.toSet());
    });

    test('a_different_user_clears_the_data_before_it_is_read', () async {
      final future = guard().onUser('user-b');
      // The SharedPreferences cache is clear before the first await ends.
      expect(prefs.getString('habits_v1'), isNull);
      expect(await future, isTrue);

      expect(prefs.getString(lastUserIdKey), 'user-b');
      // The crew outbox of user A stays for the next sign-in of user A.
      expect(prefs.getKeys(), {..._deviceKeys, ..._outboxKeys, lastUserIdKey});
      // The shields of user A go away.
      expect(events, ['release']);
      expect(
        await secure.read(key: LinearIntegrationController.apiKeyStorageKey),
        isNull,
      );
      expect(
        await File('${supportDir.path}/clown_photos/s2.png').exists(),
        isFalse,
      );
      expect(resets, 1);
    });

    test('no_last_user_records_the_user_and_keeps_the_data', () async {
      await prefs.remove(lastUserIdKey);

      expect(await guard().onUser('user-b'), isFalse);

      expect(prefs.getString(lastUserIdKey), 'user-b');
      expect(prefs.getString('habits_v1'), '[]');
    });

    test('no_last_user_deletes_legacy_reflections_before_the_first_await',
        () async {
      // An updated install: the old app kept notes with no user id.
      await prefs.remove(lastUserIdKey);

      final future = guard().onUser('user-b');
      expect(prefs.getString('today_reflection_2026-12-08'), isNull);
      expect(await future, isFalse);

      // The scoped data and the other local data stay.
      expect(prefs.getString('today_reflection.user-a.2026-12-08'), 'Secret');
      expect(prefs.getString('habits_v1'), '[]');
    });
  });

  test('resetUserProviders_resets_user_state_and_keeps_services', () {
    final userData = StateProvider<String>((ref) => 'empty');
    final container = ProviderContainer(
      observers: [liveProviderTracker],
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    container.read(userData.notifier).state = 'notes of user A';
    container.read(tasksSchemaProvider.notifier).state = TasksSchema.full;
    container.read(sharedPreferencesProvider);

    resetUserProviders(container);

    expect(container.read(userData), 'empty');
    expect(container.read(tasksSchemaProvider), TasksSchema.full);
    expect(container.read(sharedPreferencesProvider), same(prefs));
  });
}

class _RecordingEngine implements RestrictionEngine {
  _RecordingEngine({this.failEnd = false});

  final bool failEnd;
  final List<String> calls = [];

  @override
  Future<void> endSession() async {
    calls.add('endSession');
    if (failEnd) throw StateError('end failed');
  }

  @override
  Future<void> syncShieldConfig({
    required String? topTaskTitle,
    required DateTime? sessionEndsAt,
    required bool isSessionActive,
  }) async {
    calls.add('syncShieldConfig:$isSessionActive:$topTaskTitle');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
