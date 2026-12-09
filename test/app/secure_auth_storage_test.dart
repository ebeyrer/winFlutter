import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/secure_auth_storage.dart';

const _key = 'sb-abcdefghijklmnopqrst-auth-token';
const _secure = FlutterSecureStorage();

Future<SecureSessionStorage> _storage() async {
  final s = SecureSessionStorage(
    persistSessionKey: _key,
    secureStorage: _secure,
    prefs: await SharedPreferences.getInstance(),
  );
  await s.initialize();
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the session key matches the key of supabase_flutter', () {
    expect(
      sessionKeyForSupabaseUrl('https://abcdefghijklmnopqrst.supabase.co'),
      _key,
    );
  });

  test('an old session moves from SharedPreferences to secure storage',
      () async {
    SharedPreferences.setMockInitialValues({_key: '{"session":1}'});
    FlutterSecureStorage.setMockInitialValues({});

    final s = await _storage();
    final prefs = await SharedPreferences.getInstance();

    expect(await s.accessToken(), '{"session":1}');
    expect(prefs.getString(_key), isNull);
    expect(prefs.getBool(SecureSessionStorage.installMarkerKey), isTrue);
  });

  test('a new install deletes a session left in the Keychain', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({_key: '{"old":1}'});

    final s = await _storage();

    expect(await s.hasAccessToken(), isFalse);
  });

  test('a stored session stays at the next start', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    final first = await _storage();
    await first.persistSession('{"session":2}');

    final second = await _storage();
    expect(await second.accessToken(), '{"session":2}');
  });

  test('a removed session is gone', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    final s = await _storage();
    await s.persistSession('{"session":3}');
    await s.removePersistedSession();

    expect(await s.hasAccessToken(), isFalse);
  });
}
