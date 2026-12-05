import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/crew_preferences.dart';
import 'package:win_flutter/features/social/crew_session_service.dart';

import 'fake_social_repository.dart';

Profile _profile(String id) => Profile(
      userId: id,
      username: 'user_$id',
      displayName: null,
      discoverableByEmail: true,
    );

QuitAlert _alert(String id, String ownerId) => QuitAlert(
      id: id,
      sessionId: 's_$id',
      owner: _profile(ownerId),
      kind: AlertKind.earlyExit,
      minutesLeft: 5,
      minutesIn: 10,
      taskTitle: 'Task of $ownerId',
      createdAt: DateTime.utc(2026, 12, 4),
    );

/// A fake server: each call returns the data of the signed-in user.
class _PerUserRepository extends FakeSocialRepository {
  String user = 'a';

  @override
  Future<Profile?> myProfile() async => _profile(user);

  @override
  Future<List<FriendEdge>> friendEdges() async => [
        FriendEdge(
          id: 'f_$user',
          other: _profile('friend_of_$user'),
          status: FriendStatus.accepted,
          incoming: false,
        ),
      ];

  @override
  Future<List<QuitAlert>> alerts() async => [_alert('alert_$user', user)];
}

void main() {
  late StreamController<AuthState> auth;
  late _PerUserRepository repo;
  late ProviderContainer container;
  late SharedPreferences prefs;

  setUp(() async {
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    addTearDown(() => debugPrint = print);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    auth = StreamController<AuthState>();
    addTearDown(auth.close);
    repo = _PerUserRepository();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authStateProvider.overrideWith((ref) => auth.stream),
        socialRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    // Keep the providers alive, like the screens do.
    container.listen(socialUserIdProvider, (_, __) {});
    container.listen(myProfileProvider, (_, __) {});
    container.listen(friendEdgesProvider, (_, __) {});
    container.listen(alertsProvider, (_, __) {});
    container.listen(pendingCrewChoiceProvider, (_, __) {});
  });

  Future<void> signIn(String user) async {
    repo.user = user;
    auth.add(AuthState.signedIn(isDemo: false, userId: user));
    await pumpEventQueue();
  }

  test('a user change gives fresh social data', () async {
    await signIn('a');
    expect(container.read(socialUserIdProvider), 'a');
    expect((await container.read(myProfileProvider.future))!.userId, 'a');
    expect(
      (await container.read(friendEdgesProvider.future)).single.other.userId,
      'friend_of_a',
    );
    expect((await container.read(alertsProvider.future)).single.id, 'alert_a');

    await signIn('b');

    expect(container.read(socialUserIdProvider), 'b');
    expect((await container.read(myProfileProvider.future))!.userId, 'b');
    expect(
      (await container.read(friendEdgesProvider.future)).single.other.userId,
      'friend_of_b',
    );
    expect((await container.read(alertsProvider.future)).single.id, 'alert_b');
  });

  test('a user change clears the per-user crew state', () async {
    await signIn('a');
    const crewOfA = CrewChoice(memberIds: ['friend_of_a'], hideTaskName: true);
    container.read(pendingCrewChoiceProvider.notifier).state = crewOfA;
    await container.read(crewPreferencesProvider).save(crewOfA);

    await signIn('b');

    expect(container.read(pendingCrewChoiceProvider), isNull);
    final crewOfB = await container.read(crewPreferencesProvider).load();
    expect(crewOfB.memberIds, isEmpty);
    expect(crewOfB.hideTaskName, isFalse);

    await signIn('a');
    final again = await container.read(crewPreferencesProvider).load();
    expect(again.memberIds, ['friend_of_a']);
    expect(again.hideTaskName, isTrue);
  });

  test('a queued end of user A is not sent as user B', () async {
    await signIn('b');
    // User A queued an early exit before the sign-out.
    await prefs.setString(
      'social.pendingEnds.a',
      jsonEncode([
        {
          'id': 's_a',
          'completed': false,
          'queuedAt': DateTime.now().toUtc().toIso8601String(),
        },
      ]),
    );
    await prefs.setString('social.activeCrewSession.a', 's_a');

    await container.read(crewSessionServiceProvider).onAppResumed();

    expect(repo.calls, isEmpty);
    expect(container.read(crewSessionServiceProvider).activeSessionId, isNull);

    await signIn('a');
    await container.read(crewSessionServiceProvider).onAppResumed();

    expect(repo.calls, ['end:s_a:early', 'heartbeat:s_a']);
    expect(prefs.getString('social.pendingEnds.a'), isNull);
  });
}
