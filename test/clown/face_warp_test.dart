import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/clown/face_geometry.dart';
import 'package:win_flutter/features/clown/face_warp.dart';

const _face = FaceGeometry(
  bounds: Rect.fromLTWH(0.25, 0.25, 0.5, 0.5),
  leftEye: Offset(0.4, 0.45),
  rightEye: Offset(0.6, 0.45),
  nose: Offset(0.5, 0.55),
);

const _size = Size(400, 400);

const _bigEyes = FaceWarp(eyeScale: 0.85);
const _alien = FaceWarp(eyeScale: 1.2, slim: 0.22);

void main() {
  group('FaceWarpField', () {
    test('an identity warp does not move points', () {
      final field = FaceWarpField(
        const FaceWarp(),
        _face,
        imageSize: _size,
        mirror: false,
      );
      expect(field.apply(const Offset(160, 180)), const Offset(160, 180));
    });

    test('big eyes push points near an eye away from the eye', () {
      final field = FaceWarpField(
        _bigEyes,
        _face,
        imageSize: _size,
        mirror: false,
      );
      final (eye, _) = field.eyes;
      expect(eye, const Offset(160, 180));

      // The eye center does not move.
      expect(field.apply(eye), eye);

      // A near point moves out along the same line.
      final p = eye + const Offset(10, 0);
      final q = field.apply(p);
      expect(q.dy, closeTo(eye.dy, 1e-9));
      expect(q.dx, greaterThan(p.dx));

      // A point outside the eye area (radius 0.48 * 80 px) does not move.
      final far = eye + const Offset(0, -60);
      expect(field.apply(far), far);
    });

    test('the bulge does not fold the mesh', () {
      for (final filter in [_bigEyes, _alien]) {
        final field = FaceWarpField(
          filter,
          _face,
          imageSize: _size,
          mirror: false,
        );
        final (eye, _) = field.eyes;
        var last = -1.0;
        for (var d = 0.0; d <= 60; d += 0.5) {
          final q = field.apply(eye + Offset(0, -d));
          final dist = (q - eye).distance;
          expect(dist, greaterThanOrEqualTo(last), reason: '$filter at $d');
          last = dist;
        }
      }
    });

    test('alien moves the jaw to the center line', () {
      final field = FaceWarpField(
        _alien,
        _face,
        imageSize: _size,
        mirror: false,
      );
      // A cheek point below and to the left of the nose.
      const cheek = Offset(140, 250);
      final q = field.apply(cheek);
      expect(q.dx, greaterThan(cheek.dx));
      expect(q.dx, lessThan(200));
      // Points above the eyes do not move.
      expect(field.apply(const Offset(140, 120)), const Offset(140, 120));
    });

    test('mirror flips the face points in x', () {
      final field = FaceWarpField(
        _bigEyes,
        _face,
        imageSize: _size,
        mirror: true,
      );
      final (a, b) = field.eyes;
      expect((a - const Offset(240, 180)).distance, lessThan(1e-9));
      expect((b - const Offset(160, 180)).distance, lessThan(1e-9));
      expect((field.nose - const Offset(200, 220)).distance, lessThan(1e-9));
    });
  });

  test('warpMeshData has a full grid of triangles', () {
    final field = FaceWarpField(
      _bigEyes,
      _face,
      imageSize: _size,
      mirror: false,
    );
    final data = warpMeshData(field, _size, columns: 4, rows: 3);
    expect(data.positions.length, 5 * 4 * 2);
    expect(data.textureCoordinates.length, 5 * 4 * 2);
    expect(data.indices.length, 4 * 3 * 6);
    // The corners of the image do not move.
    expect(data.positions[0], 0);
    expect(data.positions[1], 0);
    expect(data.positions[data.positions.length - 2], 400);
    expect(data.positions[data.positions.length - 1], 400);
  });

  testWidgets('paintWarpedImage changes the pixels at the eye',
      (tester) async {
    await tester.runAsync(() async {
      final source = await _syntheticFace();
      final plain = await _render(source, null);
      final warped = await _render(source, _bigEyes);

      // A point just outside the dark pupil (radius 8 px at x 160, y 180).
      // The bulge makes the pupil larger, so the point gets dark.
      final plainPx = await _pixel(plain, 160 + 11, 180);
      final warpedPx = await _pixel(warped, 160 + 11, 180);
      expect(plainPx, greaterThan(200));
      expect(warpedPx, lessThan(100));

      // A corner pixel does not change.
      expect(await _pixel(warped, 5, 5), await _pixel(plain, 5, 5));

      final out = Platform.environment['FACE_WARP_DEMO_DIR'];
      if (out != null) {
        final demos = {'plain': null, 'bigEyes': _bigEyes, 'alien': _alien};
        for (final MapEntry(:key, :value) in demos.entries) {
          final img = await _render(source, value);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/face_warp_$key.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        }
      }
    });
  });
}

/// A simple face: a skin oval, two eyes with pupils, a nose and a mouth.
Future<ui.Image> _syntheticFace() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & _size, Paint()..color = Colors.white);
  canvas.drawOval(
    Rect.fromCenter(center: const Offset(200, 210), width: 200, height: 220),
    Paint()..color = const Color(0xFFF2C9A0),
  );
  for (final x in [160.0, 240.0]) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, 180), width: 44, height: 26),
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(Offset(x, 180), 8, Paint()..color = Colors.black);
  }
  canvas.drawCircle(const Offset(200, 220), 9, Paint()..color = Colors.brown);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(200, 265), width: 70, height: 14),
      const Radius.circular(7),
    ),
    Paint()..color = Colors.red,
  );
  // Grid lines show the shape change.
  final line = Paint()
    ..color = const Color(0x33000000)
    ..strokeWidth = 1;
  for (var i = 0; i <= 400; i += 20) {
    canvas.drawLine(Offset(i.toDouble(), 0), Offset(i.toDouble(), 400), line);
    canvas.drawLine(Offset(0, i.toDouble()), Offset(400, i.toDouble()), line);
  }
  return recorder.endRecording().toImage(400, 400);
}

Future<ui.Image> _render(ui.Image source, FaceWarp? warp) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  paintWarpedImage(
    canvas,
    source,
    Offset.zero & _size,
    face: _face,
    warp: warp,
    mirror: false,
  );
  return recorder.endRecording().toImage(400, 400);
}

/// Returns the red channel of one pixel (0..255).
Future<int> _pixel(ui.Image image, int x, int y) async {
  final data = await image.toByteData();
  return data!.getUint8((y * image.width + x) * 4);
}
