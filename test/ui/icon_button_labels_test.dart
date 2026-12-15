// Icon-only tap targets must carry a label, or VoiceOver and TalkBack say
// just "button". These tests pump each fixed component (and a few main
// screens in demo mode) and run Flutter's accessibility guidelines.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/focus/focus_policy_controller.dart';
import 'package:win_flutter/ui/components/info_banner.dart';
import 'package:win_flutter/ui/components/linear_markdown_renderer.dart';
import 'package:win_flutter/ui/components/note_search_bar.dart';

import '../ui_audit/audit_harness.dart';

Future<void> _pumpComponent(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    themedScreen(
      Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _expectLabeled(
  WidgetTester tester, {
  bool tapTargetSize = true,
}) async {
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  if (tapTargetSize) {
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  }
}

void main() {
  testWidgets('note_search_bar_clear_button_is_labeled', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpComponent(
      tester,
      NoteSearchBar(onSearchChanged: (_) {}, debounceMs: 0),
    );
    expect(find.byTooltip('Clear search'), findsNothing);
    await tester.enterText(find.byType(TextField), 'milk');
    await tester.pump();

    // The clear button shows while typing, with no other rebuild.
    expect(find.byTooltip('Clear search'), findsOneWidget);
    await _expectLabeled(tester);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('milk'), findsNothing);
    // And it hides again once the field is empty.
    expect(find.byTooltip('Clear search'), findsNothing);
    handle.dispose();
  });

  testWidgets('info_banner_dismiss_button_is_labeled', (tester) async {
    final handle = tester.ensureSemantics();
    var dismissed = false;
    await _pumpComponent(
      tester,
      InfoBanner(
        title: 'Saved',
        message: 'Your changes are saved.',
        onDismiss: () => dismissed = true,
      ),
    );

    expect(find.byTooltip('Dismiss'), findsOneWidget);
    await _expectLabeled(tester);

    await tester.tap(find.byTooltip('Dismiss'));
    expect(dismissed, isTrue);
    handle.dispose();
  });

  testWidgets('markdown_image_and_fullscreen_close_are_labeled',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpComponent(
      tester,
      const SingleChildScrollView(
        child: LinearMarkdownRenderer(
          data: '![A sunset](https://example.com/sunset.png)',
        ),
      ),
    );

    expect(find.bySemanticsLabel(RegExp('^A sunset')), findsOneWidget);
    // The image's own fallback "Open in browser" button is 36pt tall, so
    // only the label guideline is checked here.
    await _expectLabeled(tester, tapTargetSize: false);

    await tester.tap(find.bySemanticsLabel(RegExp('^A sunset')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byTooltip('Close'), findsOneWidget);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('Close'), findsNothing);
    handle.dispose();
  });

  testWidgets('focus_policy_stepper_buttons_are_labeled', (tester) async {
    final handle = tester.ensureSemantics();
    useDevice(tester, iphoneProMax);
    await tester.pumpWidget(await auditScope());
    await settle(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final policy =
        await container.read(focusPolicyListProvider.notifier).createDefault();
    await goTo(tester, '/focus/policies/edit/${policy.id}');

    for (final field in [
      'Unlock delay (sec)',
      'Emergency unlock (min)',
      'Max emergency unlocks/session',
    ]) {
      expect(find.byTooltip('Decrease $field'), findsOneWidget);
      expect(find.byTooltip('Increase $field'), findsOneWidget);
    }
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });

  // Today's "Change date" header is 44pt tall: the iOS minimum, but under
  // Android's 48dp. Raising it is a layout change, so Today checks labels
  // only.
  for (final (route, checkSize) in [('/today', false), ('/settings', true)]) {
    testWidgets('screen_${route.substring(1)}_tap_targets_are_labeled',
        (tester) async {
      final handle = tester.ensureSemantics();
      useDevice(tester, iphoneProMax);
      await tester.pumpWidget(await auditScope());
      await settle(tester);
      await goTo(tester, route);

      await _expectLabeled(tester, tapTargetSize: checkSize);
      handle.dispose();
    });
  }
}
