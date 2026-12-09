import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'face_geometry.dart';

/// Paints a flat clown mask on a face.
///
/// The mask has a red nose, eye diamonds, a wide red mouth, cheek dots and
/// two hair tufts. It turns with the face and its size follows the eye
/// distance. If [face] is null, the mask uses [FaceGeometry.fallback] (a face
/// in the center of the frame).
///
/// Set [mirror] to true for the front camera preview. The preview shows a
/// mirror image, but the face points are in the true image.
///
/// If [caption] is set, a solid dark band at the bottom shows the caption in
/// bold white capitals.
class ClownMaskPainter extends CustomPainter {
  ClownMaskPainter(
    this.face, {
    required this.mirror,
    this.caption,
    this.captionStyle,
    this.showMask = true,
    this.eyeSize = 1.0,
  });

  final FaceGeometry? face;
  final bool mirror;
  final String? caption;

  /// If false, the painter paints the caption only.
  final bool showMask;

  /// The size of the eye diamonds and their holes. Use a value more than 1
  /// when a warp makes the eyes larger.
  final double eyeSize;

  /// The base style of the caption. The painter uses its font family only.
  final TextStyle? captionStyle;

  static const Color red = Color(0xFFE53935);
  static const Color outline = Color(0xFF1A1A1A);
  static const Color diamond = Color(0xFFFFD600);
  static const Color cheek = Color(0xFFFF4081);
  static const Color hairBlue = Color(0xFF2979FF);
  static const Color hairGreen = Color(0xFF00C853);
  static const Color band = Color(0xFF111111);

  /// Maps a normalized point (top-left origin) to the canvas. If [mirror] is
  /// true, the x value flips.
  @visibleForTesting
  static Offset toCanvas(Offset normalized, Size size, {required bool mirror}) {
    final x = mirror ? 1 - normalized.dx : normalized.dx;
    return Offset(x * size.width, normalized.dy * size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (showMask) _paintMask(canvas, size, face ?? FaceGeometry.fallback);
    final text = caption;
    if (text != null && text.isNotEmpty) _paintCaption(canvas, size, text);
  }

  void _paintMask(Canvas canvas, Size size, FaceGeometry f) {
    Offset map(Offset p) => toCanvas(p, size, mirror: mirror);

    final eyeA = map(f.leftEye);
    final eyeB = map(f.rightEye);
    final s = (eyeB - eyeA).distance;
    if (s <= 0 || !s.isFinite) return;

    // A mirror reverses the direction of turn.
    final angle = mirror ? -f.angle : f.angle;
    final center = map(f.center);
    final nose = map(f.nose);

    // The bounds are in normalized units. Convert the size to canvas units.
    final halfW = f.bounds.width * size.width / 2;
    final halfH = f.bounds.height * size.height / 2;

    Offset rotate(Offset v) {
      final c = math.cos(angle);
      final sn = math.sin(angle);
      return Offset(v.dx * c - v.dy * sn, v.dx * sn + v.dy * c);
    }

    final outlinePaint = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.5, s * 0.035)
      ..strokeJoin = StrokeJoin.round;

    // Hair tufts at the top corners of the face bounds.
    for (final side in [-1.0, 1.0]) {
      final anchor = center + rotate(Offset(side * halfW, -halfH * 0.9));
      _withLocal(canvas, anchor, angle, () {
        final r = s * 0.32;
        final circles = <(Offset, Color)>[
          (Offset(side * r * 0.3, r * 0.6), hairBlue),
          (Offset(side * r * 1.2, -r * 0.1), hairGreen),
          (Offset(side * r * 0.2, -r * 0.8), hairBlue),
        ];
        for (final (o, color) in circles) {
          canvas.drawCircle(o, r, Paint()..color = color);
        }
      });
    }

    // Cheek dots under each eye, a little to the outside.
    final leftEye = eyeA.dx <= eyeB.dx ? eyeA : eyeB;
    final rightEye = eyeA.dx <= eyeB.dx ? eyeB : eyeA;
    final cheekPaint = Paint()..color = cheek;
    canvas.drawCircle(
      leftEye + rotate(Offset(-s * 0.12, s * 0.62)),
      s * 0.14,
      cheekPaint,
    );
    canvas.drawCircle(
      rightEye + rotate(Offset(s * 0.12, s * 0.62)),
      s * 0.14,
      cheekPaint,
    );

    // Mouth: the outer lips, scaled out from the lips center.
    final mouth = _mouthPath(f, map, nose, s, rotate);
    canvas.drawPath(mouth, Paint()..color = red);
    canvas.drawPath(mouth, outlinePaint);

    // Eye diamonds with a hole so that the real eye shows.
    for (final eye in [eyeA, eyeB]) {
      _withLocal(canvas, eye, angle, () {
        canvas.scale(eyeSize);
        final path = Path()
          ..fillType = PathFillType.evenOdd
          ..moveTo(0, -s * 0.5)
          ..lineTo(s * 0.24, 0)
          ..lineTo(0, s * 0.5)
          ..lineTo(-s * 0.24, 0)
          ..close()
          ..addOval(
            Rect.fromCenter(
              center: Offset.zero,
              width: s * 0.3,
              height: s * 0.16,
            ),
          );
        canvas.drawPath(path, Paint()..color = diamond);
        canvas.drawPath(path, outlinePaint);
      });
    }

    // Nose.
    final noseRadius = s * 0.28;
    canvas.drawCircle(nose, noseRadius, Paint()..color = red);
    canvas.drawCircle(nose, noseRadius, outlinePaint);
  }

