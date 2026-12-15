import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;

import '../../app/auth.dart';
import '../../app/supabase.dart';
import '../../data/social/social_providers.dart';
import '../deep_link/deep_link_handler.dart';
import 'notification_action_router.dart';

/// The most recent remote focus command id delivered via silent push.
///
/// Set by [PushNotificationService] when iOS receives a silent push payload
/// containing `remote_focus_command_id`.
final pendingRemoteFocusCommandIdProvider =
    StateProvider<String?>((ref) => null);

/// The push permission state of this device (docs/CREW_V2_SPEC.md R2).
enum NotificationAuthStatus {
  notDetermined('notDetermined'),
  denied('denied'),
  authorized('authorized'),
  provisional('provisional'),
  ephemeral('ephemeral'),

  /// Not iOS, no native plugin, or an unknown answer. The app never asks.
  unsupported('unsupported');

  const NotificationAuthStatus(this.wire);

  final String wire;

  /// True if the app can show alerts.
  bool get canAlert =>
      this == authorized || this == provisional || this == ephemeral;

  static NotificationAuthStatus fromWire(String? value) {
    for (final s in values) {
      if (s.wire == value) return s;
    }
    return unsupported;
  }
}

/// The push permission state. AutoDispose: a screen that shows it reads it
/// fresh; call `ref.invalidate` after the app resumes.
final notificationAuthStatusProvider =
    FutureProvider.autoDispose<NotificationAuthStatus>((ref) {
  return ref.watch(pushNotificationServiceProvider).getAuthorizationStatus();
});

final pushNotificationServiceProvider = Provider<PushNotificationService>((ref) {
  return PushNotificationService(ref);
});

class PushNotificationService {
  PushNotificationService(this._ref);

  final Ref _ref;

  static const MethodChannel _channel =
      MethodChannel('win_flutter/push_notifications');

  bool _initialized = false;
  ProviderSubscription<AsyncValue<AuthState>>? _authSub;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    // Only supported on iOS (APNs). Other platforms should no-op.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }

    _channel.setMethodCallHandler(_handleMethodCall);

    // Always register for remote notifications on iOS (no user prompt required
    // for silent pushes; permissions are only needed for alert/badge/sound).
    await _safeInvoke<void>('register');

    // If a token already exists, sync it now.
    final token = await _safeInvoke<String>('getToken');
    if (token != null && token.trim().isNotEmpty) {
      await _upsertDeviceToken(token.trim());
    }

    // If a pending command was stored before Flutter booted, surface it.
    final pendingId = await _safeInvoke<String>('getPendingRemoteFocusCommandId');
    if (pendingId != null && pendingId.trim().isNotEmpty) {
      _ref.read(pendingRemoteFocusCommandIdProvider.notifier).state =
          pendingId.trim();
    }

    // If the user tapped a push before Flutter booted, open its route now.
    _openRoute(await _safeInvoke<String>('getPendingNotificationRoute'));

    // Lock screen actions that arrived while Flutter did not run (R10).
    unawaited(drainPendingNotificationActions());

