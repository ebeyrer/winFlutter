import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/social/ui/alert_detail_screen.dart';

Future<void> _pump(WidgetTester tester, {required bool expired}) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Scaffold(
          body: Center(
            // A narrow column, like an iPhone SE with padding.
            child: SizedBox(
              width: 200,
              child: PhotoMissingRow(expired: expired),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final expired in [true, false]) {
    final label = expired ? 'Photo expired' : 'Photo unavailable';
    testWidgets('"$label" wraps at 2x text instead of overflowing',
        (tester) async {
      await _pump(tester, expired: expired);
      expect(tester.takeException(), isNull);
      expect(find.text(label), findsOneWidget);
      // The label wraps onto more than one line in the narrow width.
      final textHeight = tester.getSize(find.text(label)).height;
      final lineHeight = tester
          .renderObject<RenderParagraph>(find.text(label))
          .preferredLineHeight;
      expect(textHeight, greaterThan(lineHeight));
    });
  }
}
