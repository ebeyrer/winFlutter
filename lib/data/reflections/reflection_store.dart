import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/env.dart';
import '../../app/supabase.dart';
import 'reflections_repository.dart';

/// The server repository for reflections.
///
/// Returns null in demo mode or if Supabase is not initialized.
final reflectionsRepositoryProvider = Provider<ReflectionsRepository?>((ref) {
  final env = ref.watch(envProvider);
  final supabase = ref.watch(supabaseProvider);
  if (env.demoMode) return null;
  if (!supabase.isInitialized) return null;
  return SupabaseReflectionsRepository(Supabase.instance.client);
});

/// Keeps the daily reflection of one signed-in user.
///
/// The server is the source of the data. The device keeps a cache for each
/// user. A write goes to the cache first and then to the server. If the
/// server write fails, the date stays in a pending list. The next [load]
/// sends the pending dates again.
class ReflectionStore {
  ReflectionStore({
    required SharedPreferences prefs,
    required String userId,
    required ReflectionsRepository repository,
  })  : _prefs = prefs,
        _userId = userId,
        _repository = repository;

  final SharedPreferences _prefs;
  final String _userId;
  final ReflectionsRepository _repository;

  /// The key of the cache before this store existed. It has no user id.
  ///
  /// The store does not read these keys. The owner of the value is not
  /// known, so a move to the cache of the signed-in user can send the note
  /// of a different user to the server. [UserChangeGuard] deletes them.
  static String legacyKey(String ymd) => 'today_reflection_$ymd';

  static final RegExp _legacyKeyPattern =
      RegExp(r'^today_reflection_\d{4}-\d{2}-\d{2}$');

  /// Returns true if [key] is a key of the old cache with no user id.
  static bool isLegacyKey(String key) => _legacyKeyPattern.hasMatch(key);

  /// The key of the cache of one user for one date.
  static String cacheKey(String userId, String ymd) =>
      'today_reflection.$userId.$ymd';

  /// The key of the list of dates that the server does not have yet.
  static String pendingKey(String userId) => 'today_reflection_pending.$userId';

  String _cacheKey(String ymd) => cacheKey(_userId, ymd);

  /// Returns the cached note for [ymd]. It does not use the network.
  String cached(String ymd) => _prefs.getString(_cacheKey(ymd)) ?? '';

  /// Sends the pending dates, then reads the note for [ymd] from the server.
  ///
  /// Returns the note to show. If the server is not available, or the note
  /// of [ymd] is still pending, it returns the cached note. It never throws.
  Future<String> load(String ymd) async {
    final local = cached(ymd);
    await flushPending();
    if (_pending().contains(ymd)) return local;
    try {
      final remote = await _repository.fetch(ymd: ymd);
      if (remote == null) return local;
      // A save during the fetch wins over the fetched value.
      if (_pending().contains(ymd)) return cached(ymd);
      await _prefs.setString(_cacheKey(ymd), remote);
      return remote;
    } catch (e) {
      debugPrint('Reflection load failed: $e');
      return local;
    }
  }

  /// Writes [note] to the cache and then to the server. It never throws.
  ///
  /// Returns true if the server has the note.
  Future<bool> save(String ymd, String note) async {
    await _prefs.setString(_cacheKey(ymd), note);
    await _setPending(_pending()..add(ymd));
    return _send(ymd);
  }

  /// Sends each pending date to the server. It never throws.
  Future<void> flushPending() async {
    for (final ymd in _pending().toList()) {
      if (!await _send(ymd)) return;
    }
  }

  Future<bool> _send(String ymd) async {
    final note = _prefs.getString(_cacheKey(ymd)) ?? '';
    try {
      await _repository.upsert(ymd: ymd, note: note);
    } catch (e) {
      debugPrint('Reflection save failed: $e');
      return false;
    }
    // Remove the date only if no newer write came during the request.
    if ((_prefs.getString(_cacheKey(ymd)) ?? '') == note) {
      await _setPending(_pending()..remove(ymd));
    }
    return true;
  }

  Set<String> _pending() {
    final raw = _prefs.getString(pendingKey(_userId));
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return {for (final v in jsonDecode(raw) as List<Object?>) v.toString()};
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _setPending(Set<String> dates) async {
    if (dates.isEmpty) {
      await _prefs.remove(pendingKey(_userId));
      return;
    }
    await _prefs.setString(pendingKey(_userId), jsonEncode(dates.toList()));
  }
}
