import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sends the payload of one outbox entry to the server.
///
/// It must be idempotent: the outbox can call it more than once for the same
/// entry (a crash after the send but before the entry is removed).
typedef OutboxHandler = Future<void> Function(Map<String, Object?> payload);

/// One pending remote write.
@immutable
class OutboxEntry {
  const OutboxEntry({
    required this.key,
    required this.kind,
    required this.payload,
    required this.token,
    required this.createdAt,
    this.attempts = 0,
    this.nextAttemptAt,
    this.lastError,
  });

  /// The idempotency key. A new entry with the same key replaces the old one
  /// (the latest write wins).
  final String key;

  /// The handler that sends this entry.
  final String kind;

  final Map<String, Object?> payload;

  /// Changes each time the entry is enqueued. A drain uses it to see if the
  /// entry changed while its send was in flight.
  final String token;

  final DateTime createdAt;

  /// Failed sends so far.
  final int attempts;

  /// No send before this time (backoff). Null means now.
  final DateTime? nextAttemptAt;

  /// The type of the last error (never the message, which can hold data).
  final String? lastError;

  OutboxEntry copyWith({
    int? attempts,
    DateTime? nextAttemptAt,
    String? lastError,
  }) =>
      OutboxEntry(
        key: key,
        kind: kind,
        payload: payload,
        token: token,
        createdAt: createdAt,
        attempts: attempts ?? this.attempts,
        nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
        lastError: lastError ?? this.lastError,
      );

  Map<String, Object?> toJson() => {
        'key': key,
        'kind': kind,
        'payload': payload,
        'token': token,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'attempts': attempts,
        if (nextAttemptAt != null)
          'nextAttemptAt': nextAttemptAt!.toUtc().toIso8601String(),
        if (lastError != null) 'lastError': lastError,
      };

  /// Returns null if [json] is not a valid entry.
  static OutboxEntry? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final kind = json['kind'];
    final payload = json['payload'];
    final token = json['token'];
    final createdAt = DateTime.tryParse('${json['createdAt']}');
    if (key is! String || kind is! String || token is! String) return null;
    if (payload is! Map || createdAt == null) return null;
    final next = json['nextAttemptAt'];
    return OutboxEntry(
      key: key,
      kind: kind,
      payload: payload.cast<String, Object?>(),
      token: token,
      createdAt: createdAt,
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      nextAttemptAt: next is String ? DateTime.tryParse(next) : null,
      lastError: json['lastError'] as String?,
    );
  }
}

/// The result of one [Outbox.drain].
@immutable
class OutboxDrainResult {
  const OutboxDrainResult({
    this.delivered = 0,
    this.failed = 0,
    this.dropped = 0,
    this.remaining = 0,
  });

  /// Entries sent and removed.
  final int delivered;

  /// Entries that failed and wait for a retry.
  final int failed;

  /// Entries given up (too many attempts or too old).
  final int dropped;

  /// Entries still in the queue after the drain.
  final int remaining;

  @override
  String toString() => 'OutboxDrainResult(delivered: $delivered, '
      'failed: $failed, dropped: $dropped, remaining: $remaining)';
}

/// A small durable queue of remote writes, stored in [SharedPreferences].
///
/// A caller [enqueue]s the write first (it survives an app kill), then calls
/// [drain]. A failed send stays in the queue with exponential backoff and is
/// sent again by a later [drain]: the next write, the next app start, or the
/// retry timer. An entry is dropped after [maxAttempts] failures or when it
/// is older than [maxAge].
///
/// Each storage change reads, changes and writes the list without an `await`
/// in between. The [SharedPreferences] cache is synchronous, so two outboxes
/// on the same key in one isolate never lose an update.
class Outbox {
  Outbox(
    this._prefs, {
    this.storageKey = defaultStorageKey,
    DateTime Function()? clock,
    this.baseDelay = const Duration(seconds: 2),
    this.maxDelay = const Duration(minutes: 5),
    this.maxAttempts = 20,
    this.maxAge = const Duration(days: 2),
    this.scheduleRetries = true,
  }) : _clock = clock ?? DateTime.now;

  static const String defaultStorageKey = 'sync_outbox_v1';

  final SharedPreferences _prefs;
  final String storageKey;
  final DateTime Function() _clock;
  final Duration baseDelay;
  final Duration maxDelay;
  final int maxAttempts;
  final Duration maxAge;

  /// When true, a failed send starts a timer that drains again when the
  /// backoff ends. Tests can turn it off and call [drain] themselves.
  final bool scheduleRetries;

  final Map<String, OutboxHandler> _handlers = {};
  final math.Random _random = math.Random();
  Future<OutboxDrainResult>? _inFlight;
  bool _drainAgain = false;
  bool _forceAgain = false;
  Timer? _retryTimer;
  bool _disposed = false;

  /// Sets the handler for entries of [kind].
  void register(String kind, OutboxHandler handler) {
    _handlers[kind] = handler;
  }

  /// The entries in the queue, oldest first.
  List<OutboxEntry> get pending => List.unmodifiable(_read());

  /// Adds a write. An entry with the same [key] is replaced: its payload is
  /// the new one and its backoff starts again. The entry keeps its place in
  /// the queue.
  Future<void> enqueue({
    required String kind,
    required String key,
    required Map<String, Object?> payload,
  }) {
    final entries = _read();
    final entry = OutboxEntry(
      key: key,
      kind: kind,
      payload: jsonDecode(jsonEncode(payload)) as Map<String, Object?>,
      token: _newToken(),
      createdAt: _clock(),
    );
    final i = entries.indexWhere((e) => e.key == key);
    if (i >= 0) {
      entries[i] = entry;
    } else {
      entries.add(entry);
    }
    return _write(entries);
  }

