import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/clown/clown_mask_painter.dart';
import 'package:win_flutter/features/clown/face_geometry.dart';

const _face = FaceGeometry(
  bounds: Rect.fromLTWH(0.2, 0.25, 0.6, 0.5),
  leftEye: Offset(0.38, 0.42),
  rightEye: Offset(0.62, 0.44),
  nose: Offset(0.5, 0.52),
  roll: 0.08,
  outerLips: [
    Offset(0.4, 0.62),
    Offset(0.5, 0.6),
    Offset(0.6, 0.62),
    Offset(0.5, 0.66),
  ],
  imageWidth: 480,
  imageHeight: 640,
);

void _paint(ClownMaskPainter painter, {Size size = const Size(300, 400)}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, size);
  recorder.endRecording().dispose();
}

void main() {
  group('ClownMaskPainter.paint', () {
    test('paints without a face', () {
      expect(
          () => _paint(ClownMaskPainter(null, mirror: false)), returnsNormally,);
    });

    test('paints with a face', () {
      expect(() => _paint(ClownMaskPainter(_face, mirror: false)),
          returnsNormally,);
    });

    test('paints with a face and mirror', () {
      expect(
          () => _paint(ClownMaskPainter(_face, mirror: true)), returnsNormally,);
    });

    test('paints with a caption', () {
      expect(
        () => _paint(
          ClownMaskPainter(
            _face,
            mirror: false,
            caption: 'QUIT 12 MIN EARLY · Dec 8',
            captionStyle: const TextStyle(fontFamily: 'Roboto'),
          ),
          size: const Size(1080, 1440),
        ),
        returnsNormally,
      );
    });

    test('paints a face with no lips', () {
      const noLips = FaceGeometry(
        bounds: Rect.fromLTWH(0.2, 0.25, 0.6, 0.5),
        leftEye: Offset(0.38, 0.42),
        rightEye: Offset(0.62, 0.42),
        nose: Offset(0.5, 0.52),
      );
      expect(() => _paint(ClownMaskPainter(noLips, mirror: true)),
          returnsNormally,);
    });

    test('ignores an empty size', () {
      expect(
        () => _paint(ClownMaskPainter(_face, mirror: false), size: Size.zero),
        returnsNormally,
      );
    });
  });

  group('ClownMaskPainter.toCanvas', () {
    const size = Size(200, 400);

    test('maps without mirror', () {
      expect(
        ClownMaskPainter.toCanvas(const Offset(0.25, 0.5), size, mirror: false),
        const Offset(50, 200),
      );
      expect(
        ClownMaskPainter.toCanvas(Offset.zero, size, mirror: false),
        Offset.zero,
      );
    });

    test('flips x with mirror', () {
      expect(
        ClownMaskPainter.toCanvas(const Offset(0.25, 0.5), size, mirror: true),
        const Offset(150, 200),
      );
      expect(
        ClownMaskPainter.toCanvas(Offset.zero, size, mirror: true),
        const Offset(200, 0),
      );
    });
  });

  test('shouldRepaint compares the face and the caption', () {
    final a = ClownMaskPainter(_face, mirror: true);
    expect(a.shouldRepaint(ClownMaskPainter(_face, mirror: true)), isFalse);
    expect(a.shouldRepaint(ClownMaskPainter(null, mirror: true)), isTrue);
    expect(
      a.shouldRepaint(ClownMaskPainter(_face, mirror: true, caption: 'X')),
      isTrue,
    );
  });
}
