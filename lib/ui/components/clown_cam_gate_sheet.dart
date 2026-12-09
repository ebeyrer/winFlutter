import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../spacing.dart';
import '../../app/errors.dart';
import '../../features/clown/clown_mask_painter.dart';
import '../../features/clown/face_geometry.dart';
import '../../features/clown/face_warp.dart';
import '../../features/social/clown_photo_store.dart';

/// The clown selfie that the user must take to end a focus session early.
///
/// The live preview tracks the face. The user picks a filter: a clown mask on
/// the face, or a face warp that changes the face shape (see [CameraFilter]).
/// The photo gets the same filter and a caption band. The sheet keeps the photo for the crew
/// upload in [ClownPhotoStore]. It does not save the photo to the camera roll.
class ClownCamGateSheet extends StatefulWidget {
  const ClownCamGateSheet({
    super.key,
    this.sessionId,
    this.minutesLeft,
    @visibleForTesting this.loadCameras,
    @visibleForTesting this.faceLandmarks,
  });

  /// The focus session that ends. If null, the sheet does not keep the photo.
  final String? sessionId;

  /// The minutes that were left in the session, for the caption.
  final int? minutesLeft;

  /// Returns the cameras. The default is [availableCameras].
  final Future<List<CameraDescription>> Function()? loadCameras;

  /// The face landmarks client. The default is [FaceLandmarks.new].
  final FaceLandmarks? faceLandmarks;

  /// Shows the sheet. Returns true if the user took the photo.
  static Future<bool> show(
    BuildContext context, {
    String? sessionId,
    int? minutesLeft,
  }) async {
    if (kIsWeb) return false;
    final ok = await showModalBottomSheet<bool>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (ctx) => ClownCamGateSheet(
            sessionId: sessionId,
            minutesLeft: minutesLeft,
          ),
        ) ??
        false;
    return ok;
  }

  /// Returns the caption of the photo, for example "QUIT 12 MIN EARLY · Dec 8".
  @visibleForTesting
  static String captionFor(int? minutesLeft, DateTime now) {
    final date = DateFormat.MMMd().format(now);
    if (minutesLeft == null) return 'QUIT EARLY · $date';
    return 'QUIT $minutesLeft MIN EARLY · $date';
  }

  @override
  State<ClownCamGateSheet> createState() => _ClownCamGateSheetState();
}

class _ClownCamGateSheetState extends State<ClownCamGateSheet> {
  /// The time between two frames that go to face detection (about 15 each
  /// second). The native plugin also drops a frame while a frame runs.
  static const Duration _frameInterval = Duration(milliseconds: 66);

  /// The time that the mask stays on the last face after the face is lost.
  static const Duration _faceHold = Duration(milliseconds: 500);

  /// The long side of the saved photo, in pixels.
  static const int _maxPhotoSide = 1080;

  late final FaceLandmarks _landmarks = widget.faceLandmarks ?? FaceLandmarks();

  CameraController? _controller;
  Object? _initError;
  bool _busy = false;
  bool _mirror = true;

  FaceGeometry? _face;
  CameraFilter _filter = CameraFilter.clown;

  /// The last camera frame as an image. Only the warp filters use it.
  ui.Image? _frame;
  bool _frameDecoding = false;
  DateTime _faceAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _frameInFlight = false;

  bool get _ready =>
      _controller != null && _controller!.value.isInitialized && !_busy;

  bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    setState(() {
      _busy = true;
      _initError = null;
    });

