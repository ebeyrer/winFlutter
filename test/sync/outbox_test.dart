import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/sync/outbox.dart';

/// A server that fails until [online] is true.
class _Server {
  bool online = false;
  final List<Map<String, Object?>> received = [];

  Future<void> send(Map<String, Object?> payload) async {
    if (!online) throw StateError('offline');
    received.add(payload);
  }
}

/// Simulates an app kill and a relaunch: the in-memory preferences are lost
/// and only what was written to disk comes back.
Future<SharedPreferences> relaunch(SharedPreferences before) async {
  final disk = <String, Object>{
    for (final k in before.getKeys()) k: before.get(k)!,
  };
  SharedPreferences.resetStatic();
  SharedPreferences.setMockInitialValues(disk);
  return SharedPreferences.getInstance();
}

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  DateTime clock() => now;

  Outbox outboxFor(SharedPreferences p) =>
      Outbox(p, clock: clock, scheduleRetries: false);

  setUp(() async {
    SharedPreferences.resetStatic();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 15, 9);
  });

  test('a delivered entry leaves the queue', () async {
    final server = _Server()..online = true;
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'n': 1});

    final r = await outbox.drain();

    expect(r.delivered, 1);
    expect(r.remaining, 0);
    expect(server.received, [
      {'n': 1},
    ]);
    expect(prefs.getString(Outbox.defaultStorageKey), isNull);
  });

  test('failure, app restart, then a successful drain delivers once', () async {
    final server = _Server();
    final first = outboxFor(prefs)..register('k', server.send);
    await first.enqueue(kind: 'k', key: 'focus:1', payload: {'id': '1'});

    final failed = await first.drain();
    expect(failed.failed, 1);
    expect(failed.remaining, 1);
    expect(first.pending.single.attempts, 1);
    expect(first.pending.single.lastError, 'StateError');

    // The app is killed. On relaunch the network is back.
    final prefs2 = await relaunch(prefs);
    server.online = true;
    now = now.add(const Duration(minutes: 1));
    final second = outboxFor(prefs2)..register('k', server.send);
    expect(second.pending, hasLength(1));

    final r = await second.drain();

    expect(r.delivered, 1);
    expect(server.received, [
      {'id': '1'},
    ]);
    expect(second.pending, isEmpty);
    // A second drain sends nothing again.
    expect((await second.drain()).delivered, 0);
    expect(server.received, hasLength(1));
  });

  test('an entry written before a kill is sent after the relaunch', () async {
    final server = _Server()..online = true;
    // The enqueue is stored; the app dies before any drain.
    await outboxFor(prefs).enqueue(kind: 'k', key: 'a', payload: {'v': 1});

    final prefs2 = await relaunch(prefs);
    final outbox = outboxFor(prefs2)..register('k', server.send);
    await outbox.drain();

    expect(server.received, [
      {'v': 1},
    ]);
  });

  test('a failed entry waits for its backoff', () async {
    final server = _Server();
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});
    await outbox.drain(); // attempt 1 fails, wait 2 s

    server.online = true;
    now = now.add(const Duration(seconds: 1));
    expect((await outbox.drain()).delivered, 0);

    now = now.add(const Duration(seconds: 1));
    expect((await outbox.drain()).delivered, 1);
  });

  test('a forced drain sends an entry that is in backoff', () async {
    final server = _Server();
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});
    await outbox.drain();
    server.online = true;

    expect((await outbox.drain()).delivered, 0);
    expect((await outbox.drain(force: true)).delivered, 1);
  });

  test('backoff doubles and is capped', () {
    final outbox = Outbox(
      prefs,
      baseDelay: const Duration(seconds: 2),
      maxDelay: const Duration(seconds: 30),
      scheduleRetries: false,
    );
    expect(outbox.backoffFor(0), Duration.zero);
    expect(outbox.backoffFor(1), const Duration(seconds: 2));
    expect(outbox.backoffFor(2), const Duration(seconds: 4));
    expect(outbox.backoffFor(4), const Duration(seconds: 16));
    expect(outbox.backoffFor(5), const Duration(seconds: 30));
    expect(outbox.backoffFor(100), const Duration(seconds: 30));
  });

  test('the same idempotency key keeps one entry with the latest payload',
      () async {
    final server = _Server()..online = true;
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 1});
    await outbox.enqueue(kind: 'k', key: 'b', payload: {'v': 9});
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 2});

    expect(outbox.pending.map((e) => e.key), ['a', 'b']);
    await outbox.drain();

    expect(server.received, [
      {'v': 2},
      {'v': 9},
    ]);
  });

  test('a re-enqueue resets the backoff', () async {
    final server = _Server();
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 1});
    await outbox.drain();
    expect(outbox.pending.single.attempts, 1);

    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 2});
    expect(outbox.pending.single.attempts, 0);
    expect(outbox.pending.single.nextAttemptAt, isNull);
  });

  test('an entry is dropped after maxAttempts failures', () async {
    final server = _Server();
    final outbox = Outbox(
      prefs,
      clock: clock,
      maxAttempts: 3,
      scheduleRetries: false,
    )..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});

    var dropped = 0;
    for (var i = 0; i < 3; i++) {
      dropped += (await outbox.drain()).dropped;
      now = now.add(const Duration(minutes: 10));
    }

    expect(dropped, 1);
    expect(outbox.pending, isEmpty);
  });

  test('an entry older than maxAge is dropped without a send', () async {
    final server = _Server()..online = true;
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});
    now = now.add(const Duration(days: 3));

    final r = await outbox.drain();

    expect(r.dropped, 1);
    expect(server.received, isEmpty);
  });

  test('an entry without a handler stays queued', () async {
    final outbox = outboxFor(prefs);
    await outbox.enqueue(kind: 'unknown', key: 'a', payload: {});
    final r = await outbox.drain();
    expect(r.remaining, 1);
    expect(r.failed, 0);
  });

  test('a removed entry is not sent', () async {
    final server = _Server()..online = true;
    final outbox = outboxFor(prefs)..register('k', server.send);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});
    await outbox.remove('a');
    await outbox.drain();
    expect(server.received, isEmpty);
  });

  test('a newer write during an in-flight send is kept and sent', () async {
    final gate = Completer<void>();
    final received = <Object?>[];
    final outbox = outboxFor(prefs)
      ..register('k', (p) async {
        if (p['v'] == 1) await gate.future;
        received.add(p['v']);
      });
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 1});

    final drain = outbox.drain();
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 2});
    // A second drain joins the running one, which looks again at the end.
    final joined = outbox.drain();
    gate.complete();
    await drain;
    await joined;

    expect(received, [1, 2]);
    expect(outbox.pending, isEmpty);
  });

  test('a failed send does not bring back an entry removed meanwhile',
      () async {
    final gate = Completer<void>();
    final outbox = outboxFor(prefs)
      ..register('k', (p) async {
        await gate.future;
        throw StateError('offline');
      });
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});

    final drain = outbox.drain();
    await outbox.remove('a');
    gate.complete();
    await drain;

    expect(outbox.pending, isEmpty);
  });

  test('a corrupt queue reads as empty', () async {
    await prefs.setString(Outbox.defaultStorageKey, '{not json');
    final outbox = outboxFor(prefs);
    expect(outbox.pending, isEmpty);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {});
    expect(outbox.pending, hasLength(1));
  });

  test('the retry timer drains again after the backoff', () async {
    final server = _Server();
    final outbox = Outbox(
      prefs,
      baseDelay: const Duration(milliseconds: 20),
    )..register('k', server.send);
    addTearDown(outbox.dispose);
    await outbox.enqueue(kind: 'k', key: 'a', payload: {'v': 1});
    await outbox.drain();
    server.online = true;

    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(server.received, [
      {'v': 1},
    ]);
    expect(outbox.pending, isEmpty);
  });
}
