import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/features/account/sign_out_service.dart';
import 'package:win_flutter/features/social/clown_photo_store.dart';

// Crew v2 UX fixes in the sign-out: F2 (device token row) and F23 (focus
// notifications).
void main() {
  late SharedPreferences prefs;
  late List<String> events;
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'focus_active_session_v1': '{"id":"s1"}',
    });
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    events = [];
    dir = await Directory.systemTemp.createTemp('sign_out_crew');
    addTearDown(() => dir.delete(recursive: true));
  });

  LocalUserDataCleaner cleaner() => LocalUserDataCleaner(
        prefs: prefs,
        secureStorage: const FlutterSecureStorage(),
        photoStore: ClownPhotoStore(directory: () async => dir),
        cancelFocusNotifications: () async {
          // The synchronous part still sees the stored session.
          final raw = prefs.getString('focus_active_session_v1');
          await Future<void>.delayed(Duration.zero);
          events.add('cancel:${raw != null}');
        },
      );

  test('F2: the device row goes before the sign-out', () async {
    await SignOutService(
      signOut: () async => events.add('signOut'),
      isSignedIn: () => false,
      cleaner: cleaner(),
      resetUserState: () {},
      endFocusSession: () async => events.add('endFocus'),
      unregisterDevice: () async => events.add('unregister'),
    ).signOut();

    expect(events, ['endFocus', 'unregister', 'signOut', 'cancel:true']);
  });

  test('F2: a failed device delete does not stop the sign-out', () async {
    await SignOutService(
      signOut: () async => events.add('signOut'),
      isSignedIn: () => false,
      cleaner: cleaner(),
      resetUserState: () {},
      unregisterDevice: () async => throw const SocketException('offline'),
    ).signOut();

    expect(events, contains('signOut'));
  });

  test('F23: the clear cancels the focus notification (deletion too)',
      () async {
    // Account deletion uses clearUserData after its own sign-out.
    await SignOutService(
      signOut: () async {},
      isSignedIn: () => false,
      cleaner: cleaner(),
      resetUserState: () {},
    ).clearUserData();

    expect(events, ['cancel:true']);
    expect(prefs.containsKey('focus_active_session_v1'), isFalse);
  });
}
