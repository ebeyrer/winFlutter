// R11: the stake of the crew choice goes to start_crew_session.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/domain/focus/focus_session.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';
import 'package:win_flutter/platform/restriction_engine/restriction_engine.dart';

import 'fake_social_repository.dart';

const _stake = CrewStake(
  amountCents: 1000,
  charity: 'Red Cross',
  refereeId: 'u3',
);

class _Engine implements RestrictionEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Rejects a crew with a member that is not an accepted friend.
class _MemberCheckRepository extends FakeSocialRepository {
  _MemberCheckRepository({required this.allowed})
      : super(
          edges: [
            for (final id in allowed)
              FriendEdge(
                id: 'f-$id',
                other: Profile(
                  userId: id,
                  username: id,
                  displayName: null,
                  discoverableByEmail: true,
                ),
                status: FriendStatus.accepted,
                incoming: false,
              ),
          ],
        );

  final Set<String> allowed;
  final List<CrewStake?> stakes = [];

  @override
  Future<void> startCrewSession({
    required String sessionId,
    required DateTime plannedEndAt,
    required List<String> memberIds,
    String? taskTitle,
    required bool hideTaskName,
    CrewStake? stake,
  }) async {
    stakes.add(stake);
    if (!memberIds.every(allowed.contains)) {
      throw const PostgrestException(
        message: 'member_not_allowed',
        code: '42501',
      );
    }
    await super.startCrewSession(
      sessionId: sessionId,
      plannedEndAt: plannedEndAt,
      memberIds: memberIds,
      taskTitle: taskTitle,
      hideTaskName: hideTaskName,
      stake: stake,
    );
  }
}

void main() {
  late SharedPreferences prefs;

  FocusSession session() {
    final now = DateTime.now();
    return FocusSession(
      id: 's1',
      policyId: 'p1',
      startedAt: now,
      plannedEndAt: now.add(const Duration(minutes: 25)),
      status: FocusSessionStatus.active,
      emergencyUnlocksUsed: 0,
    );
  }

  Future<CrewSessionService> build(
    FakeSocialRepository repo,
    CrewChoice? pending,
  ) async {
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    var p = pending;
    final service = CrewSessionService(
      prefs: prefs,
      userId: 'me',
      repository: () => repo,
      crewPreferences: () => CrewPreferences(prefs, userId: 'me'),
      takePendingChoice: () {
        final c = p;
        p = null;
        return c;
      },
      taskTitle: () => 'Write report',
      engine: _Engine.new,
      endFocusSessionEarly: () async {},
    );
    addTearDown(service.dispose);
    return service;
  }

  test('stake_goes_to_start_crew_session_and_is_saved', () async {
    final repo = FakeSocialRepository();
    final service = await build(
      repo,
      const CrewChoice(
        memberIds: ['u2', 'u3'],
        hideTaskName: false,
        stake: _stake,
      ),
    );

    await service.onSessionStarted(session());

    expect(repo.lastStartStake?.amountCents, 1000);
    expect(repo.lastStartStake?.charity, 'Red Cross');
    expect(repo.lastStartStake?.refereeId, 'u3');
    final saved = await CrewPreferences(prefs, userId: 'me').load();
    expect(saved.stake?.amountCents, 1000);
    expect(saved.stake?.refereeId, 'u3');
  });

  test('no_stake_sends_null_and_keeps_the_draft_values', () async {
    final repo = FakeSocialRepository();
    final service = await build(
      repo,
      const CrewChoice(memberIds: ['u2'], hideTaskName: false),
    );

    await service.onSessionStarted(session());

    expect(repo.calls, ['start:s1']);
    expect(repo.lastStartStake, isNull);
    expect(
        CrewPreferences(prefs, userId: 'me').loadStakeDraft().enabled, isFalse,);
  });

  test('retry_without_the_referee_drops_the_stake', () async {
    // u3 (the referee) is no longer a friend.
    final repo = _MemberCheckRepository(allowed: {'u2'});
    final service = await build(
      repo,
      const CrewChoice(
        memberIds: ['u2', 'u3'],
        hideTaskName: false,
        stake: _stake,
      ),
    );

    await service.onSessionStarted(session());

    expect(repo.stakes.length, 2);
    expect(repo.stakes.first?.refereeId, 'u3');
    expect(repo.stakes.last, isNull);
    expect(repo.lastStartMemberIds, ['u2']);
  });

  test('retry_with_the_referee_keeps_the_stake', () async {
    final repo = _MemberCheckRepository(allowed: {'u3'});
    final service = await build(
      repo,
      const CrewChoice(
        memberIds: ['u2', 'u3'],
        hideTaskName: false,
        stake: _stake,
      ),
    );

    await service.onSessionStarted(session());

    expect(repo.stakes.last?.refereeId, 'u3');
    expect(repo.lastStartMemberIds, ['u3']);
  });
}