  /// Removes the entry with [key], if any. A send of it that is in flight is
  /// not cancelled; wait for [idle] if that matters.
  Future<void> remove(String key) {
    final entries = _read();
    final before = entries.length;
    entries.removeWhere((e) => e.key == key);
    if (entries.length == before) return Future.value();
    return _write(entries);
  }

  /// Completes when no drain of this outbox is running.
  Future<void> get idle async {
    final f = _inFlight;
    if (f != null) await f;
  }

  /// The wait after [attempts] failed sends: [baseDelay] doubled for each
  /// failure after the first, at most [maxDelay].
  Duration backoffFor(int attempts) {
    if (attempts <= 0) return Duration.zero;
    final factor = math.pow(2, math.min(attempts - 1, 20)).toInt();
    final ms = baseDelay.inMilliseconds * factor;
    return Duration(milliseconds: math.min(ms, maxDelay.inMilliseconds));
  }

  /// Sends every due entry once. It never throws. A drain that starts while
  /// another one runs joins it, and the running drain looks at the queue
  /// again before it ends.
  ///
  /// With [force], entries in backoff are sent too. Use it for a new signal
  /// that the network can be back, such as an app start or resume.
  Future<OutboxDrainResult> drain({bool force = false}) {
    final running = _inFlight;
    if (running != null) {
      _drainAgain = true;
      if (force) _forceAgain = true;
      return running;
    }
    final f = _drainLoop(force: force);
    _inFlight = f;
    return f.whenComplete(() => _inFlight = null);
  }

  /// Stops the retry timer. The queue stays in storage.
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<OutboxDrainResult> _drainLoop({required bool force}) async {
    var delivered = 0;
    var failed = 0;
    var dropped = 0;
    final tried = <String>{};
    do {
      _drainAgain = false;
      force = force || _forceAgain;
      _forceAgain = false;
      for (final entry in _read()) {
        final now = _clock();
        if (now.difference(entry.createdAt) > maxAge) {
          if (await _removeIfSame(entry)) dropped++;
          debugPrint('[outbox] dropped ${entry.kind}: older than $maxAge');
          continue;
        }
        final next = entry.nextAttemptAt;
        if (!force && next != null && next.isAfter(now)) continue;
        // One try per entry version and drain, so a failing entry cannot
        // loop while new writes keep arriving.
        if (!tried.add(entry.token)) continue;
        final handler = _handlers[entry.kind];
        if (handler == null) continue;
        // A remove or a newer enqueue since the snapshot wins.
        if (!_read().any((e) => e.token == entry.token)) continue;

        try {
          await handler(entry.payload);
          await _removeIfSame(entry);
          delivered++;
        } catch (e) {
          final attempts = entry.attempts + 1;
          if (attempts >= maxAttempts) {
            if (await _removeIfSame(entry)) dropped++;
            debugPrint(
              '[outbox] dropped ${entry.kind} after $attempts attempts: '
              '${e.runtimeType}',
            );
            continue;
          }
          await _replaceIfSame(
            entry.copyWith(
              attempts: attempts,
              nextAttemptAt: _clock().add(backoffFor(attempts)),
              lastError: e.runtimeType.toString(),
            ),
          );
          failed++;
          debugPrint(
            '[outbox] ${entry.kind} failed (attempt $attempts): '
            '${e.runtimeType}',
          );
        }
      }
    } while (_drainAgain);

    final remaining = _read();
    _scheduleRetry(remaining);
    return OutboxDrainResult(
      delivered: delivered,
      failed: failed,
      dropped: dropped,
      remaining: remaining.length,
    );
  }

  void _scheduleRetry(List<OutboxEntry> entries) {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!scheduleRetries || _disposed) return;
    DateTime? earliest;
    for (final e in entries) {
      final next = e.nextAttemptAt;
      if (next == null || !_handlers.containsKey(e.kind)) continue;
      if (earliest == null || next.isBefore(earliest)) earliest = next;
    }
    if (earliest == null) return;
    var delay = earliest.difference(_clock());
    if (delay.isNegative) delay = Duration.zero;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!_disposed) unawaited(drain());
    });
  }

  /// Removes [entry] unless it was replaced or removed meanwhile. Returns
  /// true if it removed it.
  Future<bool> _removeIfSame(OutboxEntry entry) async {
    final entries = _read();
    final i = entries.indexWhere((e) => e.token == entry.token);
    if (i < 0) return false;
    entries.removeAt(i);
    await _write(entries);
    return true;
  }

  /// Stores [entry] in place of the entry with its token, if that entry is
  /// still in the queue.
  Future<void> _replaceIfSame(OutboxEntry entry) async {
    final entries = _read();
    final i = entries.indexWhere((e) => e.token == entry.token);
    if (i < 0) return;
    entries[i] = entry;
    await _write(entries);
  }

  List<OutboxEntry> _read() {
    final raw = _prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return <OutboxEntry>[];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return <OutboxEntry>[];
      return [
        for (final item in list)
          if (OutboxEntry.tryFromJson(item) case final entry?) entry,
      ];
    } catch (_) {
      debugPrint('[outbox] could not read the queue; starting empty');
      return <OutboxEntry>[];
    }
  }

  Future<void> _write(List<OutboxEntry> entries) {
    if (entries.isEmpty) return _prefs.remove(storageKey);
    return _prefs.setString(
      storageKey,
      jsonEncode([for (final e in entries) e.toJson()]),
    );
  }

  // 0x7fffffff, not `1 << 32`: on the web `1 << 32` is 0 and nextInt(0)
  // throws a RangeError.
  String _newToken() => '${_clock().microsecondsSinceEpoch.toRadixString(36)}-'
      '${_random.nextInt(0x7fffffff).toRadixString(36)}';
}
