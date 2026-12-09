import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:win_flutter/app/theme.dart';

import 'package:win_flutter/data/social/social_models.dart';
import 'package:win_flutter/data/social/social_providers.dart';
import 'package:win_flutter/features/social/ui/alert_detail_screen.dart';
import 'package:win_flutter/features/social/ui/alerts_screen.dart';
import 'package:win_flutter/features/social/ui/friends_screen.dart';
import 'package:win_flutter/features/social/ui/username_screen.dart';

import 'fake_social_repository.dart';

const _evan = Profile(
  userId: 'evan-id',
  username: 'evan',
  displayName: null,
  discoverableByEmail: true,
);

QuitAlert _alert() => QuitAlert(
      id: 'a1',
      sessionId: 's-a1',
      owner: _evan,
      kind: AlertKind.earlyExit,
      minutesLeft: 10,
      minutesIn: 5,
      taskTitle: 'Write report',
      createdAt: DateTime.now(),
    );

GoRouter _router() => GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(
          path: '/settings',
          builder: (context, _) => Scaffold(
            body: Column(
              children: [
                const Text('settings page'),
                TextButton(
                  onPressed: () => context.push('/social/alerts'),
                  child: const Text('open alerts'),
                ),
                TextButton(
                  onPressed: () => context.push(
                    '/social/username?next=${Uri.encodeComponent('/social/alerts')}',
                  ),
                  child: const Text('open username'),
                ),
              ],
            ),
          ),
        ),
        GoRoute(
          path: '/today',
          builder: (_, __) => const Scaffold(body: Text('today page')),
        ),
        GoRoute(
          path: '/social/username',
          builder: (_, state) =>
              UsernameScreen(next: state.uri.queryParameters['next']),
        ),
        GoRoute(
          path: '/social/friends',
          builder: (_, __) => const FriendsScreen(),
        ),
        GoRoute(
          path: '/social/alerts',
          builder: (_, __) => const AlertsScreen(),
          routes: [
            GoRoute(
              path: ':id',
              builder: (_, state) =>
                  AlertDetailScreen(alertId: state.pathParameters['id']!),
            ),
          ],
        ),
      ],
    );

Future<GoRouter> _pump(WidgetTester tester, FakeSocialRepository repo) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final router = _router();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        socialRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('alert detail back returns to alerts, then to settings',
      (tester) async {
    final repo = FakeSocialRepository(me: _evan, alertList: [_alert()]);
    final router = await _pump(tester, repo);

    await tester.tap(find.text('open alerts'));
    await tester.pumpAndSettle();
    // Alerts is not a root, so it has a back button and no close button.
    expect(find.byTooltip('Close'), findsNothing);

    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDetailScreen), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(AlertsScreen), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('settings page'), findsOneWidget);
  });

  testWidgets('username save goes to next and keeps the origin below',
      (tester) async {
    final repo = FakeSocialRepository();
    final router = await _pump(tester, repo);

    await tester.tap(find.text('open username'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('username_field')), 'evan');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertsScreen), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('settings page'), findsOneWidget);
  });

  testWidgets('friends done on a root screen goes to today', (tester) async {
    final repo = FakeSocialRepository(me: _evan);
    final router = await _pump(tester, repo);
    router.go('/social/friends');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('today page'), findsOneWidget);
  });
}
