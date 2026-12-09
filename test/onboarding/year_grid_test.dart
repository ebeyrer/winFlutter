import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:win_flutter/features/onboarding/welcome_screen.dart';
import 'package:win_flutter/features/onboarding/year_grid.dart';

void main() {
  test('day of year and year length', () {
    expect(YearGrid.dayOfYear(DateTime(2026, 1, 1)), 1);
    expect(YearGrid.dayOfYear(DateTime(2026, 12, 31)), 365);
    expect(YearGrid.dayOfYear(DateTime(2028, 12, 31)), 366);
    expect(YearGrid.daysInYear(2026), 365);
    expect(YearGrid.daysInYear(2028), 366);
    // A local date near a DST change still counts calendar days.
    expect(YearGrid.dayOfYear(DateTime(2026, 3, 9)), 68);
  });

  testWidgets('welcome screen shows the real day count and both paths',
      (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => WelcomeScreen(now: DateTime(2026, 12, 8)),
        ),
        GoRoute(
          path: '/auth',
          builder: (_, state) =>
              Text('auth ${state.uri.queryParameters['mode']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );

    expect(find.text('Every day is a W or an L.'), findsOneWidget);
    expect(find.text('Day 342 of 365. 23 left to win.'), findsOneWidget);
    expect(find.bySemanticsLabel('Day 342 of 365'), findsOneWidget);

    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('auth signup'), findsOneWidget);
  });
}
