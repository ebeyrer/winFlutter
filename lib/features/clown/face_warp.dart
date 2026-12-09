import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'face_geometry.dart';

/// The filters of the clown cam.
enum CameraFilter {
  /// The flat clown mask (see ClownMaskPainter). It does not change the face.
  clown('Clown', null),

  /// Large eyes. The image around each eye is magnified.
  bigEyes('Big eyes', FaceWarp(eyeScale: 0.85)),

  /// Very large eyes and a narrow lower face.
  alien('Alien', FaceWarp(eyeScale: 1.2, slim: 0.22));

  const CameraFilter(this.label, this.warp);

  /// The text in the filter picker.
  final String label;

  /// The face warp of the filter. Null if the filter does not warp the face.
  final FaceWarp? warp;
}

/// The values of a face warp (a morph of the face shape).
///
/// The warp moves the points of a mesh that covers the image. The mesh then
/// draws the image with the moved points. This changes the face shape in the
/// image. It is not an overlay.
@immutable
class FaceWarp {
  const FaceWarp({this.eyeScale = 0, this.slim = 0, this.eyeRadius = 0.48});

  /// The added magnification at the center of each eye. 0 is no change.
  /// Use a value less than 3. A larger value folds the mesh.
  final double eyeScale;

  /// How much the lower face moves to the center line. 0 is no change.
  /// Use a value from 0 to 0.4.
  final double slim;

  /// The radius of the eye area, as a fraction of the eye distance. Keep it
  /// less than 0.5, so that the two eye areas do not overlap.
  final double eyeRadius;

  bool get isIdentity => eyeScale == 0 && slim == 0;

  @override
  bool operator ==(Object other) =>
      other is FaceWarp &&
      other.eyeScale == eyeScale &&
      other.slim == slim &&
      other.eyeRadius == eyeRadius;

  @override
  int get hashCode => Object.hash(eyeScale, slim, eyeRadius);
}

/// A face warp for one face in one image, in image pixel units.
///
/// The points of [face] are normalized. Set [mirror] to true if the pixels
/// of the image are a mirror image of the space of the face points (the
/// front camera stream on iOS).
class FaceWarpField {
  FaceWarpField(
    this.warp,
    FaceGeometry face, {
    required Size imageSize,
    required bool mirror,
  }) {
    Offset px(Offset n) => Offset(
          (mirror ? 1 - n.dx : n.dx) * imageSize.width,
          n.dy * imageSize.height,
        );
    _eyeA = px(face.leftEye);
    _eyeB = px(face.rightEye);
    _nose = px(face.nose);
    _eyeDistance = (_eyeB - _eyeA).distance;

    // The angle of the eye line in pixel space. The mirror reverses it.
    final d = _eyeB - _eyeA;
    var angle = math.atan2(d.dy, d.dx);
    if (angle > math.pi / 2) angle -= math.pi;
    if (angle < -math.pi / 2) angle += math.pi;
    _cos = math.cos(angle);
    _sin = math.sin(angle);

    // The lower face: from the eye line to the chin, in face-local units.
    final eyeMiddle = (_eyeA + _eyeB) / 2;
    final chinLocal = math.max(
      _eyeDistance * 1.5,
      face.bounds.bottom * imageSize.height - eyeMiddle.dy,
    );
    _jawCenterLocal = Offset(0, chinLocal * 0.55);
    _jawHalfWidth = math.max(1, face.bounds.width * imageSize.width * 0.62);
    _jawHalfHeight = math.max(1, chinLocal * 0.75);
    _eyeMiddle = eyeMiddle;
  }

  final FaceWarp warp;

  late final Offset _eyeA;
  late final Offset _eyeB;
  late final Offset _nose;
  late final Offset _eyeMiddle;
  late final double _eyeDistance;
  late final double _cos;
  late final double _sin;
  late final Offset _jawCenterLocal;
  late final double _jawHalfWidth;
  late final double _jawHalfHeight;

  /// The eye centers in pixel units.
  @visibleForTesting
  (Offset, Offset) get eyes => (_eyeA, _eyeB);

  /// The nose tip in pixel units.
  @visibleForTesting
  Offset get nose => _nose;

  bool get _valid => _eyeDistance.isFinite && _eyeDistance > 1;

  /// Returns the new position of the image point [p] (pixel units).
  Offset apply(Offset p) {
    if (!_valid || warp.isIdentity) return p;
    var out = p;
    if (warp.slim != 0) out = _slim(out);
    if (warp.eyeScale != 0) {
      out = _bulge(out, _eyeA);
      out = _bulge(out, _eyeB);
    }
    return out;
  }

  /// Pushes the points near [c] away from [c]. The image at [c] gets larger.
  ///
  /// The new distance is d * (1 + k * (1 - t)^2), with t = d / r. The edge of
  /// the area (t = 1) does not move. The function always increases when
  /// k < 3, so the mesh does not fold.
  Offset _bulge(Offset p, Offset c) {
    final r = _eyeDistance * warp.eyeRadius;
    final v = p - c;
    final d = v.distance;
    if (d >= r) return p;
    final t = d / r;
    final f = 1 + warp.eyeScale * (1 - t) * (1 - t);
    return c + v * f;
  }

