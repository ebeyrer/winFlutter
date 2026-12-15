// Shared Crew tab data for the widget tests and the UI audit.

import 'package:win_flutter/data/social/social_models.dart';

import 'fake_social_repository.dart';

Profile _p(String id, String name) => Profile(
      userId: id,
      username: id,
      displayName: name,
      discoverableByEmail: true,
    );

final crewMe = _p('me', 'Evan');
final _sam = _p('sam', 'Sam');
final _ana = _p('ana', 'Ana');
final _jo = _p('jo', 'Jo');
final crewNow = DateTime(2026, 12, 13, 10);

FriendEdge _edge(Profile p, FriendStatus s, {bool incoming = false}) =>
    FriendEdge(id: 'f-${p.userId}', other: p, status: s, incoming: incoming);

/// A repository with friends, activity, alerts, streaks and stakes.
FakeSocialRepository fullRepo() {
  final repo = FakeSocialRepository(
    me: crewMe,
    edges: [
      _edge(_sam, FriendStatus.accepted),
      _edge(_ana, FriendStatus.accepted),
      _edge(_jo, FriendStatus.pending, incoming: true),
    ],
    alertList: [
      QuitAlert(
        id: 'a1',
        sessionId: 's1',
        owner: _sam,
        kind: AlertKind.earlyExit,
        minutesLeft: 12,
        minutesIn: 13,
        taskTitle: 'Deck',
        createdAt: crewNow.subtract(const Duration(minutes: 5)),
        escalationLevel: 2,
      ),
      QuitAlert(
        id: 'a2',
        sessionId: 's2',
        owner: _ana,
        kind: AlertKind.earlyExit,
        minutesLeft: 3,
        minutesIn: 40,
        taskTitle: null,
        createdAt: crewNow.subtract(const Duration(hours: 30)),
        escalationLevel: 3,
        photoExpiresAt: crewNow.subtract(const Duration(hours: 6)),
      ),
      QuitAlert(
        id: 'a3',
        sessionId: 's3',
        owner: crewMe,
        kind: AlertKind.interrupted,
        minutesLeft: null,
        minutesIn: 10,
        taskTitle: null,
        createdAt: crewNow.subtract(const Duration(hours: 2)),
      ),
    ],
  );
  repo.activityList = [
    CrewActivity(
      sessionId: 'x1',
      owner: _sam,
      startedAt: crewNow.subtract(const Duration(minutes: 10)),
      plannedEndAt: crewNow.add(const Duration(minutes: 15, seconds: 5)),
      taskTitle: 'Write the essay',
    ),
    CrewActivity(
      sessionId: 'x2',
      owner: _ana,
      startedAt: crewNow.subtract(const Duration(minutes: 10)),
      plannedEndAt: crewNow.add(const Duration(minutes: 40)),
      paused: true,
    ),
  ];
  repo.streakList = [
    CrewStreak(friend: _sam, current: 5, best: 9),
    CrewStreak(
      friend: _ana,
      current: 0,
      best: 4,
      brokenAt: crewNow.subtract(const Duration(days: 1)),
      brokenById: 'ana',
    ),
  ];
  repo.pledgeList = [
    StakePledge(
      id: 'p1',
      ownerId: 'me',
      refereeId: 'sam',
      amountCents: 1000,
      charity: 'Red Cross',
      status: StakeStatus.owed,
      createdAt: crewNow,
      refereeUsername: 'sam',
    ),
    StakePledge(
      id: 'p2',
      ownerId: 'ana',
      refereeId: 'me',
      amountCents: 500,
      charity: 'UNICEF',
      status: StakeStatus.paidClaimed,
      createdAt: crewNow,
      ownerUsername: 'ana',
    ),
  ];
  repo.badges = const SocialBadgeCounts(incomingRequests: 1, unseenAlerts: 2);
  return repo;
}

