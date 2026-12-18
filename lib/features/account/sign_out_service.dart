import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth.dart';
import '../../app/env.dart';
import '../../app/linear_integration_controller.dart';
import '../../app/router.dart';
import '../../app/supabase.dart';
import '../../app/theme.dart';
import '../../data/reflections/reflection_store.dart';
import '../../data/social/social_providers.dart';
import '../../data/tasks/tasks_providers.dart';
import '../../platform/deep_link/deep_link_handler.dart';
import '../../platform/notifications/notification_service.dart';
import '../../platform/push/push_notification_service.dart';
import '../../domain/focus/focus_session.dart';
import '../../platform/restriction_engine/restriction_engine.dart';
import '../focus/focus_providers.dart';
import '../focus/focus_session_controller.dart';
import '../focus/remote_focus_command_handler.dart';
import '../social/clown_photo_store.dart';
import '../social/crew_session_service.dart';

/// The SharedPreferences keys that stay on the device after sign-out.
///
/// These keys are settings of the device, not data of a user:
/// - The theme (palette and light or dark mode).
/// - Reminder switches, local times and quiet days.
/// - The one-hand mode and the screen padding (layout of this device).
const Set<String> deviceSettingKeys = {
  'app_theme_mode',
  'app_theme_brightness',
  'reminder.enabled',
  'reminder.hour',
  'reminder.minute',
  'reminder.afternoon.enabled',
  'reminder.afternoon.minutes',
  'reminder.evening.enabled',
  'reminder.evening.minutes',
  'reminder.quiet',
  'settings_one_hand_mode_enabled',
  'settings_one_hand_mode_hand',
  'settings_disable_horizontal_screen_padding',
};

/// The key prefixes that stay on the device after sign-out.
///
/// `onboarding.completed.<uid>` has only a flag. If it stays, a user who
/// signs in again does not see the first-run screens again.
const List<String> deviceSettingPrefixes = ['onboarding.completed.'];

/// Returns true if [key] is a device setting (see [deviceSettingKeys]).
bool isDeviceSettingKey(String key) =>
    deviceSettingKeys.contains(key) ||
    deviceSettingPrefixes.any(key.startsWith);

/// Returns true if [key] is a crew outbox key: the queued crew session ends
/// (`social.pendingEnds.<uid>`) or the queued clown photos
/// (`social.pendingPhotos.<uid>`) of one user.
///
/// These keys stay after sign-out. A queued early exit must reach the
/// server: else the server auto-completes the session (no alert, and a late
/// report can still verify it). The keys have the user id, so the queue is
/// sent only when the same user signs in again.
bool isCrewOutboxKey(String key) =>
    key.startsWith('${CrewSessionService.pendingEndsKey}.') ||
    key.startsWith('${CrewSessionService.pendingPhotosKey}.');

/// The key of the id of the last user that used this device.
const String lastUserIdKey = 'auth.last_user_id_v1';

/// Deletes the data of the user on this device.
class LocalUserDataCleaner {
  LocalUserDataCleaner({
    required SharedPreferences prefs,
    required FlutterSecureStorage secureStorage,
    required ClownPhotoStore photoStore,
    Future<void> Function()? releaseRestrictions,
    Future<void> Function()? cancelFocusNotifications,
  })  : _prefs = prefs,
        _secureStorage = secureStorage,
        _photoStore = photoStore,
        _releaseRestrictions = releaseRestrictions,
        _cancelFocusNotifications = cancelFocusNotifications;

  final SharedPreferences _prefs;
  final FlutterSecureStorage _secureStorage;
  final ClownPhotoStore _photoStore;

  /// Removes the app shields of the platform and the shield text.
  ///
  /// The native timer of a focus session lives only in memory. After the
  /// clear, no stored session tells the app to end the shields. Thus the
  /// clear must remove them.
  final Future<void> Function()? _releaseRestrictions;

  /// Cancels the "focus session complete" notification of the stored
  /// session. [clear] starts it before it removes the keys: its synchronous
  /// part must read the stored session (the session store reads
  /// SharedPreferences synchronously).
  final Future<void> Function()? _cancelFocusNotifications;

