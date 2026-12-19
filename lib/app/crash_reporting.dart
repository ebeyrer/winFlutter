import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

bool reportingEnabled(String dsn, {required bool release}) =>
    release && dsn.trim().isNotEmpty;

Future<void> runWithCrashReporting(String dsn, AsyncCallback start) async {
  if (!reportingEnabled(dsn, release: kReleaseMode)) {
    return start();
  }

  // The binding already exists for asset loading. Keep runApp in its zone.
  // On mobile SentryFlutter installs FlutterError and PlatformDispatcher hooks.
  var started = false;
  try {
    final info = await PackageInfo.fromPlatform();
    await SentryFlutter.init(
      (options) {
        options
          ..dsn = dsn
          ..environment = 'production'
          ..release = 'com.wintheyear.app@${info.version}+${info.buildNumber}'
          ..sendDefaultPii = false
          ..attachScreenshot = false
          ..attachViewHierarchy = false
          ..tracesSampleRate = 0
          ..enableAutoSessionTracking = false
          ..enableAutoNativeBreadcrumbs = false
          ..enableAutoPerformanceTracing = false
          ..enableFramesTracking = false
          ..enableAppHangTracking = false
          ..anrEnabled = false
          ..replay.sessionSampleRate = 0
          ..replay.onErrorSampleRate = 0
          ..maxBreadcrumbs = 0
          ..beforeSend = sanitizeCrash;
      },
      appRunner: () async {
        started = true;
        await start();
      },
    );
  } catch (_) {
    if (started) rethrow;
    // Invalid optional configuration must not block bootstrap.
    await start();
  }
}

// Allow only diagnostic fields. Exception messages can include database
// values, URLs or entire input strings, even when default PII is disabled.
SentryEvent sanitizeCrash(SentryEvent event, Hint hint) {
  hint.attachments.clear();
  hint.screenshot = null;
  hint.viewHierarchy = null;
  hint.response = null;
  return SentryEvent(
    eventId: event.eventId,
    timestamp: event.timestamp,
    platform: event.platform,
    release: event.release,
    environment: event.environment,
    level: event.level,
    sdk: event.sdk,
    debugMeta: event.debugMeta,
    exceptions: event.exceptions
        ?.map(
          (error) => SentryException(
            type: error.type,
            value: null,
            stackTrace: error.stackTrace,
          ),
        )
        .toList(),
  );
}
