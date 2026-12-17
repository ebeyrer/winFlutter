import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/domain/focus/app_identifier.dart';
import 'package:win_flutter/domain/focus/focus_friction.dart';
import 'package:win_flutter/domain/focus/focus_policy.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';

void main() {
  test('FocusPolicy JSON round-trip', () {
    final p = FocusPolicy(
      id: 'p1',
      name: 'My Policy',
      allowedApps: const [
        AppIdentifier(platform: AppPlatform.android, id: 'com.example.app'),
      ],
      friction: FocusFrictionSettings.defaults,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
    );

    final encoded = FocusPolicy.listToJsonString([p]);
    final decoded = FocusPolicy.listFromJsonString(encoded);

    expect(decoded, hasLength(1));
    expect(decoded.first.id, 'p1');
    expect(decoded.first.allowedApps.single.id, 'com.example.app');
    expect(decoded.first.friction.holdToUnlockSeconds,
        FocusFrictionSettings.defaults.holdToUnlockSeconds,);
  });

  test('FocusSession JSON round-trip', () {
    final s = FocusSession(
      id: 's1',
      policyId: 'p1',
      startedAt: DateTime.utc(2026, 1, 1, 10),
      plannedEndAt: DateTime.utc(2026, 1, 1, 11),
      status: FocusSessionStatus.active,
      emergencyUnlocksUsed: 1,
    );

    final raw = FocusSession.listToJsonString([s]);
    final decoded = FocusSession.listFromJsonString(raw);
    expect(decoded.single.id, 's1');
    expect(decoded.single.isActive, true);
  });

  test('FocusSession saves times as UTC and reads them back as local', () {
    final s = FocusSession(
      id: 's1',
      policyId: 'p1',
      startedAt: DateTime(2026, 1, 1, 10),
      plannedEndAt: DateTime(2026, 1, 1, 10, 25),
      status: FocusSessionStatus.ended,
      endedAt: DateTime(2026, 1, 1, 10, 20),
      pausedAt: DateTime(2026, 1, 1, 10, 5),
      emergencyUnlocksUsed: 0,
    );

    final json = s.toJson();
    for (final key in ['startedAt', 'plannedEndAt', 'endedAt', 'pausedAt']) {
      expect(json[key], endsWith('Z'), reason: key);
    }

    final decoded = FocusSession.fromJson(json);
    expect(decoded.startedAt, s.startedAt);
    expect(decoded.plannedEndAt, s.plannedEndAt);
    expect(decoded.endedAt, s.endedAt);
    expect(decoded.pausedAt, s.pausedAt);
  });

  test('FocusSession reads older saves without a zone as local time', () {
    final decoded = FocusSession.fromJson(const {
      'id': 's1',
      'policyId': 'p1',
      'startedAt': '2026-01-01T10:00:00.000',
      'plannedEndAt': '2026-01-01T10:25:00.000',
      'status': 'active',
      'pausedAt': '2026-01-01T10:05:00.000',
      'emergencyUnlocksUsed': 0,
    });

    expect(decoded.startedAt, DateTime(2026, 1, 1, 10));
    expect(decoded.plannedEndAt, DateTime(2026, 1, 1, 10, 25));
    expect(decoded.pausedAt, DateTime(2026, 1, 1, 10, 5));
    expect(decoded.plannedEndAt.isUtc, isFalse);
  });
}