  /// Deletes each SharedPreferences key that is not a device setting, the
  /// Linear API key and the clown photos. Then it removes the app shields of
  /// a focus session.
  ///
  /// If [keepCrewOutbox] is true, the crew outbox keys (see
  /// [isCrewOutboxKey]) and the queued clown photos stay. Account deletion
  /// sets it to false: the server data is gone.
  ///
  /// The memory cache of SharedPreferences changes before the first await.
  /// Thus a read after the call starts does not see the old data.
  /// A failed step does not stop the other steps.
  Future<void> clear({bool keepCrewOutbox = true}) async {
    final cancel = _cancelFocusNotifications;
    final Future<void>? cancelling = cancel == null
        ? null
        : Future.sync(cancel).then<void>(
            (_) {},
            onError: (Object e) {
              debugPrint('Local data clear: focus notifications failed: $e');
            },
          );
    final keptPhotoIds = keepCrewOutbox ? _queuedPhotoIds() : <String>{};
    final removals = [
      for (final key in _prefs.getKeys().toList())
        if (!isDeviceSettingKey(key) &&
            !(keepCrewOutbox && isCrewOutboxKey(key)))
          _prefs.remove(key),
    ];
    await _guard('preferences', () => Future.wait(removals));
    final release = _releaseRestrictions;
    if (release != null) {
      await _guard('focus restrictions', () {
        return release().timeout(const Duration(seconds: 5));
      });
    }
    await _guard('linear key', () {
      return _secureStorage.delete(
        key: LinearIntegrationController.apiKeyStorageKey,
      );
    });
    await _guard('clown photos', () => _deletePhotosExcept(keptPhotoIds));
    if (cancelling != null) {
      await _guard('focus notifications', () => cancelling);
    }
  }

  /// The session ids in the queued photo lists of all users.
  Set<String> _queuedPhotoIds() {
    final ids = <String>{};
    for (final key in _prefs.getKeys()) {
      if (!key.startsWith('${CrewSessionService.pendingPhotosKey}.')) continue;
      try {
        final map = jsonDecode(_prefs.getString(key) ?? '');
        if (map is Map<String, Object?>) ids.addAll(map.keys);
      } catch (_) {
        // A bad entry keeps no photo.
      }
    }
    return ids;
  }

  /// Deletes the photo folder, but keeps the photos of [keep].
  Future<void> _deletePhotosExcept(Set<String> keep) async {
    final kept = <String, Uint8List>{};
    for (final id in keep) {
      final bytes = await _photoStore.pending(id);
      if (bytes != null) kept[id] = bytes;
    }
    await _photoStore.deleteAll();
    for (final e in kept.entries) {
      await _photoStore.savePending(e.key, e.value);
    }
  }

  static Future<void> _guard(String step, Future<void> Function() body) async {
    try {
      await body();
    } catch (e) {
      debugPrint('Local data clear: $step failed: $e');
    }
  }
}

/// Signs the user out and removes the data of the user from this device.
class SignOutService {
  SignOutService({
    required Future<void> Function() signOut,
    required bool Function() isSignedIn,
    required LocalUserDataCleaner cleaner,
    required void Function() resetUserState,
    Future<void> Function()? endFocusSession,
    Future<void> Function()? flushCrewOutbox,
    Future<void> Function()? unregisterDevice,
  })  : _signOut = signOut,
        _flushCrewOutbox = flushCrewOutbox,
        _unregisterDevice = unregisterDevice,
        _isSignedIn = isSignedIn,
        _cleaner = cleaner,
        _resetUserState = resetUserState,
        _endFocusSession = endFocusSession;

  final Future<void> Function() _signOut;
  final bool Function() _isSignedIn;
  final LocalUserDataCleaner _cleaner;
  final void Function() _resetUserState;

  /// Ends the active focus session of the user (if there is one).
  final Future<void> Function()? _endFocusSession;

  /// Sends the queued crew session ends while the user is still signed in.
  /// What fails stays queued (see [isCrewOutboxKey]).
  final Future<void> Function()? _flushCrewOutbox;

  /// Deletes the push token row of this device for the user, while the user
  /// is still signed in. Else the next user of this phone gets the pushes of
  /// this user.
  final Future<void> Function()? _unregisterDevice;

