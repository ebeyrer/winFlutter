import 'package:flutter/foundation.dart';

/// Where the user turns notifications back on, for "Turn them on ...".
///
/// Each phrase fits after "turn them on": "in the iOS Settings app".
String get notificationSettingsPlace {
  if (kIsWeb) return 'in your browser’s site settings';
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 'in the iOS Settings app',
    TargetPlatform.android => 'in your phone’s Settings app',
    TargetPlatform.macOS => 'in System Settings',
    _ => 'in your system settings',
  };
}
