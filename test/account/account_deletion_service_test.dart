import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/app/env.dart';
import 'package:win_flutter/features/account/account_deletion_service.dart';

/// Records the deleteAll calls. The other methods are not used.
class _RecordingSecureStorage extends FlutterSecureStoragePlatform {
  final List<Map<String, String>> deleteAllOptions = [];

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    deleteAllOptions.add(options);
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async =>
      false;

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {}

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async =>
      null;

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async =>
      {};

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {}
}

void main() {
  late List<String> log;
  late DebugPrintCallback originalDebugPrint;

  setUp(() {
    log = [];
    // Keep the test output clean. The service logs step failures.
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });

  tearDown(() => debugPrint = originalDebugPrint);

  AccountDeletionService service({
    Object? remoteError,
    Object? signOutError,
    Object? clearError,
  }) {
    return AccountDeletionService.withSteps(
      deleteRemote: () async {
        log.add('rpc');
        if (remoteError != null) throw remoteError;
      },
      signOut: () async {
        log.add('signOut');
        if (signOutError != null) throw signOutError;
      },
      clearLocalData: () async {
        log.add('clear');
        if (clearError != null) throw clearError;
      },
    );
  }

  test('photos go first, and a photo failure does not stop the delete',
      () async {
    AccountDeletionService withPhotos(Object? photoError) =>
        AccountDeletionService.withSteps(
          deletePhotos: () async {
            log.add('photos');
            if (photoError != null) throw photoError;
          },
          deleteRemote: () async => log.add('rpc'),
          signOut: () async => log.add('signOut'),
          clearLocalData: () async => log.add('clear'),
        );
    await withPhotos(null).deleteAccount();
    expect(log, ['photos', 'rpc', 'signOut', 'clear']);
    log.clear();
    await withPhotos(StateError('storage')).deleteAccount();
    expect(log, ['photos', 'rpc', 'signOut', 'clear']);
  });

  test('the Apple revoke runs before the RPC, and a failure does not stop it',
      () async {
    AccountDeletionService withRevoke(Object? revokeError) =>
        AccountDeletionService.withSteps(
          deletePhotos: () async => log.add('photos'),
          revokeApple: () async {
            log.add('revokeApple');
            if (revokeError != null) throw revokeError;
          },
          deleteRemote: () async => log.add('rpc'),
          signOut: () async => log.add('signOut'),
          clearLocalData: () async => log.add('clear'),
        );
    await withRevoke(null).deleteAccount();
    expect(log, ['photos', 'revokeApple', 'rpc', 'signOut', 'clear']);
    log.clear();
    await withRevoke(Exception('apple_siwa offline')).deleteAccount();
    expect(log, ['photos', 'revokeApple', 'rpc', 'signOut', 'clear']);
  });

  test('runs the RPC, then the sign-out, then the local clear', () async {
    await service().deleteAccount();
    expect(log, ['rpc', 'signOut', 'clear']);
  });

  test('an RPC failure throws and keeps the session and the local data',
      () async {
    const error = PostgrestException(message: 'boom', code: '500');
    await expectLater(
      service(remoteError: error).deleteAccount(),
      throwsA(same(error)),
    );
    expect(log, ['rpc']);
  });

  test('a sign-out failure after the RPC still clears the local data',
      () async {
    await service(signOutError: StateError('offline')).deleteAccount();
    expect(log, ['rpc', 'signOut', 'clear']);
  });

  test('a local clear failure after the RPC does not throw', () async {
    await service(clearError: StateError('disk')).deleteAccount();
    expect(log, ['rpc', 'signOut', 'clear']);
  });

  test('clearAllLocalData clears SharedPreferences and the secure storage',
      () async {
    SharedPreferences.setMockInitialValues({'theme_mode': 'dark', 'n': 3});
    final secure = _RecordingSecureStorage();
    FlutterSecureStoragePlatform.instance = secure;

    await clearAllLocalData();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    // The default keychain account and the account of the app.
    expect(secure.deleteAllOptions, hasLength(2));
  });

  test('the provider returns null in demo mode', () {
    final container = ProviderContainer(
      overrides: [
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(accountDeletionServiceProvider), isNull);
  });

  test('the provider returns null if Supabase is not initialized', () {
    final container = ProviderContainer(
      overrides: [
        envProvider.overrideWithValue(
          Env(supabaseUrl: '', supabaseAnonKey: '', demoMode: false),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(accountDeletionServiceProvider), isNull);
  });

  test('reported photos kept as evidence are not deleted from Storage', () {
    expect(kReportedPhotoRetention, const Duration(days: 90));
    expect(
      deletablePhotoPaths(
        ['u/s1.png', 'u/s2.png', 'u/s3.png'],
        {'u/s2.png'},
      ),
      ['u/s1.png', 'u/s3.png'],
    );
    expect(deletablePhotoPaths(['u/s1.png'], {}), ['u/s1.png']);
  });
}
