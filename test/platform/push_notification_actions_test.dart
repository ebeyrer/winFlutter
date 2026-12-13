import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

import '../social/fake_social_repository.dart';

const _channel = MethodChannel('win_flutter/push_notifications');

/// Sends a call from native to Dart. Returns the decoded Dart answer.
Future<Object?> _fromNative(String method, Object? args) async {
  Object? answer;
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
    (data) {
      if (data != null) {
        answer = const StandardMethodCodec().decodeEnvelope(data);
      }
    },
  );
  return answer;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late FakeSocialRepository repo;
  late List<MethodCall> calls;
  late List<Object?> pending;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls = [];
    pending = [];
    repo = FakeSocialRepository(
      me: const Profile(
        userId: 'me',
        username: 'me',
        displayName: null,
        discoverableByEmail: true,
      ),
    );
    container = ProviderContainer(
      overrides: [socialRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'getPendingNotificationActions':
          return pending;
        case 'startCallObserver':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  PushNotificationService service() =>
      container.read(pushNotificationServiceProvider);

  test('drain sends the queued actions and clears the done ones', () async {
    pending = [
      {'action': 'REACT_TRY_AGAIN', 'alert_id': 'a1', 'uid': 'q1'},
      {'action': 'FRIEND_ACCEPT', 'friendship_id': 'f1', 'uid': 'q2'},
    ];
    await service().drainPendingNotificationActions();

    expect(repo.calls, ['react:a1:try_again', 'respond:f1:true']);
    final clear = calls.singleWhere(
      (c) => c.method == 'clearPendingNotificationActions',
    );
    expect((clear.arguments as Map)['uids'], ['q1', 'q2']);
  });

  test('drain keeps the actions when offline', () async {
    pending = [
      {'action': 'REACT_CLOWN', 'alert_id': 'a1', 'uid': 'q1'},
    ];
    repo.offline = true;
    await service().drainPendingNotificationActions();
    expect(
      calls.where((c) => c.method == 'clearPendingNotificationActions'),
      isEmpty,
    );
  });

  test('a live action goes to the repository and answers true', () async {
    await service().init();
    final req = await repo.requestExit('s1', ExitRequestKind.talkDown);
    repo.calls.clear();

    final answer = await _fromNative('onNotificationAction', {
      'action': 'EXIT_STAY',
      'request_id': req.id,
      'uid': 'q9',
    });

    expect(repo.calls, ['respondExit:${req.id}:stay']);
    expect(answer, isTrue);
  });

  test('call state changes reach the stream', () async {
    await service().init();
    final states = <bool>[];
    final sub = service().callStateChanges.listen(states.add);
    addTearDown(sub.cancel);

    expect(await service().startCallObserver(), isTrue);
    await _fromNative('onCallStateChanged', {'active': true});
    await _fromNative('onCallStateChanged', {'active': false});
    await pumpEventQueue();

    expect(states, [true, false]);
    await service().stopCallObserver();
    expect(calls.map((c) => c.method), contains('stopCallObserver'));
  });
}