  Path _mouthPath(
    FaceGeometry f,
    Offset Function(Offset) map,
    Offset nose,
    double s,
    Offset Function(Offset) rotate,
  ) {
    if (f.outerLips.length >= 3) {
      final pts = f.outerLips.map(map).toList();
      var cx = 0.0;
      var cy = 0.0;
      for (final p in pts) {
        cx += p.dx;
        cy += p.dy;
      }
      final c = Offset(cx / pts.length, cy / pts.length);
      final scaled = [for (final p in pts) c + (p - c) * 1.25];
      return Path()..addPolygon(scaled, true);
    }
    // No lips: draw an oval under the nose.
    final c = nose + rotate(Offset(0, s * 0.75));
    return Path()
      ..addPolygon(
        [
          for (var i = 0; i < 24; i++)
            c +
                rotate(
                  Offset(
                    math.cos(i * math.pi / 12) * s * 0.55,
                    math.sin(i * math.pi / 12) * s * 0.175,
                  ),
                ),
        ],
        true,
      );
  }

  /// Runs [draw] in a frame with its origin at [origin], turned by [angle].
  void _withLocal(
      Canvas canvas, Offset origin, double angle, VoidCallback draw,) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.rotate(angle);
    draw();
    canvas.restore();
  }

  void _paintCaption(Canvas canvas, Size size, String text) {
    final bandHeight = math.max(24.0, size.height * 0.1);
    final bandRect =
        Rect.fromLTWH(0, size.height - bandHeight, size.width, bandHeight);
    canvas.drawRect(bandRect, Paint()..color = band);

    final pad = bandHeight * 0.25;
    final maxWidth = math.max(1.0, size.width - pad * 2);
    var fontSize = bandHeight * 0.42;
    TextPainter layout(double fs) => TextPainter(
          text: TextSpan(
            text: text.toUpperCase(),
            style: TextStyle(
              fontFamily: captionStyle?.fontFamily,
              fontFamilyFallback: captionStyle?.fontFamilyFallback,
              fontSize: fs,
              fontWeight: FontWeight.w900,
              letterSpacing: fs * 0.06,
              color: const Color(0xFFFFFFFF),
            ),
          ),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          maxLines: 1,
        )..layout();

    var tp = layout(fontSize);
    // Make the text smaller until it fits the band width.
    while (tp.width > maxWidth && fontSize > 6) {
      fontSize *= 0.9;
      tp.dispose();
      tp = layout(fontSize);
    }
    tp.paint(
      canvas,
      Offset(
        (size.width - tp.width) / 2,
        bandRect.top + (bandHeight - tp.height) / 2,
      ),
    );
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant ClownMaskPainter oldDelegate) =>
      oldDelegate.face != face ||
      oldDelegate.caption != caption ||
      oldDelegate.mirror != mirror ||
      oldDelegate.showMask != showMask ||
      oldDelegate.eyeSize != eyeSize ||
      oldDelegate.captionStyle != captionStyle;
}
