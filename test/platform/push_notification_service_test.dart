import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:win_flutter/platform/deep_link/deep_link_handler.dart';
import 'package:win_flutter/platform/push/push_notification_service.dart';

const _channel = MethodChannel('win_flutter/push_notifications');

/// Sends a call from native to Dart, as the iOS plugin does.
Future<void> _fromNative(String method, Object? args) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late List<String> calls;

  void mockNative(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) {
      calls.add(call.method);
      return handler(call);
    });
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    calls = [];
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  PushNotificationService service() =>
      container.read(pushNotificationServiceProvider);

  group('requestAlertPermission', () {
    test('returns_true_when_user_allows', () async {
      mockNative((_) async => true);
      expect(await service().requestAlertPermission(), isTrue);
      expect(calls, ['requestAlertPermission']);
    });

    test('returns_false_when_user_denies', () async {
      mockNative((_) async => false);
      expect(await service().requestAlertPermission(), isFalse);
    });

    test('returns_false_when_native_returns_null', () async {
      mockNative((_) async => null);
      expect(await service().requestAlertPermission(), isFalse);
    });

    test('returns_false_on_missing_plugin', () async {
      mockNative((_) async => throw MissingPluginException());
      expect(await service().requestAlertPermission(), isFalse);
    });

    test('returns_false_on_platform_error', () async {
      mockNative((_) async => throw PlatformException(code: 'x'));
      expect(await service().requestAlertPermission(), isFalse);
    });

    test('returns_false_on_android_without_native_call', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      mockNative((_) async => true);
      expect(await service().requestAlertPermission(), isFalse);
      expect(calls, isEmpty);
    });
  });

  group('notification tap', () {
    Future<void> startService({String? coldStartRoute}) async {
      mockNative((call) async {
        if (call.method == 'getPendingNotificationRoute') return coldStartRoute;
        return null;
      });
      await service().init();
    }

    test('tap_sets_pending_route', () async {
      await startService();
      await _fromNative('onNotificationTap', {'route': '/social/alerts/a1'});
      expect(container.read(pendingDeepLinkRouteProvider), '/social/alerts/a1');
    });

    test('invalid_routes_are_ignored', () async {
      await startService();
      for (final args in <Object?>[
        {'route': ''},
        {'route': 'social/friends'},
        {'route': 42},
        {'other': '/x'},
        null,
      ]) {
        await _fromNative('onNotificationTap', args);
        expect(container.read(pendingDeepLinkRouteProvider), isNull);
      }
    });

    test('cold_start_route_is_read_once_on_init', () async {
      await startService(coldStartRoute: '/social/friends');
      expect(container.read(pendingDeepLinkRouteProvider), '/social/friends');
      expect(calls.where((c) => c == 'getPendingNotificationRoute').length, 1);
    });

    test('invalid_cold_start_route_is_ignored', () async {
      await startService(coldStartRoute: 'friends');
      expect(container.read(pendingDeepLinkRouteProvider), isNull);
    });

    test('no_cold_start_route_leaves_provider_empty', () async {
      await startService();
      expect(container.read(pendingDeepLinkRouteProvider), isNull);
    });
  });

  test('remote_focus_command_path_is_unchanged', () async {
    mockNative((_) async => null);
    await service().init();
    await _fromNative('onRemoteFocusCommand', {'commandId': 'c-1'});
    expect(container.read(pendingRemoteFocusCommandIdProvider), 'c-1');
    expect(container.read(pendingDeepLinkRouteProvider), isNull);
  });
}
