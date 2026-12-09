import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The secure storage for the Supabase session and the PKCE code verifier.
///
/// It uses the same options as the Linear key, so the delete of all local
/// data on account deletion also deletes the session.
const FlutterSecureStorage authSecureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    accountName: 'com.winFlutter.credentials',
  ),
  aOptions: AndroidOptions(
    encryptedSharedPreferences: true,
    resetOnError: true,
  ),
  mOptions: MacOsOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    accountName: 'com.winFlutter.credentials',
  ),
);

/// Keeps the Supabase session in the Keychain (iOS) or in encrypted
/// preferences (Android), not in plain SharedPreferences.
///
/// SharedPreferences is a plist file on iOS. It goes into device backups,
/// and a backup can restore it on another device. The Keychain item is
/// "this device only", so it does not move with a backup.
///
/// Two more jobs:
/// - At the first start with this storage, it moves an old session from
///   SharedPreferences, so the user stays signed in.
/// - Keychain items stay after the app is deleted. A new install has no
///   [installMarkerKey] in SharedPreferences, so the storage deletes an old
///   session. Thus a reinstall starts signed out, as before.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({
    required this.persistSessionKey,
    FlutterSecureStorage? secureStorage,
    SharedPreferences? prefs,
  })  : _secure = secureStorage ?? authSecureStorage,
        _prefsOverride = prefs;

  /// The key of the session, the same key that the SDK uses.
  final String persistSessionKey;

  /// Set in SharedPreferences when a session is stored on this install.
  static const String installMarkerKey = 'auth.secure_session_install_v1';

  final FlutterSecureStorage _secure;
  final SharedPreferences? _prefsOverride;
  late SharedPreferences _prefs;

  @override
  Future<void> initialize() async {
    _prefs = _prefsOverride ?? await SharedPreferences.getInstance();

    final legacy = _prefs.getString(persistSessionKey);
    if (legacy != null) {
      // An older app version stored the session in SharedPreferences.
      await _secure.write(key: persistSessionKey, value: legacy);
      await _prefs.remove(persistSessionKey);
      await _prefs.setBool(installMarkerKey, true);
      return;
    }

    if (!(_prefs.getBool(installMarkerKey) ?? false)) {
      // A new install, or a device that signed out. A Keychain session from
      // an earlier install must not sign the user in.
      await _secure.delete(key: persistSessionKey);
    }
  }

  @override
  Future<bool> hasAccessToken() => _secure.containsKey(key: persistSessionKey);

  @override
  Future<String?> accessToken() => _secure.read(key: persistSessionKey);

  @override
  Future<void> removePersistedSession() =>
      _secure.delete(key: persistSessionKey);

  @override
  Future<void> persistSession(String persistSessionString) async {
    await _secure.write(key: persistSessionKey, value: persistSessionString);
    await _prefs.setBool(installMarkerKey, true);
  }
}

/// Keeps the PKCE code verifier in secure storage.
class SecureGotrueAsyncStorage extends GotrueAsyncStorage {
  SecureGotrueAsyncStorage({FlutterSecureStorage? secureStorage})
      : _secure = secureStorage ?? authSecureStorage;

  final FlutterSecureStorage _secure;

  @override
  Future<String?> getItem({required String key}) => _secure.read(key: key);

  @override
  Future<void> removeItem({required String key}) => _secure.delete(key: key);

  @override
  Future<void> setItem({required String key, required String value}) =>
      _secure.write(key: key, value: value);
}

/// The session key that supabase_flutter uses for [supabaseUrl].
String supabasePersistSessionKey(String supabaseUrl) =>
    'sb-${Uri.parse(supabaseUrl).host.split('.').first}-auth-token';
