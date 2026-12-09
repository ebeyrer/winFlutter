import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/opener/app_opener.dart';

Widget _app({bool enabled = true, bool reducedMotion = false}) {
  return ProviderScope(
    overrides: [appOpenerEnabledProvider.overrideWithValue(enabled)],
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reducedMotion),
        child: AppOpener(
          now: DateTime(2026, 12, 9),
          child: const Scaffold(body: Text('Today screen')),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the opener shows the day, then goes', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Day 343 of 365'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);

    await tester.pump(AppOpener.duration);
    await tester.pumpAndSettle();

    expect(find.text('Day 343 of 365'), findsNothing);
    expect(find.text('Today screen'), findsOneWidget);
  });

  testWidgets('a tap skips to the end', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byType(AppOpener));
    // The fade-out is the last 14% of the timeline.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Day 343 of 365'), findsNothing);
  });

  testWidgets('reduced motion shortens the opener', (tester) async {
    await tester.pumpWidget(_app(reducedMotion: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Day 343 of 365'), findsOneWidget);

    await tester.pump(AppOpener.reducedMotionDuration);
    await tester.pumpAndSettle();
    expect(find.text('Day 343 of 365'), findsNothing);
  });

  testWidgets('a disabled opener shows the app at once', (tester) async {
    await tester.pumpWidget(_app(enabled: false));
    expect(find.text('Day 343 of 365'), findsNothing);
    expect(find.text('Today screen'), findsOneWidget);
  });

  testWidgets('the app keeps its state when the opener ends', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appOpenerEnabledProvider.overrideWithValue(true)],
        child: MaterialApp(
          home: AppOpener(
            now: DateTime(2026, 12, 9),
            child: const Scaffold(body: _Counter()),
          ),
        ),
      ),
    );
    final before = tester.state<_CounterState>(find.byType(_Counter));

    await tester.pump(AppOpener.duration);
    await tester.pumpAndSettle();

    expect(find.text('Day 343 of 365'), findsNothing);
    expect(tester.state<_CounterState>(find.byType(_Counter)), same(before));
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  Widget build(BuildContext context) => const Text('Today screen');
}
