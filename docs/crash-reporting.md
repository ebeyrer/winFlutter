# Crash reporting

Only release builds with a nonempty SENTRY_DSN initialize Sentry. TestFlight and App Store builds both use production. Group releases by com.wintheyear.app@version+build using the installed package metadata.

Dart reports retain exception types, stack frames, symbols, timestamps, severity, SDK and release metadata. The filter drops exception values, request data, breadcrumbs, user details, attachments and custom context. We do not set a Supabase identifier. Native crash handlers can report device and OS information, binary images and native exception reasons independently of the Dart filter. Keep personal data out of native exceptions. Disable IP storage in Sentry and inspect both native and Dart events with synthetic data before distribution.

## Privacy policy insertion

> We use Sentry to collect crash reports and diagnostic information, such as stack traces, app version, operating system and device model, to identify and fix problems in Win the Year. We do not link these reports to your account or use them for tracking or advertising. We do not send your profile, tasks, notes, reflections, friends’ names or photos as part of crash reporting.

In App Store Connect, under App Privacy → Diagnostics, select both Crash Data and Other Diagnostic Data. For each choose App Functionality, no linkage to identity and no tracking. Publish the policy and label updates before distributing an enabled build.

## Setup

1. Create a free Sentry account and a Flutter project. Copy its client DSN into ~/code/winFlutter-release.env as `SENTRY_DSN=<client DSN>`. Keep the file outside Git. Use the usual tools/release.sh flow. Omit the key to disable reporting and leave assets/env free of reporting configuration.
2. In an internal release, trigger a synthetic Flutter error and uncaught async error. Test a native crash without the debugger and relaunch to flush it. Check the release, stack frames and raw event fields. Remove test triggers before shipping.
3. Optionally add sentry_dart_plugin as a dev dependency. Configure SENTRY_ORG and SENTRY_PROJECT and inject SENTRY_AUTH_TOKEN from a secret manager into the upload process only. Never put it in the release env file or Dart defines. Preserve the archive dSYMs and any --split-debug-info output. Enable upload_debug_symbols for dSYMs and Dart symbols, set the plugin symbols path to the build output and run `dart run sentry_dart_plugin` after building. Verify matching debug IDs in Sentry before deleting artifacts.

## Apple submission

[Sentry Cocoa 9.37.1’s manifest](https://github.com/getsentry/sentry-cocoa/blob/9.37.1/Sources/Resources/PrivacyInfo.xcprivacy) declares UserDefaults (CA92.1), system boot time (35F9.1) and file timestamps (C617.1). These reasons belong to the SDK. Its manifest also declares Performance Data for optional capabilities. Tracing, frame tracking and hang reporting are disabled here. Review the archive’s combined privacy report against actual collection before submission.