  /// Ends the focus session, signs out, then clears the local data and the
  /// user state.
  ///
  /// The focus session ends first, while the user is signed in. Thus the
  /// server and the crew get the end. An error or a timeout of this step
  /// does not stop the sign-out. The clear removes the shields again.
  ///
  /// The Supabase client removes the local session before it calls the
  /// server. Thus a server error can come after the local sign-out. If no
  /// session stays, this method clears the data and then throws the error.
  /// If a session stays, it keeps the data and throws.
  Future<void> signOut() async {
    final endFocus = _endFocusSession;
    if (endFocus != null) {
      await LocalUserDataCleaner._guard('focus session end', () {
        return endFocus().timeout(const Duration(seconds: 5));
      });
    }
    final flush = _flushCrewOutbox;
    if (flush != null) {
      await LocalUserDataCleaner._guard('crew outbox flush', () {
        return flush().timeout(const Duration(seconds: 5));
      });
    }
    final unregister = _unregisterDevice;
    if (unregister != null) {
      await LocalUserDataCleaner._guard('device token delete', () {
        return unregister().timeout(const Duration(seconds: 5));
      });
    }
    Object? error;
    StackTrace? stack;
    try {
      await _signOut();
    } catch (e, s) {
      error = e;
      stack = s;
    }
    if (error == null || !_isSignedIn()) await clearUserData();
    if (error != null) Error.throwWithStackTrace(error, stack!);
  }

  /// Clears the local data of the user and resets the user state in memory.
  /// It does not sign out. Account deletion uses it after its own sign-out,
  /// with [keepCrewOutbox] false.
  Future<void> clearUserData({bool keepCrewOutbox = true}) async {
    await _cleaner.clear(keepCrewOutbox: keepCrewOutbox);
    _resetUserState();
  }
}

/// Clears the local data when a different user signs in.
///
/// Sign-out clears the data. But a session can also end with no sign-out
/// (for example, the session expires), and then a different user can sign
/// in. This guard compares the new user id with the last user id.
class UserChangeGuard {
  UserChangeGuard({
    required SharedPreferences prefs,
    required LocalUserDataCleaner cleaner,
    required void Function() resetUserState,
  })  : _prefs = prefs,
        _cleaner = cleaner,
        _resetUserState = resetUserState;

  final SharedPreferences _prefs;
  final LocalUserDataCleaner _cleaner;
  final void Function() _resetUserState;

  /// Call this with the signed-in user id (null if signed out).
  ///
  /// If [userId] is not the last stored user id, it clears the data and
  /// resets the user state. Returns true if it cleared the data.
  /// The SharedPreferences part of the clear occurs before the first await.
  Future<bool> onUser(String? userId) async {
    if (userId == null) return false;
    final last = _prefs.getString(lastUserIdKey);
    if (last == userId) return false;
    if (last == null) {
      // The first sign-in on this device, or the first start after sign-out
      // (sign-out removes the key). The data on the device is not from a
      // different user, or sign-out cleared it.
      //
      // An app update is the exception. The old app kept reflections in
      // keys with no user id, and it did not clear them at sign-out. The
      // owner of these notes is not known, and the reflection store sends
      // its cache to the server. Thus delete them, before the first await.
      _removeLegacyUserKeys();
      await _prefs.setString(lastUserIdKey, userId);
      return false;
    }
    // The clear also removes the last user id. Thus write it after the clear.
    await _cleaner.clear();
    await _prefs.setString(lastUserIdKey, userId);
    _resetUserState();
    return true;
  }

  /// Removes the keys of the old app that have user data and no user id.
  void _removeLegacyUserKeys() {
    for (final key in _prefs.getKeys().toList()) {
      if (ReflectionStore.isLegacyKey(key)) _prefs.remove(key);
    }
  }
}

/// The providers that stay alive when the user changes.
///
/// These providers keep services, platform links and settings of the app,
/// not data of a user. Bootstrap reads some of them only one time, so a
/// reset would stop them.
final Set<ProviderOrFamily> _keepOnUserChange = {
  envProvider,
  supabaseProvider,
  sharedPreferencesProvider,
  authStateProvider,
  socialUserIdProvider,
  routerProvider,
  themeControllerProvider,
  tasksSchemaProvider,
  notificationServiceProvider,
  pendingNotificationRouteProvider,
  deepLinkHandlerProvider,
  pendingDeepLinkRouteProvider,
  pushNotificationServiceProvider,
  pendingRemoteFocusCommandIdProvider,
  remoteFocusCommandHandlerProvider,
  restrictionEngineProvider,
  clownPhotoStoreProvider,
  linearSecureStorageProvider,
  localUserDataCleanerProvider,
  signOutServiceProvider,
  userChangeGuardProvider,
};

/// Resets each provider in [container] that is not in the keep list.
///
/// This is a deny list of services, not a list of user data. Thus a new
/// provider of user data is reset with no change here. A provider that a
/// widget watches builds again at once. Other providers build again at the
/// next read.
///
/// [container] must have [liveProviderTracker] in its observers, or nothing
/// is reset.
void resetUserProviders(ProviderContainer container) {
  for (final provider in liveProviderTracker.providersOf(container)) {
    if (_keepOnUserChange.contains(provider)) continue;
    final family = provider.from;
    if (family != null && _keepOnUserChange.contains(family)) continue;
    container.invalidate(provider);
  }
}