    // Re-sync token on auth changes (e.g., user signs in later).
    _authSub ??= _ref.listen<AsyncValue<AuthState>>(authStateProvider,
        (previous, next) {
      final auth = next.value;
      if (auth == null || !auth.isSignedIn || auth.isDemo) return;
      unawaited(drainPendingNotificationActions());
      unawaited(() async {
        final t = await _safeInvoke<String>('getToken');
        if (t != null && t.trim().isNotEmpty) {
          await _upsertDeviceToken(t.trim());
        }
      }());
    });
    _ref.onDispose(() {
      _authSub?.close();
      _authSub = null;
      _callStates.close();
    });
  }

  // ---------------------------------------------------------------------------
  // Crew v2: lock screen actions (R10) and the call observer (R16)
  // ---------------------------------------------------------------------------

  late final NotificationActionRouter _actionRouter = NotificationActionRouter(
    () => _ref.read(socialRepositoryProvider),
    onRequestClosed: _showRequestClosedNotice,
  );

  /// The copy when a lock screen answer to an exit request came too late.
  static const String requestClosedNoticeText =
      'That exit request is already over. Your answer was not sent.';

  /// Tells the user that a lock screen answer did not go out. The native
  /// side posts a local notification that replaces the request (same id as
  /// its apns-collapse-id), so a stale request is never answered silently.
  Future<void> _showRequestClosedNotice(String requestId) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    await _safeInvoke<void>('showRequestClosedNotice', {
      'request_id': requestId,
      'body': requestClosedNoticeText,
    });
  }

  final StreamController<bool> _callStates = StreamController.broadcast();
  bool _draining = false;

  /// True when a phone call becomes active, false when it ends (iOS only).
  Stream<bool> get callStateChanges => _callStates.stream;

  /// Starts the native call observer. Returns true if a call is active now.
  Future<bool> startCallObserver() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    return (await _safeInvoke<bool>('startCallObserver')) ?? false;
  }

  Future<void> stopCallObserver() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    await _safeInvoke<void>('stopCallObserver');
  }

  /// Sends the queued lock screen actions, then removes the ones that are
  /// done from the native queue. The others stay for the next try.
  Future<void> drainPendingNotificationActions() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    if (_draining) return;
    _draining = true;
    try {
      final raw =
          await _safeInvoke<List<Object?>>('getPendingNotificationActions');
      if (raw == null || raw.isEmpty) return;
      final actions =
          raw.map(NotificationAction.fromMap).whereType<NotificationAction>();
      final done = await _actionRouter.handleAll(actions);
      if (done.isEmpty) return;
      await _safeInvoke<void>(
        'clearPendingNotificationActions',
        {'uids': done},
      );
    } finally {
      _draining = false;
    }
  }

  Future<void> clearPendingRemoteFocusCommandId() async {
    _ref.read(pendingRemoteFocusCommandIdProvider.notifier).state = null;
    await _safeInvoke<void>('clearPendingRemoteFocusCommandId');
  }

  /// Asks the user for permission to show alerts and sounds (iOS only).
  ///
  /// Returns true if the user allows it. Returns false on other platforms,
  /// if the native plugin is missing, or on any error. It never throws.
  Future<bool> requestAlertPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    return (await _safeInvoke<bool>('requestAlertPermission')) ?? false;
  }

  /// Returns the push permission state (iOS only). It never throws.
  Future<NotificationAuthStatus> getAuthorizationStatus() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return NotificationAuthStatus.unsupported;
    }
    return NotificationAuthStatus.fromWire(
      await _safeInvoke<String>('getAuthorizationStatus'),
    );
  }

  /// Opens the notification settings of this app (iOS only).
  /// Returns true if iOS opened them. It never throws.
  Future<bool> openNotificationSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    return (await _safeInvoke<bool>('openNotificationSettings')) ?? false;
  }

  /// The APNs environment of this build: `development` or `production` (R1).
  /// Returns null on other platforms or if the native plugin is missing.
  Future<String?> getApnsEnvironment() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    final env = await _safeInvoke<String>('getApnsEnvironment');
    return env == 'development' || env == 'production' ? env : null;
  }

  /// Opens the route of a tapped push. It ignores a route that is not valid.
  /// A valid route is a string that starts with "/".
  void _openRoute(String? route) {
    final value = route?.trim();
    if (value == null || !value.startsWith('/')) return;
    _ref.read(pendingDeepLinkRouteProvider.notifier).state = value;
  }

  Future<T?> _safeInvoke<T>(String method, [Object? args]) async {
    try {
      final res = await _channel.invokeMethod<T>(method, args);
      return res;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'onToken':
        final token = (call.arguments as Map?)?['token'] as String?;
        if (token != null && token.trim().isNotEmpty) {
          await _upsertDeviceToken(token.trim());
        }
        return null;

      case 'onRemoteFocusCommand':
        final id = (call.arguments as Map?)?['commandId'] as String?;
        if (id != null && id.trim().isNotEmpty) {
          _ref.read(pendingRemoteFocusCommandIdProvider.notifier).state =
              id.trim();
        }
        return null;

      case 'onNotificationTap':
        final route = (call.arguments as Map?)?['route'];
        _openRoute(route is String ? route : null);
        return null;

      case 'onNotificationAction':
        // Native removes the action from its queue only on true.
        final action = NotificationAction.fromMap(call.arguments);
        if (action == null) return true;
        return _actionRouter.handle(action);

      case 'onCallStateChanged':
        final active = (call.arguments as Map?)?['active'];
        if (active is bool && !_callStates.isClosed) _callStates.add(active);
        return null;
    }
    return null;
  }

  /// Deletes the row of this device for the signed-in user (sign-out).
  ///
  /// Call it before the auth session goes away (RLS: own rows only). Then the
  /// next user of this phone does not get the pushes of this user. It never
  /// throws.
  Future<void> unregisterDeviceToken() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    final supabaseState = _ref.read(supabaseProvider);
    if (!supabaseState.isInitialized) return;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    final token = (await _safeInvoke<String>('getToken'))?.trim();
    if (uid == null || token == null || token.isEmpty) return;
    try {
      await Supabase.instance.client
          .from('user_devices')
          .delete()
          .eq('user_id', uid)
          .eq('push_token', token);
    } catch (_) {
      // Best effort. The server also drops a token that APNs rejects.
    }
  }

  Future<void> _upsertDeviceToken(String token) async {
    // Only when Supabase is configured + user is signed in.
    final supabaseState = _ref.read(supabaseProvider);
    final auth = _ref.read(authStateProvider).value;
    if (!supabaseState.isInitialized) return;
    if (auth == null || !auth.isSignedIn || auth.isDemo) return;

    final now = DateTime.now().toUtc().toIso8601String();
    final apnsEnvironment = await getApnsEnvironment();
    final data = <String, Object?>{
      'user_id': Supabase.instance.client.auth.currentUser?.id,
      'platform': 'ios',
      'push_provider': 'apns',
      'push_token': token,
      'last_seen_at': now,
      'updated_at': now,
      // R1: the push sends to the APNs host of this environment.
      if (apnsEnvironment != null) 'apns_environment': apnsEnvironment,
    };

    // If auth.currentUser is unexpectedly null, bail.
    if ((data['user_id'] as String?)?.isNotEmpty != true) return;

    try {
      await Supabase.instance.client.from('user_devices').upsert(
            data,
            onConflict: 'user_id,push_provider,push_token',
          );
    } catch (_) {
      // Best-effort: do not disrupt app startup.
    }
  }
}

