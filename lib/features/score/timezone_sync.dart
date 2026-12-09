import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart' show sharedPreferencesProvider;
import '../../data/social/social_providers.dart';
import '../../data/social/social_repository.dart';

/// Reads the IANA time zone of this device. Tests override it.
final deviceTimezoneProvider = Provider<Future<String> Function()>((ref) {
  return () async => (await FlutterTimezone.getLocalTimezone()).identifier;
});

final timezoneSyncProvider = Provider<TimezoneSync>((ref) {
  return TimezoneSync(
    prefs: ref.watch(sharedPreferencesProvider),
    userId: () => ref.read(socialUserIdProvider),
    repository: () => ref.read(socialRepositoryProvider),
    readTimezone: ref.watch(deviceTimezoneProvider),
  );
});

/// Sends the time zone of this device to the server.
///
/// The server settles each day at 03:00 in this time zone. The app sends
/// the zone at sign-in and when the app comes back to the foreground, but
/// only if the zone changed since the last send for this user.
/// No method of this class throws.
class TimezoneSync {
  TimezoneSync({
    required SharedPreferences prefs,
    required String? Function() userId,
    required SocialRepository? Function() repository,
    required Future<String> Function() readTimezone,
  })  : _prefs = prefs,
        _userId = userId,
        _repository = repository,
        _readTimezone = readTimezone;

  static const String sentKeyPrefix = 'score.sentTimezone.';

  final SharedPreferences _prefs;
  final String? Function() _userId;
  final SocialRepository? Function() _repository;
  final Future<String> Function() _readTimezone;

  Future<void> sync() async {
    try {
      final uid = _userId();
      final repo = _repository();
      if (uid == null || repo == null) return;
      final tz = (await _readTimezone()).trim();
      if (tz.isEmpty) return;
      final key = '$sentKeyPrefix$uid';
      if (_prefs.getString(key) == tz) return;
      await repo.setTimezone(tz);
      await _prefs.setString(key, tz);
    } catch (e) {
      debugPrint('Time zone sync failed: $e');
    }
  }
}
