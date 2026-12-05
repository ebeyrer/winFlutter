import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:win_flutter/app/app.dart';
import 'package:win_flutter/app/router.dart';
import 'package:win_flutter/app/theme.dart' show sharedPreferencesProvider;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/platform/deep_link/deep_link_handler.dart';

Future<(ProviderContainer, GoRouter)> _pump(
  WidgetTester tester, {
  String? preset,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    initialLocation: '/today',
    routes: [
      GoRoute(path: '/today', builder: (_, __) => const Text('today')),
      GoRoute(
        path: '/social/alerts/:id',
        builder: (_, s) => Text('alert ${s.pathParameters['id']}'),
      ),
    ],
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      routerProvider.overrideWithValue(router),
    ],
  );
  addTearDown(container.dispose);
  if (preset != null) {
    container.read(pendingDeepLinkRouteProvider.notifier).state = preset;
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const AppRoot()),
  );
  await tester.pumpAndSettle();
  return (container, router);
}

void main() {
  testWidgets('route_set_before_app_root_is_opened_and_cleared',
      (tester) async {
    final (container, _) = await _pump(tester, preset: '/social/alerts/a1');

    expect(find.text('alert a1'), findsOneWidget);
    expect(container.read(pendingDeepLinkRouteProvider), isNull);
  });

  testWidgets('route_set_after_app_root_is_opened', (tester) async {
    final (container, _) = await _pump(tester);
    expect(find.text('today'), findsOneWidget);

    container.read(pendingDeepLinkRouteProvider.notifier).state =
        '/social/alerts/b2';
    await tester.pumpAndSettle();

    expect(find.text('alert b2'), findsOneWidget);
  });

  testWidgets('no_pending_route_keeps_the_initial_location', (tester) async {
    await _pump(tester);
    expect(find.text('today'), findsOneWidget);
  });
}
