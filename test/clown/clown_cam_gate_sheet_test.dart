import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/clown/clown_lens.dart';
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

  testWidgets('uses the ARKit lens when the phone supports it',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    const channel = MethodChannel('test/clown_lens');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isSupported') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var cameraCalls = 0;
    final lens = ClownLens(channel: channel, isIOS: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClownCamGateSheet(
            clownLens: lens,
            loadCameras: () async {
              cameraCalls++;
              return const <CameraDescription>[];
            },
            lensViewBuilder: (_) => const ColoredBox(
              key: ValueKey('lens-view'),
              color: Colors.black,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The lens replaces the camera plugin.
    expect(find.byKey(const ValueKey('lens-view')), findsOneWidget);
    expect(cameraCalls, 0);
    // No face yet: guidance, and the photo cannot be taken.
    expect(find.text(ClownCamGateSheet.noFaceText), findsOneWidget);
    FilledButton takeButton() => tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Take photo and end'),
        );
    expect(takeButton().onPressed, isNull);

    // The native lens tells the sheet about the face.
    lens.faceFound.value = true;
    await tester.pump();
    expect(find.text('Face found'), findsOneWidget);
    expect(takeButton().onPressed, isNotNull);

    // The face leaves the frame: the button waits again.
    lens.faceFound.value = false;
    await tester.pump();
    expect(takeButton().onPressed, isNull);
    lens.faceFound.value = true;
    await tester.pump();

    // A lens error shows the error state.
    lens.onError!('Camera access was denied.');
    await tester.pump();
    expect(find.text('Camera not available.'), findsOneWidget);
    expect(find.byKey(const ValueKey('lens-view')), findsNothing);
  });

  test('ClownLens is not supported off iOS', () async {
    final lens = ClownLens(isIOS: false);
    expect(await lens.isSupported(), isFalse);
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
