import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The client of the native ARKit clown lens (iOS with a TrueDepth camera).
///
/// The lens draws the live face filter in a platform view
/// ([viewType]). It tracks a 3D face mesh, warps the face and paints clown
/// makeup, a red nose and a wig on it.
class ClownLens {
  ClownLens({
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? isIOS,
  })  : _channel = channel ?? const MethodChannel(channelName),
        _isIOS = isIOS;

  static const String channelName = 'wintheyear/clown_lens';
  static const String viewType = 'wintheyear/clown_lens_view';

  final MethodChannel _channel;
  final bool? _isIOS;

  /// True while the lens sees a face.
  final ValueNotifier<bool> faceFound = ValueNotifier(false);

  /// Called when the AR session fails (for example, no camera permission).
  void Function(String message)? onError;

  bool get _iOS =>
      _isIOS ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// Starts to listen to the native lens.
  void attach() {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      switch (call.method) {
        case 'onFace':
          if (args is Map) faceFound.value = args['found'] == true;
        case 'onError':
          final message = args is Map ? args['message'] : null;
          onError?.call(message is String ? message : 'The camera failed.');
      }
      return null;
    });
  }

  /// Stops to listen to the native lens.
  void detach() {
    _channel.setMethodCallHandler(null);
    faceFound.value = false;
  }

  /// True if the device can run the lens.
  Future<bool> isSupported() async {
    if (!_iOS) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Returns the PNG of the next lens frame, as the user sees it.
  Future<Uint8List> capture() async {
    final bytes = await _channel.invokeMethod<Uint8List>('capture');
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Could not take the photo.');
    }
    return bytes;
  }
}
