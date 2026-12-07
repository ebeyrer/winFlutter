import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/platform/deep_link/deep_link_handler.dart';

const _channel = MethodChannel('win_flutter/deep_link');

ProviderContainer _container() {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void mockNative(Future<Object?> Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, handler);
  }

  tearDown(() => mockNative(null));

  test('initial_route_from_native_becomes_the_pending_route', () async {
    final calls = <String>[];
    mockNative((call) async {
      calls.add(call.method);
      return '/add/sam';
    });
    final container = _container();

    container.read(deepLinkHandlerProvider);
    await Future<void>.delayed(Duration.zero);

    expect(calls, ['getInitialRoute']);
    expect(container.read(pendingDeepLinkRouteProvider), '/add/sam');
  });

  test('no_initial_route_keeps_the_pending_route_empty', () async {
    mockNative((call) async => null);
    final container = _container();

    container.read(deepLinkHandlerProvider);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(pendingDeepLinkRouteProvider), isNull);
  });

  test('missing_native_handler_does_not_throw', () async {
    mockNative(null);
    final container = _container();

    container.read(deepLinkHandlerProvider);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(pendingDeepLinkRouteProvider), isNull);
  });

  test('on_deep_link_call_sets_the_pending_route', () async {
    mockNative((call) async => null);
    final container = _container();
    container.read(deepLinkHandlerProvider);
    await Future<void>.delayed(Duration.zero);

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onDeepLink', {'route': '/add/sam'}),
      ),
      (_) {},
    );

    expect(container.read(pendingDeepLinkRouteProvider), '/add/sam');
  });
}
