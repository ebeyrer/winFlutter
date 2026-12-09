import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/reflections/reflection_store.dart';
import 'package:win_flutter/data/reflections/reflections_repository.dart';

class _FakeReflections implements ReflectionsRepository {
  final rows = <String, String>{};
  bool offline = false;
  int upserts = 0;

  @override
  Future<String?> fetch({required String ymd}) async {
    if (offline) throw StateError('offline');
    return rows[ymd];
  }

  @override
  Future<void> upsert({required String ymd, required String note}) async {
    if (offline) throw StateError('offline');
    upserts++;
    rows[ymd] = note;
  }
}

void main() {
  const ymd = '2026-12-08';
  late SharedPreferences prefs;
  late _FakeReflections server;
  late ReflectionStore store;

  Future<void> setUpStore([Map<String, Object> initial = const {}]) async {
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);
    SharedPreferences.setMockInitialValues(initial);
    prefs = await SharedPreferences.getInstance();
    server = _FakeReflections();
    store = ReflectionStore(prefs: prefs, userId: 'u1', repository: server);
  }

  test('save_writes_the_cache_and_the_server', () async {
    await setUpStore();

    expect(await store.save(ymd, 'Good day'), isTrue);

    expect(server.rows[ymd], 'Good day');
    expect(prefs.getString(ReflectionStore.cacheKey('u1', ymd)), 'Good day');
    expect(prefs.getString(ReflectionStore.pendingKey('u1')), isNull);
  });

  test('load_returns_the_server_note_and_updates_the_cache', () async {
    await setUpStore();
    server.rows[ymd] = 'From my phone';

    expect(store.cached(ymd), '');
    expect(await store.load(ymd), 'From my phone');
    expect(store.cached(ymd), 'From my phone');
  });

  test('offline_save_stays_local_and_the_next_load_sends_it', () async {
    await setUpStore();
    server.offline = true;

    expect(await store.save(ymd, 'Offline note'), isFalse);
    expect(store.cached(ymd), 'Offline note');
    expect(await store.load(ymd), 'Offline note');
    expect(server.rows, isEmpty);

    server.offline = false;
    server.rows[ymd] = 'Old server note';
    expect(await store.load(ymd), 'Offline note');
    expect(server.rows[ymd], 'Offline note');
    expect(prefs.getString(ReflectionStore.pendingKey('u1')), isNull);
  });

  test('the_cache_is_per_user', () async {
    await setUpStore();
    await store.save(ymd, 'Mine');

    final other =
        ReflectionStore(prefs: prefs, userId: 'u2', repository: server);
    server.offline = true;

    expect(other.cached(ymd), '');
    expect(await other.load(ymd), '');
  });

  test('a_legacy_value_does_not_move_to_the_user_or_the_server', () async {
    // The old key has no owner. It can be the note of a different user.
    await setUpStore({ReflectionStore.legacyKey(ymd): 'Note of user A'});

    expect(store.cached(ymd), '');
    expect(await store.load(ymd), '');
    expect(server.rows.containsKey(ymd), isFalse);
    expect(prefs.getString(ReflectionStore.cacheKey('u1', ymd)), isNull);
  });

  test('legacy_key_match_excludes_the_scoped_and_pending_keys', () {
    expect(ReflectionStore.isLegacyKey('today_reflection_2026-12-08'), isTrue);
    expect(
      ReflectionStore.isLegacyKey('today_reflection.u1.2026-12-08'),
      isFalse,
    );
    expect(ReflectionStore.isLegacyKey('today_reflection_pending.u1'), isFalse);
  });
}
