import 'dart:async';
import '../ui_audit/audit_harness.dart';
import 'package:win_flutter/platform/shortcuts/app_shortcuts.dart';
import 'package:win_flutter/ui/desktop_nav_shell.dart';
import 'package:win_flutter/app/auth.dart';
import 'package:win_flutter/platform/notifications/notification_service.dart';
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
  String? notification,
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
  container.read(pendingNotificationRouteProvider.notifier).state =
      notification;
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
  testWidgets('an auth refresh keeps the note editor open', (tester) async {
    final auth = StreamController<AuthState>();
    addTearDown(auth.close);
    await tester.pumpWidget(
      await auditScope(
        overrides: [
          authStateProvider.overrideWith((_) => auth.stream),
        ],
      ),
    );
    auth.add(const AuthState.signedIn(isDemo: true));
    await settle(tester);
    await goTo(tester, '/settings/notes/new');
    await settle(tester);
    final c = ProviderScope.containerOf(
      tester.element(find.byType(AppRoot)),
      listen: false,
    );
    final router = c.read(routerProvider);
    expect(router.state.uri.path, '/settings/notes/new');
    auth.add(const AuthState.signedIn(isDemo: true, displayName: 'Changed'));
    await settle(tester);
    expect(c.read(routerProvider), same(router));
    expect(router.state.uri.path, '/settings/notes/new');
  });

  testWidgets('every registered shortcut has an action above standalone routes',
      (tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, __) => const Text('page'))],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          builder: (_, child) =>
              DesktopShortcuts(router: router, child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.text('page'));
    for (final intent in AppShortcuts.shortcuts.values) {
      expect(
        Actions.maybeFind<Intent>(context, intent: intent),
        isNotNull,
        reason: intent.toString(),
      );
    }
    Actions.invoke(context, const NewMustWinIntent());
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '!',
    );
  });

  test('same account refresh preserves router and identity', () async {
    SharedPreferences.setMockInitialValues({});
    final stream = StreamController<AuthState>(sync: true);
    addTearDown(stream.close);
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider
            .overrideWithValue(await SharedPreferences.getInstance()),
        authStateProvider.overrideWith((_) => stream.stream),
      ],
    );
    addTearDown(c.dispose);
    c.listen(authStateProvider, (_, __) {});
    final router = c.read(routerProvider);
    for (var i = 0; i < 2; i++) {
      stream.add(
        AuthState.signedIn(
          isDemo: false,
          userId: 'a',
          displayName: 'name$i',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.read(routerProvider), same(router));
      expect(c.read(authIdentityProvider)?.userId, 'a');
    }
  });

  testWidgets('cold notification clears and identical warm tap works',
      (tester) async {
    const path = '/social/alerts/a1';
    final (c, router) = await _pump(tester, notification: path);
    expect(find.text('alert a1'), findsOneWidget);
    expect(c.read(pendingNotificationRouteProvider), isNull);
    router.go('/today');
    await tester.pumpAndSettle();
    c.read(pendingNotificationRouteProvider.notifier).state = path;
    await tester.pumpAndSettle();
    expect(find.text('alert a1'), findsOneWidget);
  });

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