    try {
      final cams = await (widget.loadCameras ?? availableCameras)();
      final front =
          cams.where((c) => c.lensDirection == CameraLensDirection.front);
      final chosen = front.isNotEmpty
          ? front.first
          : (cams.isNotEmpty ? cams.first : null);
      if (chosen == null) {
        throw StateError('No cameras available on this device.');
      }

      final controller = CameraController(
        chosen,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
        _mirror = chosen.lensDirection == CameraLensDirection.front;
        _busy = false;
      });
      await _startTracking();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _initError = e;
      });
    }
  }

  /// Starts the frame stream for face tracking (iOS only).
  Future<void> _startTracking() async {
    final c = _controller;
    if (!_isIOS || c == null || c.value.isStreamingImages) return;
    try {
      await c.startImageStream(_onFrame);
    } catch (_) {
      // Tracking is optional. The mask then uses the center position.
    }
  }

  Future<void> _stopTracking() async {
    final c = _controller;
    if (c == null || !c.value.isStreamingImages) return;
    try {
      await c.stopImageStream();
    } catch (_) {
      // The capture can continue without a stream.
    }
  }

  void _onFrame(CameraImage image) {
    if (_filter.warp != null) _decodeFrame(image);
    final now = DateTime.now();
    if (_frameInFlight || now.difference(_lastFrameAt) < _frameInterval) {
      return;
    }
    _frameInFlight = true;
    _lastFrameAt = now;
    // The front camera stream is upright and mirrored (see FrameOrientation).
    final orientation =
        _mirror ? FrameOrientation.iosFrontPortrait : FrameOrientation.up;
    unawaited(
      _landmarks.detectInFrame(image, orientation: orientation).then((face) {
        _frameInFlight = false;
        if (!mounted || _busy) return;
        final t = DateTime.now();
        if (face != null) {
          setState(() {
            _face = face;
            _faceAt = t;
          });
        } else if (_face != null && t.difference(_faceAt) > _faceHold) {
          setState(() => _face = null);
        }
      }),
    );
  }

  /// Converts a BGRA camera frame to an image for the warp painter. The
  /// sheet drops a frame while the last frame decodes.
  void _decodeFrame(CameraImage image) {
    if (_frameDecoding || _busy) return;
    if (image.format.group != ImageFormatGroup.bgra8888) return;
    if (image.planes.isEmpty) return;
    final plane = image.planes.first;
    _frameDecoding = true;
    ui.decodeImageFromPixels(
      plane.bytes,
      image.width,
      image.height,
      ui.PixelFormat.bgra8888,
      (decoded) {
        _frameDecoding = false;
        if (!mounted || _filter.warp == null) {
          decoded.dispose();
          return;
        }
        final old = _frame;
        setState(() => _frame = decoded);
        old?.dispose();
      },
      rowBytes: plane.bytesPerRow,
    );
  }

  void _selectFilter(CameraFilter filter) {
    if (filter == _filter) return;
    final old = _frame;
    setState(() {
      _filter = filter;
      if (filter.warp == null) _frame = null;
    });
    if (filter.warp == null) old?.dispose();
  }

  Future<void> _capture(BuildContext context) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _busy) return;

    setState(() {
      _busy = true;
      _initError = null;
    });

    // Read the theme before the async work.
    final captionStyle = Theme.of(context).textTheme.titleMedium;
    final caption =
        ClownCamGateSheet.captionFor(widget.minutesLeft, DateTime.now());

    try {
      await _stopTracking();
      final shot = await c.takePicture();
      final bytes = await shot.readAsBytes();
      // The still has its own landmarks. The file orientation is in the
      // image data, and Vision and the decoder both apply it. The mask uses
      // mirror false because the points are in the space of the still.
      final face = await _landmarks.detectInImage(bytes);
      final png =
          await _renderPng(bytes, face, _filter, caption, captionStyle);
      final sessionId = widget.sessionId;
      if (sessionId != null) {
        await ClownPhotoStore().savePending(sessionId, png);
      }

      if (!context.mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
      if (mounted) {
        setState(() => _busy = false);
        await _startTracking();
      }
    }
  }

  Future<Uint8List> _renderPng(
    Uint8List bytes,
    FaceGeometry? face,
    CameraFilter filter,
    String caption,
    TextStyle? captionStyle,
  ) async {
    final base = await _decodeImage(bytes);
    final longSide = math.max(base.width, base.height);
    final scale = longSide > _maxPhotoSide ? _maxPhotoSide / longSide : 1.0;
    final outW = math.max(1, (base.width * scale).round());
    final outH = math.max(1, (base.height * scale).round());
    final size = Size(outW.toDouble(), outH.toDouble());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // The still is not a mirror image, and its points are in its own space.
    paintWarpedImage(
      canvas,
      base,
      Offset.zero & size,
      face: face,
      warp: filter.warp,
      mirror: false,
    );
    ClownMaskPainter(
      face,
      mirror: false,
      caption: caption,
      captionStyle: captionStyle,
      showMask: filter == CameraFilter.clown,
    ).paint(canvas, size);

    final picture = recorder.endRecording();
    final out = await picture.toImage(outW, outH);
    base.dispose();
    picture.dispose();
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    if (data == null) {
      throw StateError('Failed to encode clown cam image.');
    }
    return data.buffer.asUint8List();
  }

  Future<ui.Image> _decodeImage(Uint8List bytes) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, completer.complete);
    return completer.future;
  }

  @override
  void dispose() {
    _frame?.dispose();
    _frame = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      unawaited(c.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = _controller;
    final hasPreview = c != null && c.value.isInitialized;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: AppSpace.s16,
          right: AppSpace.s16,
          top: AppSpace.s8,
          bottom: AppSpace.s16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Clown check',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            Gap.h8,
            Text(
              'Your crew gets this photo. Look at the camera.',
              style: theme.textTheme.bodyMedium,
            ),
            Gap.h12,
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<CameraFilter>(
                key: const ValueKey('clown-cam-filter-picker'),
                showSelectedIcon: false,
                segments: [
                  for (final f in CameraFilter.values)
                    ButtonSegment(value: f, label: Text(f.label)),
                ],
                selected: {_filter},
                onSelectionChanged:
                    _busy ? null : (s) => _selectFilter(s.first),
              ),
            ),
            Gap.h12,
            _CameraFrame(
              controller: _controller,
              face: _face,
              filter: _filter,
              frame: _frame,
              mirror: _mirror,
              busy: _busy,
              error: _initError,
              onRetry: _init,
            ),
            if (hasPreview && _initError == null) ...[
              Gap.h8,
              Text(
                _face != null ? 'Face found' : 'Move your face into the frame',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            Gap.h12,
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed:
                        _busy ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: _ready ? () => _capture(context) : null,
                    child: const Text('Take photo and end'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The camera preview with the clown mask, or the error state.
class _CameraFrame extends StatelessWidget {
  const _CameraFrame({
    required this.controller,
    required this.face,
    required this.filter,
    required this.frame,
    required this.mirror,
    required this.busy,
    required this.error,
    required this.onRetry,
  });

  final CameraController? controller;
  final FaceGeometry? face;
  final CameraFilter filter;

  /// The last camera frame. Null until the first frame of a warp filter.
  final ui.Image? frame;
  final bool mirror;
  final bool busy;
  final Object? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final c = controller;
    final hasPreview = c != null && c.value.isInitialized;
    final warp = filter.warp;
    final f = frame;

    return AspectRatio(
      aspectRatio: 3 / 4,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
          ),
          child: Stack(
            children: [
              if (hasPreview && warp != null && f != null)
                // The warp filters paint the frames themselves. The texture
                // of CameraPreview cannot change its shape.
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: WarpedFramePainter(
                        frame: f,
                        face: face,
                        warp: warp,
                        mirror: mirror,
                      ),
                    ),
                  ),
                )
              else if (hasPreview)
                Positioned.fill(
                  child: Center(
                    // The child of CameraPreview has the same size as the
                    // preview, so the mask points match the video.
                    child: CameraPreview(
                      c,
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: ClownMaskPainter(
                            face,
                            mirror: mirror,
                            showMask: filter == CameraFilter.clown,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (busy && !hasPreview && error == null)
                const Center(child: CircularProgressIndicator()),
              if (error != null)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.s12),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: theme.colorScheme.error,
                        ),
                        Gap.h8,
                        Text(
                          'Camera not available.',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        Gap.h8,
                        Text(
                          friendlyError(error!),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        Gap.h12,
                        OutlinedButton.icon(
                          onPressed: busy ? null : onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