/// Tracks the providers that are alive in each container.
///
/// Riverpod 3 no longer lists the providers of a container in its public
/// API, so [resetUserProviders] reads them from here. Add it to the observers
/// of each container that [resetUserProviders] resets.
final class LiveProviderTracker extends ProviderObserver {
  final _live = Expando<Set<ProviderBase<Object?>>>();

  /// The providers alive in [container], as a copy.
  List<ProviderBase<Object?>> providersOf(ProviderContainer container) =>
      _live[container]?.toList() ?? const [];

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    (_live[context.container] ??= {}).add(context.provider);
  }

  @override
  void didDisposeProvider(ProviderObserverContext context) {
    _live[context.container]?.remove(context.provider);
  }
}

/// The tracker of the app's containers.
final liveProviderTracker = LiveProviderTracker();

final localUserDataCleanerProvider = Provider<LocalUserDataCleaner>((ref) {
  final engine = ref.watch(restrictionEngineProvider);
  return LocalUserDataCleaner(
    prefs: ref.watch(sharedPreferencesProvider),
    secureStorage: ref.watch(linearSecureStorageProvider),
    photoStore: ref.watch(clownPhotoStoreProvider),
    releaseRestrictions: () => releaseFocusRestrictions(engine),
    cancelFocusNotifications: () async {
      // The memory state first, then the store (read before the clear).
      final known = ref.read(activeFocusSessionProvider).value?.id;
      final stored =
          ref.read(focusSessionRepositoryProvider).getActiveSession();
      final notifications = ref.read(notificationServiceProvider);
      final ids = {
        if (known != null) known,
        (await stored)?.id,
      }.whereType<String>();
      for (final id in ids) {
        await notifications.cancel(notificationIdForFocusSession(id));
      }
    },
  );
});

/// Removes the app shields and clears the shield text in the App Group.
///
/// This does not need the stored session. Each step is best-effort.
Future<void> releaseFocusRestrictions(RestrictionEngine engine) async {
  try {
    await engine.endSession();
  } catch (e) {
    debugPrint('Release restrictions: end failed: $e');
  }
  try {
    await engine.syncShieldConfig(
      topTaskTitle: null,
      sessionEndsAt: null,
      isSessionActive: false,
    );
  } catch (e) {
    debugPrint('Release restrictions: shield config failed: $e');
  }
}

/// The sign-out service. Returns null in demo mode or if Supabase is not
/// initialized.
final signOutServiceProvider = Provider<SignOutService?>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);
  if (env.demoMode || !supabase.isInitialized) return null;
  final client = Supabase.instance.client;
  final container = ref.container;
  return SignOutService(
    signOut: () => client.auth.signOut(),
    isSignedIn: () => client.auth.currentSession != null,
    cleaner: ref.watch(localUserDataCleanerProvider),
    resetUserState: () => resetUserProviders(container),
    endFocusSession: () => endActiveFocusSession(container),
    flushCrewOutbox: () =>
        container.read(crewSessionServiceProvider).flushPendingEnds(),
    unregisterDevice: () =>
        container.read(pushNotificationServiceProvider).unregisterDeviceToken(),
  );
});

/// Ends the active focus session through its controller, if there is one.
///
/// The controller cancels the end notification and tells the server and the
/// crew. With no stored session, it does nothing (the clear removes the
/// shields).
Future<void> endActiveFocusSession(ProviderContainer container) async {
  final active = await container.read(activeFocusSessionProvider.future);
  if (active == null) return;
  final controller = container.read(activeFocusSessionProvider.notifier);
  await controller.endSession(reason: FocusSessionEndReason.userEarlyExit);
  // Wait for the crew end call while the token is still valid. Offline, the
  // service queues it; a slow network gets a few seconds.
  final crewEnd = controller.lastCrewEnd;
  if (crewEnd != null) {
    try {
      await crewEnd.timeout(const Duration(seconds: 4));
    } catch (_) {
      // Sign-out goes on.
    }
  }
}

final userChangeGuardProvider = Provider<UserChangeGuard>((ref) {
  final container = ref.container;
  return UserChangeGuard(
    prefs: ref.watch(sharedPreferencesProvider),
    cleaner: ref.watch(localUserDataCleanerProvider),
    resetUserState: () => resetUserProviders(container),
  );
});
