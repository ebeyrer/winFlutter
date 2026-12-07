import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/social/contacts_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_contacts'),
            (call) async {
      calls.add(call.method);
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_contacts'), null);
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.windows,
  ]) {
    test('read_emails_off_ios_returns_null_and_does_not_touch_the_plugin '
        '(${platform.name})', () async {
      debugDefaultTargetPlatformOverride = platform;

      expect(await const FlutterContactsReader().readEmails(), isNull);
      expect(calls, isEmpty);
    });
  }
}
