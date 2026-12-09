import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/clown/face_warp.dart';
import 'package:win_flutter/ui/components/clown_cam_gate_sheet.dart';

void main() {
  testWidgets('shows the error state with Retry when no camera exists',
      (tester) async {
    // Use a phone size, so the sheet fits on the screen.
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    var calls = 0;
    Future<List<CameraDescription>> noCameras() async {
      calls++;
      return const <CameraDescription>[];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClownCamGateSheet(loadCameras: noCameras),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Clown check'), findsOneWidget);
    expect(find.text('Camera not available.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Move your face into the frame'), findsNothing);
    expect(calls, 1);

    // The photo button stays off without a camera.
    final takeButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Take photo and end'),
    );
    expect(takeButton.onPressed, isNull);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('the filter picker shows all filters and selects one',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClownCamGateSheet(
            loadCameras: () async => const <CameraDescription>[],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final f in CameraFilter.values) {
      expect(find.text(f.label), findsOneWidget);
    }
    SegmentedButton<CameraFilter> picker() =>
        tester.widget(find.byType(SegmentedButton<CameraFilter>));
    expect(picker().selected, {CameraFilter.clown});

    await tester.tap(find.text('Big eyes'));
    await tester.pumpAndSettle();
    expect(picker().selected, {CameraFilter.bigEyes});
  });

  test('caption text', () {
    final day = DateTime(2026, 12, 8, 10);
    expect(
      ClownCamGateSheet.captionFor(12, day),
      'QUIT 12 MIN EARLY · Dec 8',
    );
    expect(ClownCamGateSheet.captionFor(null, day), 'QUIT EARLY · Dec 8');
  });
}
