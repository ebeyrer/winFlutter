import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The face landmarks of one face.
///
/// All points are normalized 0..1. The origin is the TOP-LEFT of the upright
/// image. [leftEye] is the eye on the left side of the image.
@immutable
class FaceGeometry {
  const FaceGeometry({
    required this.bounds,
    required this.leftEye,
    required this.rightEye,
    required this.nose,
    this.roll = 0,
    this.yaw = 0,
    this.outerLips = const [],
    this.faceContour = const [],
    this.imageWidth = 0,
    this.imageHeight = 0,
  });

  /// A face in the center of the frame. The mask uses this face when the
  /// camera finds no face.
  static const FaceGeometry fallback = FaceGeometry(
    bounds: Rect.fromLTWH(0.225, 0.225, 0.55, 0.55),
    leftEye: Offset(0.4, 0.456),
    rightEye: Offset(0.6, 0.456),
    nose: Offset(0.5, 0.53),
    outerLips: [
      Offset(0.41, 0.6),
      Offset(0.45, 0.585),
      Offset(0.5, 0.59),
      Offset(0.55, 0.585),
      Offset(0.59, 0.6),
      Offset(0.55, 0.625),
      Offset(0.5, 0.632),
      Offset(0.45, 0.625),
    ],
  );

  final Rect bounds;
  final Offset leftEye;
  final Offset rightEye;
  final Offset nose;

  /// The turn of the head in the image plane, in radians. A positive value
  /// turns clockwise on the screen. Zero means "unknown".
  final double roll;
  final double yaw;
  final List<Offset> outerLips;
  final List<Offset> faceContour;
  final int imageWidth;
  final int imageHeight;

  /// Parses the map from the native plugin. Returns null for bad data.
  static FaceGeometry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    try {
      final b = raw['bounds'];
      if (b is! List || b.length != 4) return null;
      final bx = _num(b[0]);
      final by = _num(b[1]);
      final bw = _num(b[2]);
      final bh = _num(b[3]);
      if (bx == null || by == null || bw == null || bh == null) return null;
      if (bw <= 0 || bh <= 0) return null;

      final leftEye = _point(raw['leftEye']);
      final rightEye = _point(raw['rightEye']);
      final nose = _point(raw['nose']);
      if (leftEye == null || rightEye == null || nose == null) return null;

      return FaceGeometry(
        bounds: Rect.fromLTWH(bx, by, bw, bh),
        leftEye: leftEye,
        rightEye: rightEye,
        nose: nose,
        roll: _num(raw['roll']) ?? 0,
        yaw: _num(raw['yaw']) ?? 0,
        outerLips: _points(raw['outerLips']),
        faceContour: _points(raw['faceContour']),
        imageWidth: _num(raw['imageWidth'])?.round() ?? 0,
        imageHeight: _num(raw['imageHeight'])?.round() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// The distance between the eyes, in normalized units.
  double get eyeDistance => (rightEye - leftEye).distance;

  /// The center of the face bounds.
  Offset get center => bounds.center;

  /// The angle of the eye line, in radians (y axis down).
  ///
  /// If the image size is known, the angle is in pixel units. A normalized
  /// unit in x is not the same length as a normalized unit in y.
  double get eyeLineAngle {
    final d = rightEye - leftEye;
    if (imageWidth > 0 && imageHeight > 0) {
      return math.atan2(d.dy * imageHeight, d.dx * imageWidth);
    }
    return math.atan2(d.dy, d.dx);
  }

  /// The turn of the face, in radians. A positive value turns clockwise on
  /// the screen.
  ///
  /// This uses [roll]. If [roll] is 0, this uses the eye line. If the sign
  /// of [roll] does not agree with a clear eye line, this uses the eye line.
  /// The eye line is the better value in that case.
  double get angle {
    final eye = eyeLineAngle;
    if (roll == 0 || !roll.isFinite) return eye;
    if (eye.abs() > 0.15 && eye.sign != roll.sign) return eye;
    return roll;
  }

  static double? _num(Object? v) {
    if (v is num) {
      final d = v.toDouble();
      return d.isFinite ? d : null;
    }
    return null;
  }

  static Offset? _point(Object? v) {
    if (v is! List || v.length < 2) return null;
    final x = _num(v[0]);
    final y = _num(v[1]);
    if (x == null || y == null) return null;
    return Offset(x, y);
  }

  static List<Offset> _points(Object? v) {
    if (v is! List) return const [];
    final out = <Offset>[];
    for (final p in v) {
      final o = _point(p);
      if (o != null) out.add(o);
    }
    return List.unmodifiable(out);
  }

  @override
  bool operator ==(Object other) =>
      other is FaceGeometry &&
      other.bounds == bounds &&
      other.leftEye == leftEye &&
      other.rightEye == rightEye &&
      other.nose == nose &&
      other.roll == roll &&
      other.yaw == yaw &&
      listEquals(other.outerLips, outerLips) &&
      listEquals(other.faceContour, faceContour) &&
      other.imageWidth == imageWidth &&
      other.imageHeight == imageHeight;

  @override
  int get hashCode => Object.hash(
        bounds,
        leftEye,
        rightEye,
        nose,
        roll,
        yaw,
        Object.hashAll(outerLips),
        Object.hashAll(faceContour),
        imageWidth,
        imageHeight,
      );
}

/// CGImagePropertyOrientation raw values for [FaceLandmarks.detectInFrame].
abstract final class FrameOrientation {
  static const int up = 1;
  static const int upMirrored = 2;

  /// The front camera in portrait on iOS.
  ///
  /// The camera_avfoundation plugin (0.9.19, FLTCam.m) sets the video
  /// connection to portrait and sets `videoMirrored = YES` for the front
  /// camera. Each streamed frame is thus upright and mirrored, the same as
  /// the preview. The value `upMirrored` tells Vision to remove the mirror.
  /// Vision then gives points in the true (not mirrored) image. The preview
  /// painter mirrors them again.
  static const int iosFrontPortrait = upMirrored;
}

/// Method channel client for the native face landmarks plugin (iOS only).
class FaceLandmarks {
  FaceLandmarks({
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? isSupported,
  })  : _channel = channel ?? const MethodChannel(channelName),
        _isSupported = isSupported;

  static const String channelName = 'wintheyear/face_landmarks';

  final MethodChannel _channel;
  final bool? _isSupported;

  bool get _supported =>
      _isSupported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// Finds the largest face in a JPEG or PNG photo. Returns null if no face
  /// is found or if the platform has no plugin.
  Future<FaceGeometry?> detectInImage(Uint8List bytes) {
    return _invoke('detectInImage', <String, Object?>{'bytes': bytes});
  }

  /// Finds the largest face in a BGRA8888 camera frame. [orientation] is a
  /// CGImagePropertyOrientation raw value (see [FrameOrientation]).
  Future<FaceGeometry?> detectInFrame(
    CameraImage image, {
    required int orientation,
  }) async {
    if (image.format.group != ImageFormatGroup.bgra8888) return null;
    if (image.planes.isEmpty) return null;
    final plane = image.planes.first;
    return _invoke('detectInFrame', <String, Object?>{
      'bytes': plane.bytes,
      'width': image.width,
      'height': image.height,
      'bytesPerRow': plane.bytesPerRow,
      'orientation': orientation,
    });
  }

  Future<FaceGeometry?> _invoke(
      String method, Map<String, Object?> args,) async {
    if (!_supported) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>(method, args);
      return FaceGeometry.fromMap(raw);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
