import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the permission declarations that ship in release builds.
///
/// The debug and profile Android manifests add INTERNET for the Flutter
/// tool, so a missing INTERNET in the main manifest only shows up in a
/// release build. iOS stops the app if it uses a protected API with no
/// usage string. See docs/production-readiness.md.
void main() {
  group('Android main manifest', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

    bool declares(String permission) =>
        manifest.contains('android:name="android.permission.$permission"');

    test('declares INTERNET (Supabase needs it in release builds)', () {
      expect(declares('INTERNET'), isTrue);
    });

    test('declares the permissions of the features that ship', () {
      expect(declares('RECORD_AUDIO'), isTrue, reason: 'voice add');
      expect(declares('CAMERA'), isTrue, reason: 'clown photo');
    });

    test('declares no permission the app does not use', () {
      // No Dart or Kotlin code reads NFC. An unused permission must still be
      // explained in the Play Console, so keep it out.
      expect(declares('NFC'), isFalse);
    });
  });

  group('iOS Info.plist', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();

    for (final key in const [
      'NSCameraUsageDescription',
      'NSContactsUsageDescription',
      'NSMicrophoneUsageDescription',
      'NSSpeechRecognitionUsageDescription',
      'NSFamilyControlsUsageDescription',
    ]) {
      test('has a non-empty $key', () {
        final match =
            RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(
          plist,
        );
        expect(match, isNotNull, reason: '$key is missing');
        expect(match!.group(1)!.trim(), isNotEmpty);
      });
    }

    test('declares that it uses no non-exempt encryption', () {
      expect(
        RegExp(r'<key>ITSAppUsesNonExemptEncryption</key>\s*<false/>')
            .hasMatch(plist),
        isTrue,
      );
    });
  });
}
