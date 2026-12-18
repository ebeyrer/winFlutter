import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Stores a pending in-app route that should be navigated to.
///
/// This is written by [NotificationService] when a notification is tapped and
/// consumed by the root app widget (which has access to the [GoRouter]).
final pendingNotificationRouteProvider = StateProvider<String?>((ref) => null);

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService();
});

int notificationIdForFocusSession(String sessionId) {
  final bytes = sha256.convert(utf8.encode(sessionId)).bytes;
  final raw =
      (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  // Ensure a positive 31-bit id to keep things simple across platforms.
  return raw & 0x7fffffff;
}

/// Notification ID used for the daily planning reminder.
/// Kept separate from focus session IDs so we can cancel/reschedule it.
const int morningPromptNotificationId = 1;

class NotificationService {
  NotificationService();

  static const String _channelId = 'focus_session';
  static const String _channelName = 'Focus sessions';
  static const String _channelDescription =
      'Notifications when a Focus session completes.';

  static const String _morningChannelId = 'morning_reminder';
  static const String _morningChannelName = 'Morning reminder';
  static const String _morningChannelDescription =
      'Daily prompt to open the app.';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  Future<void> init({required void Function(String route) onDeepLink}) async {
    if (_initialized) return;
    _initialized = true;

    // Time zone init for exact scheduling. Best-effort: if it fails we still
    // allow immediate notifications and skip scheduling.
    try {
      tzdata.initializeTimeZones();
      final tzName = (await FlutterTimezone.getLocalTimezone()).identifier;
      tz.setLocalLocation(tz.getLocation(tzName));
    } catch (_) {
      // Ignore; scheduling will be best-effort.
    }

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _plugin.initialize(
      settings: const InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
        macOS: darwinInit,
      ),
      onDidReceiveNotificationResponse: (response) {
        final route = _routeFromPayload(response.payload);
        if (route != null) onDeepLink(route);
      },
    );

    // Android channels.
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      await android.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDescription,
          importance: Importance.high,
        ),
      );
      await android.createNotificationChannel(
        const AndroidNotificationChannel(
          _morningChannelId,
          _morningChannelName,
          description: _morningChannelDescription,
          importance: Importance.high,
        ),
      );
    }

    // If the app was launched from a notification tap, surface it as a deep link.
    final details = await _plugin.getNotificationAppLaunchDetails();
    final launchedPayload = details?.notificationResponse?.payload;
    final route = _routeFromPayload(launchedPayload);
    if (route != null) onDeepLink(route);
  }

  Future<bool> _ensurePermissions() async {
    // Web: no local notifications.
    if (kIsWeb) return false;

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final granted =
          await ios?.requestPermissions(alert: true, badge: true, sound: false);
      return granted ?? false;
    }

    if (defaultTargetPlatform == TargetPlatform.macOS) {
      final macos = _plugin.resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin>();
      final granted = await macos?.requestPermissions(
        alert: true,
        badge: true,
        sound: false,
      );
      return granted ?? false;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      // On Android < 13 this typically resolves to true/no-op.
      final granted = await android?.requestNotificationsPermission();
      return granted ?? true;
    }

    return true;
  }

  Future<void> scheduleFocusSessionComplete({
    required int notificationId,
    required DateTime endsAt,
    required String title,
    required String body,
    required String route,
  }) async {
    final ok = await _ensurePermissions();
    if (!ok) return;

    // If TZ init failed we can't reliably schedule; skip rather than scheduling
    // at an incorrect time zone.
    tz.TZDateTime? when;
    try {
      when = tz.TZDateTime.from(endsAt, tz.local);
    } catch (_) {
      when = null;
    }
    if (when == null) return;

    final now = tz.TZDateTime.now(tz.local);
    if (!when.isAfter(now)) return;

    await _plugin.zonedSchedule(
      id: notificationId,
      title: title,
      body: body,
      scheduledDate: when,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
            playSound: false,
        ),
          iOS: DarwinNotificationDetails(presentSound: false),
          macOS: DarwinNotificationDetails(presentSound: false),
      ),
      payload: route,
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );
  }

  Future<void> cancel(int notificationId) async {
    await _plugin.cancel(id: notificationId);
  }

  /// Asks the OS for permission to show notifications.
  ///
  /// Call this only from a screen that explains why the app needs it.
  Future<bool> requestPermission() => _ensurePermissions();

  /// Returns true if the OS already lets the app show alerts.
  ///
  /// This never shows a system prompt.
  Future<bool> isPermitted() async {
    if (kIsWeb) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        final options = await ios?.checkPermissions();
        return options?.isEnabled ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        final macos = _plugin.resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin>();
        final options = await macos?.checkPermissions();
        return options?.isEnabled ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return await android?.areNotificationsEnabled() ?? false;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  Future<Iterable<int>> pendingReminderIds() async =>
      (await _plugin.pendingNotificationRequests())
          .map((request) => request.id)
          .where((id) => id >= 5900 && id < 5921);

  Future<void> scheduleReminder({
    required int id,
    required DateTime at,
    required String title,
    required String body,
  }) async {
    if (!at.isAfter(DateTime.now())) return;
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('day_reminders', 'Reminders',
            importance: Importance.high, priority: Priority.high),
        iOS: DarwinNotificationDetails(),
        macOS: DarwinNotificationDetails(),
      ),
      payload: '/today',
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  /// Schedules the daily planning reminder at [hour]:[minute] local time.
  ///
  /// The reminder repeats every day. This never shows a system prompt: if the
  /// app has no permission, the call does nothing and returns false.
  Future<bool> scheduleDailyReminder({
    required int hour,
    required int minute,
  }) async {
    if (!await isPermitted()) return false;

    final tz.TZDateTime when;
    try {
      when = nextDailyTime(tz.TZDateTime.now(tz.local), hour, minute);
    } catch (_) {
      return false;
    }

    await _plugin.cancel(id: morningPromptNotificationId);
    await _plugin.zonedSchedule(
      id: morningPromptNotificationId,
      title: 'Plan today',
      body: 'Pick the Must-Wins that decide your day.',
      scheduledDate: when,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _morningChannelId,
          _morningChannelName,
          channelDescription: _morningChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(presentSound: true),
        macOS: DarwinNotificationDetails(presentSound: true),
      ),
      payload: '/today',
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
    return true;
  }

  /// Cancels the daily planning reminder.
  Future<void> cancelDailyReminder() =>
      _plugin.cancel(id: morningPromptNotificationId);

  /// Returns the next time after [now] that has the clock time [hour]:[minute].
  ///
  /// The calculation uses calendar days, so it stays correct across a
  /// daylight saving change.
  @visibleForTesting
  static tz.TZDateTime nextDailyTime(tz.TZDateTime now, int hour, int minute) {
    var when = tz.TZDateTime(
      now.location,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (!when.isAfter(now)) {
      when = tz.TZDateTime(
        now.location,
        now.year,
        now.month,
        now.day + 1,
        hour,
        minute,
      );
    }
    return when;
  }

  static String? _routeFromPayload(String? payload) {
    if (payload == null || payload.trim().isEmpty) return null;
    final uri = Uri.tryParse(payload.trim());
    if (uri == null) return null;
    // Keep this intentionally strict: only allow app-internal relative paths.
    if (!uri.toString().startsWith('/')) return null;
    if (uri.hasScheme || uri.hasAuthority) return null;
    return uri.toString();
  }
}

