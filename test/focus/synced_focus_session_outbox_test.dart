import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/data/focus/supabase_focus_session_sync.dart';
import 'package:win_flutter/data/focus/synced_focus_session_repository.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/sync/outbox.dart';

/// A remote that fails while [online] is false.
class _FlakySync implements SupabaseFocusSessionSync {
  bool online = false;
  Completer<void>? gate;
  final List<String> saved = [];
  final List<String> cleared = [];

  @override
  Future<RemoteFocusSession?> getActiveSession() async => null;

  @override
  Future<void> saveActiveSession(
    FocusSession session, {
    required String sourcePlatform,
  }) async {
    final g = gate;
    if (g != null) await g.future;
    if (!online) throw StateError('SocketException: offline');
    saved.add(session.id);
  }

  @override
  Future<void> clearActiveSession({required String sessionId}) async {
    cleared.add(sessionId);
  }
}

FocusSession _session(String id) {
  final now = DateTime.now();
  return FocusSession(
    id: id,
    policyId: 'p',
    startedAt: now,
    plannedEndAt: now.add(const Duration(minutes: 25)),
    status: FocusSessionStatus.active,
    emergencyUnlocksUsed: 0,
  );
}

/// Simulates an app kill and relaunch: only what reached disk comes back.
Future<SharedPreferences> _relaunch(SharedPreferences before) async {
  final disk = <String, Object>{
    for (final k in before.getKeys()) k: before.get(k)!,
  };
  SharedPreferences.resetStatic();
  SharedPreferences.setMockInitialValues(disk);
  return SharedPreferences.getInstance();
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  SyncedFocusSessionRepository repoFor(
    SharedPreferences p,
    _FlakySync sync,
  ) =>
      SyncedFocusSessionRepository(
        prefs: p,
        remoteSync: sync,
        outbox: Outbox(p, scheduleRetries: false),
      );

  test('a failed remote save is kept, not swallowed', () async {
    final sync = _FlakySync();
    final repo = repoFor(prefs, sync);

    await repo.saveActiveSession(_session('s1'));
    final r = await repo.flushPendingWrites();

    expect(sync.saved, isEmpty);
    expect(r.remaining, 1);
    // The local session is saved whatever the remote does.
    expect((await repo.getActiveSession())?.id, 's1');
  });

  test('failure, app kill, relaunch: the focus write is delivered', () async {
    final sync = _FlakySync();
    final repo = repoFor(prefs, sync);
    await repo.saveActiveSession(_session('s1'));
    await repo.flushPendingWrites();
    expect(sync.saved, isEmpty);

    // Relaunch with the network back. Building the repository drains.
    final prefs2 = await _relaunch(prefs);
    final sync2 = _FlakySync()..online = true;
    final outbox2 = Outbox(prefs2, scheduleRetries: false);
    final repo2 = SyncedFocusSessionRepository(
      prefs: prefs2,
      remoteSync: sync2,
      outbox: outbox2,
    );
    await outbox2.idle;

    expect(sync2.saved, ['s1']);
    expect(outbox2.pending, isEmpty);
    expect((await repo2.getActiveSession())?.id, 's1');
  });

  test('a kill before the first send still delivers on relaunch', () async {
    final sync = _FlakySync()..gate = Completer<void>();
    final repo = repoFor(prefs, sync);
    // The send hangs (the app is killed mid-write).
    await repo.saveActiveSession(_session('s1'));

    final prefs2 = await _relaunch(prefs);
    final sync2 = _FlakySync()..online = true;
    final outbox2 = Outbox(prefs2, scheduleRetries: false);
    SyncedFocusSessionRepository(
      prefs: prefs2,
      remoteSync: sync2,
      outbox: outbox2,
    );
    await outbox2.idle;

    expect(sync2.saved, ['s1']);
  });

  test('a session cleared while offline is not published later', () async {
    final sync = _FlakySync();
    final repo = repoFor(prefs, sync);
    await repo.saveActiveSession(_session('s1'));
    await repo.flushPendingWrites();

    await repo.clearActiveSession();
    sync.online = true;
    await repo.flushPendingWrites();

    expect(sync.saved, isEmpty);
    expect(sync.cleared, ['s1']);
  });

  test('a clear waits for a save in flight, so the delete lands last',
      () async {
    final events = <String>[];
    final gate = Completer<void>();
    final sync = _OrderedSync(events, gate);
    final repo = SyncedFocusSessionRepository(
      prefs: prefs,
      remoteSync: sync,
      outbox: Outbox(prefs, scheduleRetries: false),
    );
    await repo.saveActiveSession(_session('s1'));

    final clear = repo.clearActiveSession();
    gate.complete();
    await clear;

    expect(events, ['save s1', 'clear s1']);
  });

  test('saves of one session coalesce to the latest', () async {
    final sync = _FlakySync();
    final outbox = Outbox(prefs, scheduleRetries: false);
    final repo = SyncedFocusSessionRepository(
      prefs: prefs,
      remoteSync: sync,
      outbox: outbox,
    );
    final s = _session('s1');
    await repo.saveActiveSession(s);
    await repo.saveActiveSession(s.copyWith(emergencyUnlocksUsed: 1));
    await repo.saveActiveSession(s.copyWith(emergencyUnlocksUsed: 2));
    await repo.flushPendingWrites();

    final entry = outbox.pending.single;
    expect(entry.key, SyncedFocusSessionRepository.saveKey('s1'));
    final session = entry.payload['session']! as Map;
    expect(session['emergencyUnlocksUsed'], 2);

    sync.online = true;
    await repo.flushPendingWrites();
    expect(sync.saved, ['s1']);
    expect(outbox.pending, isEmpty);
  });
}

class _OrderedSync extends _FlakySync {
  _OrderedSync(this.events, Completer<void> g) {
    gate = g;
    online = true;
  }

  final List<String> events;

  @override
  Future<void> saveActiveSession(
    FocusSession session, {
    required String sourcePlatform,
  }) async {
    await super.saveActiveSession(session, sourcePlatform: sourcePlatform);
    events.add('save ${session.id}');
  }

  @override
  Future<void> clearActiveSession({required String sessionId}) async {
    events.add('clear $sessionId');
  }
}
