import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/app/theme.dart';
import 'package:win_flutter/ui/components/empty_state_card.dart';

Widget _host(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    theme: themeFor(AppThemeMode.values.first, Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  group('EmptyState', () {
    testWidgets('primary emphasis uses a filled button', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(EmptyState(
        icon: Icons.flag_outlined,
        title: 'Title',
        description: 'Description',
        ctaLabel: 'Add',
        onCtaPressed: () => taps++,
      ),),);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      expect(taps, 1);
    });

    testWidgets('secondary emphasis uses an outlined button', (tester) async {
      await tester.pumpWidget(_host(EmptyState(
        icon: Icons.flag_outlined,
        title: 'Title',
        description: 'Description',
        ctaLabel: 'Add',
        emphasis: EmptyStateEmphasis.secondary,
        onCtaPressed: () {},
      ),),);
      await tester.pumpAndSettle();
      expect(find.byType(FilledButton), findsNothing);
      expect(find.text('Add'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('Add'),
          matching: find.byWidgetPredicate((w) => w is OutlinedButton),
        ),
        findsOneWidget,
      );
    });

    testWidgets('fades in, and keeps semantics during the fade',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(const EmptyState(
        icon: Icons.flag_outlined,
        title: 'Nothing yet',
        description: 'Description',
      ),),);
      final opacity = tester.widget<Opacity>(
        find.descendant(
          of: find.byType(EntranceMotion),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, lessThan(1));
      expect(find.bySemanticsLabel('Nothing yet'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Opacity>(find.descendant(
              of: find.byType(EntranceMotion),
              matching: find.byType(Opacity),
            ),)
            .opacity,
        1,
      );
      handle.dispose();
    });

    testWidgets('shows at once with reduce motion', (tester) async {
      await tester.pumpWidget(_host(
        const EmptyState(
          icon: Icons.flag_outlined,
          title: 'Nothing yet',
          description: 'Description',
        ),
        reduceMotion: true,
      ),);
      expect(
        find.descendant(
          of: find.byType(EntranceMotion),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
    });

    testWidgets('a preview replaces the icon, and its slots call onTap',
        (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(EmptyState(
        icon: Icons.flag_outlined,
        title: 'Pick 1–3 Must-Wins',
        description: 'Description',
        preview: GhostSlots(onTap: () => taps++),
      ),),);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.flag_outlined), findsNothing);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await tester.tap(find.text('2'));
      expect(taps, 1);
    });
  });
}