  /// Moves the points of the lower face to the center line of the face.
  Offset _slim(Offset p) {
    // To face-local units: origin at the eye middle, x along the eye line.
    final v = p - _eyeMiddle;
    final lx = v.dx * _cos + v.dy * _sin;
    final ly = -v.dx * _sin + v.dy * _cos;

    final ex = lx / _jawHalfWidth;
    final ey = (ly - _jawCenterLocal.dy) / _jawHalfHeight;
    final e = ex * ex + ey * ey;
    if (e >= 1) return p;
    // A smooth weight: 1 at the center of the area, 0 at its edge.
    final w = (1 - e) * (1 - e);
    // Only the area below the eyes moves.
    final below = ly <= 0 ? 0.0 : math.min(1.0, ly / (_eyeDistance * 0.5));
    final nx = lx * (1 - warp.slim * w * below);

    final dx = nx * _cos - ly * _sin;
    final dy = nx * _sin + ly * _cos;
    return _eyeMiddle + Offset(dx, dy);
  }
}

/// Builds the mesh that draws [imageSize] with [field].
///
/// The texture coordinates are the grid points of the image. The positions
/// are the warped grid points. Both are in image pixel units.
ui.Vertices buildWarpMesh(
  FaceWarpField field,
  Size imageSize, {
  int columns = 48,
  int rows = 64,
}) {
  final data = warpMeshData(field, imageSize, columns: columns, rows: rows);
  return ui.Vertices.raw(
    ui.VertexMode.triangles,
    data.positions,
    textureCoordinates: data.textureCoordinates,
    indices: data.indices,
  );
}

/// The raw arrays of [buildWarpMesh]. Tests use this function.
@visibleForTesting
({Float32List positions, Float32List textureCoordinates, Uint16List indices})
    warpMeshData(
  FaceWarpField field,
  Size imageSize, {
  int columns = 48,
  int rows = 64,
}) {
  assert(columns > 0 && rows > 0);
  assert((columns + 1) * (rows + 1) <= 65535);
  final count = (columns + 1) * (rows + 1);
  final positions = Float32List(count * 2);
  final tex = Float32List(count * 2);
  var i = 0;
  for (var r = 0; r <= rows; r++) {
    final y = imageSize.height * r / rows;
    for (var c = 0; c <= columns; c++) {
      final x = imageSize.width * c / columns;
      final p = field.apply(Offset(x, y));
      tex[i] = x;
      tex[i + 1] = y;
      positions[i] = p.dx;
      positions[i + 1] = p.dy;
      i += 2;
    }
  }
  final indices = Uint16List(columns * rows * 6);
  var k = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < columns; c++) {
      final a = r * (columns + 1) + c;
      final b = a + 1;
      final d = a + columns + 1;
      final e = d + 1;
      indices[k++] = a;
      indices[k++] = b;
      indices[k++] = d;
      indices[k++] = b;
      indices[k++] = e;
      indices[k++] = d;
    }
  }
  return (positions: positions, textureCoordinates: tex, indices: indices);
}

/// Paints [image] to fill [dst] (like BoxFit.cover), with the face warp.
///
/// If [face] or [warp] is null, the image is painted with no change.
void paintWarpedImage(
  Canvas canvas,
  ui.Image image,
  Rect dst, {
  required FaceGeometry? face,
  required FaceWarp? warp,
  required bool mirror,
  FilterQuality filterQuality = FilterQuality.medium,
}) {
  final imageSize = Size(image.width.toDouble(), image.height.toDouble());
  if (imageSize.isEmpty || dst.isEmpty) return;
  final scale = math.max(
    dst.width / imageSize.width,
    dst.height / imageSize.height,
  );
  final drawn = imageSize * scale;
  final origin = dst.center - Offset(drawn.width / 2, drawn.height / 2);

  canvas.save();
  canvas.clipRect(dst);
  canvas.translate(origin.dx, origin.dy);
  canvas.scale(scale);
  if (face == null || warp == null || warp.isIdentity) {
    canvas.drawImage(image, Offset.zero, Paint()..filterQuality = filterQuality);
  } else {
    final field = FaceWarpField(
      warp,
      face,
      imageSize: imageSize,
      mirror: mirror,
    );
    final mesh = buildWarpMesh(field, imageSize);
    final paint = Paint()
      ..filterQuality = filterQuality
      ..shader = ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: filterQuality,
      );
    canvas.drawVertices(mesh, BlendMode.srcOver, paint);
    mesh.dispose();
  }
  canvas.restore();
}

/// Paints a camera frame with a face warp. The frame fills the canvas.
class WarpedFramePainter extends CustomPainter {
  WarpedFramePainter({
    required this.frame,
    required this.face,
    required this.warp,
    required this.mirror,
  });

  final ui.Image frame;
  final FaceGeometry? face;
  final FaceWarp? warp;
  final bool mirror;

  @override
  void paint(Canvas canvas, Size size) {
    paintWarpedImage(
      canvas,
      frame,
      Offset.zero & size,
      face: face,
      warp: warp,
      mirror: mirror,
      filterQuality: FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(covariant WarpedFramePainter old) =>
      old.frame != frame ||
      old.face != face ||
      old.warp != warp ||
      old.mirror != mirror;
}
