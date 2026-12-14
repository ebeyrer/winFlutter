import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_link_notice.dart';
import 'env.dart';
import 'supabase.dart';
import '../platform/notifications/notification_service.dart';
import '../platform/deep_link/deep_link_handler.dart';
import '../platform/push/push_notification_service.dart';
import '../features/focus/remote_focus_command_handler.dart';
import '../features/social/mac_crew_alerts.dart';
import '../features/social/crew_session_service.dart';
import '../features/focus/crew_call_pause.dart';
import '../data/tasks/tasks_providers.dart';
import '../data/tasks/tasks_schema.dart';
import '../data/tasks/tasks_schema_detector.dart';
import '../features/onboarding/onboarding_store.dart';
import '../features/score/timezone_sync.dart';
import '../data/social/social_providers.dart';
import '../features/account/sign_out_service.dart';

/// App startup initialization (env loading happens before this in `main()`).
///
/// Startup must never stop the first frame. No step here waits for the
/// network, and each step catches its own errors.
Future<void> bootstrap(ProviderContainer container) async {
  // Read env and initialize services eagerly so routing/auth has what it needs.
  final env = container.read(envProvider);
  // Read the launch URL before the SDK consumes an auth code in it.
  final launchUri = kIsWeb ? Uri.base : null;
  await _guard('supabase init', () {
    return container.read(supabaseProvider.notifier).initIfConfigured(env);
  });

  // An email link opened in another browser confirms the account, but the
  // code exchange fails there (no PKCE verifier), so no session starts. Tell
  // the user, and open sign-in.
  if (launchUri != null && container.read(supabaseProvider).isInitialized) {
    await _guard('auth link notice', () async {
      final notice = authLinkNoticeFromUri(
        launchUri,
        hasSession: container.read(supabaseProvider).client!.auth
                .currentSession !=
            null,
      );
      if (notice != null) {
        container.read(authLinkNoticeProvider.notifier).state = notice;
      }
    });
  }

  // The shipped database has every task column. Use the full schema at once,
  // so a cold start sends no schema queries. Debug builds still probe the
  // database in the background, to find a local database that is behind.
  final supabase = container.read(supabaseProvider);
  if (supabase.isInitialized) {
    container.read(tasksSchemaProvider.notifier).state = TasksSchema.full;
    if (kDebugMode) {
      unawaited(_guard('schema probe', () async {
        final schema = await TasksSchemaDetector.detect(supabase.client!)
            .timeout(const Duration(seconds: 5));
        container.read(tasksSchemaProvider.notifier).state = schema;
      }));
    }
  }

  // If a different user signed in since the last start, clear the data of
  // the last user before any screen reads it.
  if (supabase.isInitialized) {
    await _guard('user change check', () {
      final userId = supabase.client!.auth.currentUser?.id;
      return container.read(userChangeGuardProvider).onUser(userId);
    });
  }

  // Each later change of user: clear the data of a different user, and reset
  // the in-memory state of the last user. The SharedPreferences clear starts
  // in this callback, before the screens of the new user read the data.
  container.listen<String?>(socialUserIdProvider, (previous, next) {
    if (previous == next) return;
    unawaited(_guard('user change', () async {
      final cleared = await container.read(userChangeGuardProvider).onUser(next);
      if (!cleared && previous != null) resetUserProviders(container);
    }));
  });

  // Initialize local notifications early so "tapped notification -> deep link"
  // works even when the app is cold-started.
  final notificationService = container.read(notificationServiceProvider);
  await _guard('notifications init', () {
    return notificationService.init(
      onDeepLink: (route) {
        container.read(pendingNotificationRouteProvider.notifier).state = route;
      },
    );
  });

  // Keep the daily reminder scheduled. This never prompts: the onboarding
  // asks for permission when the user picks a reminder time.
  final onboarding = container.read(onboardingStoreProvider);
  if (onboarding.reminderEnabled) {
    final time = onboarding.reminderTime;
    unawaited(_guard('daily reminder', () {
      return notificationService.scheduleDailyReminder(
        hour: time.hour,
        minute: time.minute,
      );
    }));
  }

  // Initialize deep link handler for wintheyear:// URL scheme (iOS shield).
  await _guard('deep links', () async {
    container.read(deepLinkHandlerProvider);
  });

  // Initialize APNs bridge (iOS) so remote focus commands can wake the device.
  await _guard('push init', () {
    return container.read(pushNotificationServiceProvider).init();
  });

  // Start listening for remote focus commands (iOS).
  container.read(remoteFocusCommandHandlerProvider);

  // Mac: show crew events as notifications (crew pushes reach only the
  // iPhone). It follows the signed-in user and rebuilds after a change.
  container.listen<MacCrewAlerts?>(
    macCrewAlertsProvider,
    (_, __) {},
    fireImmediately: true,
  );

  // Crew v2 R16: pause a crew session while a phone call is active (iOS).
  container.read(crewCallWatcherProvider).start();

  // Crew sessions: send queued ends and resume the heartbeat (non-blocking).
  unawaited(container.read(crewSessionServiceProvider).onAppStarted());

  // A crew end that was queued before a sign-out stays on the device (keyed
  // by user id). Send it when that user signs in again.
  container.listen<String?>(socialUserIdProvider, (previous, next) {
    if (next == null || next == previous) return;
    unawaited(container.read(crewSessionServiceProvider).flushPendingEnds());
  });

  // Day results: the server needs the time zone of the user. Send it at
  // each sign-in and on each resume (the user can travel).
  container.listen<String?>(
    socialUserIdProvider,
    (previous, next) {
      if (next != null) unawaited(container.read(timezoneSyncProvider).sync());
    },
    fireImmediately: true,
  );

  // The binding keeps this listener for the life of the app.
  AppLifecycleListener(
    onResume: () {
      unawaited(container.read(crewSessionServiceProvider).onAppResumed());
      unawaited(container.read(timezoneSyncProvider).sync());
    },
  );
}

/// Runs one startup step. A failure is logged and does not stop startup.
Future<void> _guard(String step, Future<void> Function() body) async {
  try {
    await body();
  } catch (error, stack) {
    debugPrint('bootstrap: $step failed: $error');
    if (kDebugMode) debugPrintStack(stackTrace: stack);
  }
}
