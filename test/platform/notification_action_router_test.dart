import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/platform/push/notification_action_router.dart';

import '../social/fake_social_repository.dart';

const _me = Profile(
  userId: 'me',
  username: 'me',
  displayName: 'Me',
  discoverableByEmail: true,
);

void main() {
  late FakeSocialRepository repo;
  late NotificationActionRouter router;

  setUp(() {
    repo = FakeSocialRepository(me: _me);
    router = NotificationActionRouter(() => repo);
  });

  NotificationAction a(
    String action, {
    String? alert,
    String? req,
    String? fr,
  }) =>
      NotificationAction(
        action: action,
        alertId: alert,
        requestId: req,
        friendshipId: fr,
      );

  test('reaction actions map to reaction keys (💪 is try_again)', () async {
    expect(await router.handle(a('REACT_CLOWN', alert: 'a1')), isTrue);
    expect(await router.handle(a('REACT_SKULL', alert: 'a1')), isTrue);
    expect(await router.handle(a('REACT_SNAIL', alert: 'a1')), isTrue);
    expect(await router.handle(a('REACT_TRY_AGAIN', alert: 'a1')), isTrue);
    expect(repo.calls, [
      'react:a1:clown',
      'react:a1:skull',
      'react:a1:snail',
      'react:a1:try_again',
    ]);
  });

  test('exit actions answer the exit request', () async {
    final req = await repo.requestExit('s1', ExitRequestKind.talkDown);
    repo.calls.clear();
    expect(await router.handle(a('EXIT_STAY', req: req.id)), isTrue);
    expect(await router.handle(a('EXIT_RELEASE', req: req.id)), isTrue);
    expect(repo.calls, [
      'respondExit:${req.id}:stay',
      'respondExit:${req.id}:release',
    ]);
  });

  test('friend accept accepts the friendship', () async {
    expect(await router.handle(a('FRIEND_ACCEPT', fr: 'f1')), isTrue);
    expect(repo.calls, ['respond:f1:true']);
  });

  test('a missing id or an unknown action is dropped with no call', () async {
    expect(await router.handle(a('REACT_CLOWN', req: 'x')), isTrue);
    expect(await router.handle(a('EXIT_STAY', alert: 'x')), isTrue);
    expect(await router.handle(a('FRIEND_ACCEPT')), isTrue);
    expect(await router.handle(a('SOMETHING_NEW', alert: 'x')), isTrue);
    expect(repo.calls, isEmpty);
  });

  test('offline or no repository: keep the action for later', () async {
    repo.offline = true;
    expect(await router.handle(a('REACT_CLOWN', alert: 'a1')), isFalse);
    final none = NotificationActionRouter(() => null);
    expect(await none.handle(a('REACT_CLOWN', alert: 'a1')), isFalse);
  });

  test('a server rejection drops the action', () async {
    final rejecting = _RejectingRepository();
    final r = NotificationActionRouter(() => rejecting);
    expect(await r.handle(a('EXIT_STAY', req: 'old')), isTrue);
  });

  test('a closed exit request drops the action and tells the user', () async {
    final closed = <String>[];
    final r = NotificationActionRouter(
      () => _ClosedRepository(),
      onRequestClosed: closed.add,
    );
    expect(await r.handle(a('EXIT_RELEASE', req: 'r9')), isTrue);
    expect(closed, ['r9']);

    // Another server rejection gives no notice.
    final other = NotificationActionRouter(
      () => _RejectingRepository(),
      onRequestClosed: closed.add,
    );
    expect(await other.handle(a('EXIT_STAY', req: 'old')), isTrue);
    expect(closed, ['r9']);
  });

  test('handleAll returns the uids that are done', () async {
    repo.offline = false;
    final done = await router.handleAll([
      const NotificationAction(action: 'REACT_CLOWN', alertId: 'a1', uid: 'u1'),
      const NotificationAction(
        action: 'FRIEND_ACCEPT',
        friendshipId: 'f1',
        uid: 'u2',
      ),
    ]);
    expect(done, ['u1', 'u2']);

    repo.offline = true;
    expect(
      await router.handleAll([
        const NotificationAction(
          action: 'REACT_CLOWN',
          alertId: 'a1',
          uid: 'u3',
        ),
      ]),
      isEmpty,
    );
  });

  test('fromMap reads the native entry', () {
    final n = NotificationAction.fromMap({
      'action': 'EXIT_STAY',
      'request_id': ' r1 ',
      'alert_id': '',
      'uid': 'x',
    })!;
    expect(n.action, 'EXIT_STAY');
    expect(n.requestId, 'r1');
    expect(n.alertId, isNull);
    expect(n.uid, 'x');
    expect(NotificationAction.fromMap({'request_id': 'r1'}), isNull);
    expect(NotificationAction.fromMap('nope'), isNull);
  });

  test('the action ids match the native categories', () {
    expect(
      NotificationActionRouter.reactionFor('REACT_TRY_AGAIN'),
      ReactionKey.tryAgain,
    );
    expect(
      NotificationActionRouter.exitResponseFor('EXIT_RELEASE'),
      ExitResponseKind.release,
    );
    final swift =
        File('ios/Runner/PushNotificationsPlugin.swift').readAsStringSync();
    for (final id in [
      NotificationActionRouter.reactClown,
      NotificationActionRouter.reactSkull,
      NotificationActionRouter.reactSnail,
      NotificationActionRouter.reactTryAgain,
      NotificationActionRouter.exitStay,
      NotificationActionRouter.exitRelease,
      NotificationActionRouter.friendAccept,
      'QUIT_ALERT',
      'EXIT_REQUEST',
      'FRIEND_REQUEST',
    ]) {
      expect(swift, contains('"$id"'), reason: id);
    }
    // Background actions only: no action opens the app.
    expect(swift.contains('.foreground'), isFalse);
  });
}

class _RejectingRepository extends FakeSocialRepository {
  @override
  Future<ExitRequest> respondExitRequest(
    String requestId,
    ExitResponseKind response,
  ) {
    throw const PostgrestException(message: 'request_not_open', code: 'P0001');
  }
}

class _ClosedRepository extends FakeSocialRepository {
  @override
  Future<ExitRequest> respondExitRequest(
    String requestId,
    ExitResponseKind response,
  ) {
    throw const PostgrestException(message: 'request_closed', code: '22023');
  }
}
