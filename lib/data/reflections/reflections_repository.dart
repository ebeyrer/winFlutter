import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads and writes the daily reflection of the signed-in user on the server.
abstract interface class ReflectionsRepository {
  /// Returns the note for [ymd] (YYYY-MM-DD), or null if no row exists.
  Future<String?> fetch({required String ymd});

  /// Writes the note for [ymd]. One row exists for each user and date.
  Future<void> upsert({required String ymd, required String note});
}

/// Uses the `daily_reflections` table. RLS gives each user only own rows.
class SupabaseReflectionsRepository implements ReflectionsRepository {
  SupabaseReflectionsRepository(this._client);

  final SupabaseClient _client;

  String _requireUserId() {
    final uid = _client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      throw const AuthException('Not signed in');
    }
    return uid;
  }

  @override
  Future<String?> fetch({required String ymd}) async {
    final uid = _requireUserId();
    final row = await _client
        .from('daily_reflections')
        .select('note')
        .eq('user_id', uid)
        .eq('date', ymd)
        .maybeSingle();
    if (row == null) return null;
    return (row['note'] as String?) ?? '';
  }

  @override
  Future<void> upsert({required String ymd, required String note}) async {
    final uid = _requireUserId();
    await _client.from('daily_reflections').upsert(
      {'user_id': uid, 'date': ymd, 'note': note},
      onConflict: 'user_id,date',
    );
  }
}
