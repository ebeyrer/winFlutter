import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:win_flutter/features/clown/face_geometry.dart';

Map<String, Object?> _validMap() => {
      'bounds': [0.2, 0.3, 0.5, 0.4],
      'roll': 0.0,
      'yaw': 0.1,
      'leftEye': [0.35, 0.45],
      'rightEye': [0.65, 0.45],
      'nose': [0.5, 0.55],
      'outerLips': [
        [0.4, 0.62],
        [0.5, 0.6],
        [0.6, 0.62],
        [0.5, 0.66],
      ],
      'faceContour': [
        [0.2, 0.4],
        [0.5, 0.7],
        [0.8, 0.4],
      ],
      'imageWidth': 480,
      'imageHeight': 640,
    };

void main() {
  group('FaceGeometry.fromMap', () {
    test('parses a valid map', () {
      final f = FaceGeometry.fromMap(_validMap())!;
      expect(f.bounds, const Rect.fromLTWH(0.2, 0.3, 0.5, 0.4));
      expect(f.leftEye, const Offset(0.35, 0.45));
      expect(f.rightEye, const Offset(0.65, 0.45));
      expect(f.nose, const Offset(0.5, 0.55));
      expect(f.outerLips, hasLength(4));
      expect(f.faceContour, hasLength(3));
      expect(f.yaw, 0.1);
      expect(f.imageWidth, 480);
      expect(f.imageHeight, 640);
    });

    test('accepts int values and a map with Object keys', () {
      final m = <Object?, Object?>{
        ..._validMap(),
        'bounds': [0, 0, 1, 1],
      };
      final f = FaceGeometry.fromMap(m);
      expect(f, isNotNull);
      expect(f!.bounds, const Rect.fromLTWH(0, 0, 1, 1));
    });

    test('returns null for bad data', () {
      expect(FaceGeometry.fromMap(null), isNull);
      expect(FaceGeometry.fromMap('face'), isNull);
      expect(FaceGeometry.fromMap(<String, Object?>{}), isNull);
      expect(
        FaceGeometry.fromMap({
          ..._validMap(),
          'bounds': [0.1, 0.2],
        }),
        isNull,
      );
      expect(
        FaceGeometry.fromMap({
          ..._validMap(),
          'bounds': [0.1, 0.2, 0, 0.3],
        }),
        isNull,
      );
      expect(
        FaceGeometry.fromMap({..._validMap(), 'leftEye': 'x'}),
        isNull,
      );
      expect(
        FaceGeometry.fromMap({
          ..._validMap(),
          'nose': [double.nan, 0.5],
        }),
        isNull,
      );
      expect(
        FaceGeometry.fromMap({
          ..._validMap()..remove('rightEye'),
        }),
        isNull,
      );
    });

    test('skips bad lip points and keeps the face', () {
      final f = FaceGeometry.fromMap({
        ..._validMap(),
        'outerLips': [
          [0.4, 0.6],
          'bad',
          [0.5],
        ],
        'roll': 'bad',
      })!;
      expect(f.outerLips, [const Offset(0.4, 0.6)]);
      expect(f.roll, 0);
    });
  });

  group('FaceGeometry helpers', () {
    test('eyeDistance and center', () {
      final f = FaceGeometry.fromMap(_validMap())!;
      expect(f.eyeDistance, closeTo(0.3, 1e-9));
      expect(f.center.dx, closeTo(0.45, 1e-9));
      expect(f.center.dy, closeTo(0.5, 1e-9));
    });

    test('angle uses the eye line when roll is 0', () {
      const f = FaceGeometry(
        bounds: Rect.fromLTWH(0, 0, 1, 1),
        leftEye: Offset(0.4, 0.4),
        rightEye: Offset(0.6, 0.6),
        nose: Offset(0.5, 0.5),
      );
      expect(f.angle, closeTo(math.pi / 4, 1e-9));
    });

    test('eye line angle uses pixel units when the image size is known', () {
      const f = FaceGeometry(
        bounds: Rect.fromLTWH(0, 0, 1, 1),
        leftEye: Offset(0.4, 0.4),
        rightEye: Offset(0.6, 0.5),
        nose: Offset(0.5, 0.5),
        imageWidth: 100,
        imageHeight: 200,
      );
      // dx = 0.2 * 100 = 20 px, dy = 0.1 * 200 = 20 px.
      expect(f.angle, closeTo(math.pi / 4, 1e-9));
    });

    test('angle uses roll when roll is set and agrees with the eyes', () {
      const f = FaceGeometry(
        bounds: Rect.fromLTWH(0, 0, 1, 1),
        leftEye: Offset(0.4, 0.45),
        rightEye: Offset(0.6, 0.5),
        nose: Offset(0.5, 0.5),
        roll: 0.3,
      );
      expect(f.angle, 0.3);
    });

    test('angle uses the eye line when roll has the wrong sign', () {
      const f = FaceGeometry(
        bounds: Rect.fromLTWH(0, 0, 1, 1),
        leftEye: Offset(0.4, 0.4),
        rightEye: Offset(0.6, 0.6),
        nose: Offset(0.5, 0.5),
        roll: -0.7,
      );
      expect(f.angle, closeTo(math.pi / 4, 1e-9));
    });

    test('value equality', () {
      expect(
        FaceGeometry.fromMap(_validMap()),
        FaceGeometry.fromMap(_validMap()),
      );
      expect(
        FaceGeometry.fromMap(_validMap()),
        isNot(FaceGeometry.fromMap({
          ..._validMap(),
          'nose': [0.5, 0.56],
        }),),
      );
    });
  });

  group('FaceLandmarks', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(FaceLandmarks.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns null when the platform is not supported', () async {
      final client = FaceLandmarks(isSupported: false);
      expect(await client.detectInImage(Uint8List(4)), isNull);
    });

    test('parses the native reply', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'detectInImage');
        return _validMap();
      });
      final client = FaceLandmarks(isSupported: true);
      final f = await client.detectInImage(Uint8List(4));
      expect(f, isNotNull);
      expect(f!.nose, const Offset(0.5, 0.55));
    });

    test('returns null on PlatformException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'x');
      });
      final client = FaceLandmarks(isSupported: true);
      expect(await client.detectInImage(Uint8List(4)), isNull);
    });

    test('returns null on MissingPluginException', () async {
      final client = FaceLandmarks(isSupported: true);
      expect(await client.detectInImage(Uint8List(4)), isNull);
    });
  });
}
