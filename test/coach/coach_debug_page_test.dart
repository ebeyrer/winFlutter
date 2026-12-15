import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/coach/debug/coach_debug_page.dart';

Future<void> _pump(
  WidgetTester tester, {
  String? persona,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.binding.setSurfaceSize(const Size(430, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        theme: themeFor(AppThemeMode.slate, brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: CoachDebugPage(initialPersonaKey: persona),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('coachDebugAvailable', () {
    test('debug builds', () {
      expect(
        coachDebugAvailable(demoMode: false, debug: true, release: false),
        isTrue,
      );
    });

    test('demo mode in a profile build', () {
      expect(
        coachDebugAvailable(demoMode: true, debug: false, release: false),
        isTrue,
      );
    });

    test('never in release, even in demo mode', () {
      expect(
        coachDebugAvailable(demoMode: true, debug: false, release: true),
        isFalse,
      );
      expect(
        coachDebugAvailable(demoMode: false, debug: false, release: false),
        isFalse,
      );
    });
  });

  testWidgets('renders the first persona plan', (tester) async {
    await _pump(tester);
    expect(find.text('Coach (heuristic)'), findsOneWidget);
    expect(find.text('Write project brief'), findsNWidgets(2));
    expect(find.text('Must-Wins (3/3)'), findsOneWidget);
    expect(find.textContaining('No history yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches persona on tap', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('persona-over_planner')));
    await tester.pumpAndSettle();
    expect(find.text('Must-Wins (2/3)'), findsOneWidget);
    expect(find.text('Big task 1'), findsNWidgets(2));
    expect(find.text('+11'), findsWidgets, reason: 'citations are collapsed');
  });

  testWidgets('opens on the requested persona, dark and text scale 1.3',
      (tester) async {
    await _pump(
      tester,
      persona: 'busy_calendar',
      brightness: Brightness.dark,
      textScale: 1.3,
    );
    expect(find.text('Write the design doc'), findsWidgets);
    expect(find.textContaining('16:30-18:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty sections show a message', (tester) async {
    await _pump(tester, persona: 'nothing_open');
    expect(find.text('No open tasks.'), findsOneWidget);
    expect(find.text('No block fits in the free time.'), findsOneWidget);
  });
}
