import CoreImage
import Flutter
import ImageIO
import UIKit
import Vision

/// Finds the face landmarks in a photo or a camera frame with Apple Vision.
///
/// Channel: `wintheyear/face_landmarks`.
///
/// Methods:
/// - `detectInImage` {bytes}: JPEG or PNG data. The plugin reads the
///   orientation from the image data.
/// - `detectInFrame` {bytes, width, height, bytesPerRow, orientation}: one
///   BGRA8888 plane. `orientation` is a CGImagePropertyOrientation raw value.
///
/// Each method returns nil if no face is found. Otherwise it returns a map for
/// the largest face. All values are normalized 0...1 with the origin at the
/// TOP-LEFT of the upright image. "leftEye" is the eye on the left side of the
/// image.
final class FaceLandmarksPlugin: NSObject, FlutterPlugin {
  private static let channelName = "wintheyear/face_landmarks"

  /// Vision runs on this queue, not on the main thread.
  private let visionQueue = DispatchQueue(label: "wintheyear.face_landmarks", qos: .userInitiated)

  /// True while a frame request runs. The plugin reads and writes this value
  /// on the main thread only.
  private var frameInFlight = false

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = FaceLandmarksPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "detectInImage":
      detectInImage(call.arguments, result: result)
    case "detectInFrame":
      detectInFrame(call.arguments, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Methods

  private func detectInImage(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any],
      let typed = args["bytes"] as? FlutterStandardTypedData
    else {
      result(FlutterError(code: "bad_args", message: "Missing image bytes.", details: nil))
      return
    }
    let data = typed.data

    visionQueue.async {
      var payload: [String: Any]? = nil
      if let source = CGImageSourceCreateWithData(data as CFData, nil),
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
      {
        let raw = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientation = FaceLandmarksMath.orientation(fromRaw: raw)
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let upright = FaceLandmarksMath.uprightSize(
          width: width, height: height, orientation: orientation)
        let handler = VNImageRequestHandler(data: data, orientation: orientation, options: [:])
        payload = Self.runVision(handler, width: upright.width, height: upright.height)
      }
      DispatchQueue.main.async { result(payload) }
    }
  }

  private func detectInFrame(_ arguments: Any?, result: @escaping FlutterResult) {
    // Drop the frame if a frame request runs. This keeps the queue short.
    if frameInFlight {
      result(nil)
      return
    }
    guard let args = arguments as? [String: Any],
      let typed = args["bytes"] as? FlutterStandardTypedData,
      let width = (args["width"] as? NSNumber)?.intValue,
      let height = (args["height"] as? NSNumber)?.intValue,
      let bytesPerRow = (args["bytesPerRow"] as? NSNumber)?.intValue,
      width > 0, height > 0, bytesPerRow >= width * 4,
      typed.data.count >= bytesPerRow * height
    else {
      result(nil)
      return
    }
    let raw = (args["orientation"] as? NSNumber)?.intValue ?? 1
    let orientation = FaceLandmarksMath.orientation(fromRaw: raw)
    let data = typed.data

    frameInFlight = true
    visionQueue.async {
      let image = CIImage(
        bitmapData: data,
        bytesPerRow: bytesPerRow,
        size: CGSize(width: width, height: height),
        format: .BGRA8,
        colorSpace: CGColorSpaceCreateDeviceRGB())
      let upright = FaceLandmarksMath.uprightSize(
        width: width, height: height, orientation: orientation)
      let handler = VNImageRequestHandler(ciImage: image, orientation: orientation, options: [:])
      let payload = Self.runVision(handler, width: upright.width, height: upright.height)
      DispatchQueue.main.async { [weak self] in
        self?.frameInFlight = false
        result(payload)
      }
    }
  }

  // MARK: - Vision

  /// Runs the landmarks request and returns the map for the largest face.
  /// Vision gives all values in the upright image of the handler orientation.
  private static func runVision(_ handler: VNImageRequestHandler, width: Int, height: Int)
    -> [String: Any]?
  {
    let request = VNDetectFaceLandmarksRequest()
    do {
      try handler.perform([request])
    } catch {
      return nil
    }
    guard let faces = request.results, !faces.isEmpty else { return nil }
    let face = faces.max { a, b in
      FaceLandmarksMath.area(a.boundingBox) < FaceLandmarksMath.area(b.boundingBox)
    }
    guard let face = face else { return nil }
    return payload(for: face, width: width, height: height)
  }

  private static func payload(for face: VNFaceObservation, width: Int, height: Int) -> [String:
    Any]?
  {
    let box = face.boundingBox
    let bounds = FaceLandmarksMath.topLeft(box)

    func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
      guard let region = region else { return [] }
      return region.normalizedPoints.map {
        FaceLandmarksMath.imagePoint(landmark: $0, faceBox: box)
      }
    }

    let landmarks = face.landmarks
    // Use the pupil if Vision gives it. Else use the middle of the eye outline.
    let eyeA =
      points(landmarks?.leftPupil).first ?? FaceLandmarksMath.centroid(points(landmarks?.leftEye))
    let eyeB =
      points(landmarks?.rightPupil).first
      ?? FaceLandmarksMath.centroid(points(landmarks?.rightEye))
    guard let a = eyeA, let b = eyeB else { return nil }
    let eyes = FaceLandmarksMath.orderedEyes(a, b)
    let eyeMiddle = CGPoint(x: (eyes.left.x + eyes.right.x) / 2, y: (eyes.left.y + eyes.right.y) / 2)

    let nose =
      FaceLandmarksMath.noseTip(crest: points(landmarks?.noseCrest), eyeMiddle: eyeMiddle)
      ?? FaceLandmarksMath.centroid(points(landmarks?.nose))
    guard let noseTip = nose else { return nil }

    func pair(_ p: CGPoint) -> [Double] { [Double(p.x), Double(p.y)] }

    return [
      "bounds": [
        Double(bounds.minX), Double(bounds.minY), Double(bounds.width), Double(bounds.height),
      ],
      "roll": FaceLandmarksMath.topLeftRoll(face.roll?.doubleValue ?? 0),
      "yaw": face.yaw?.doubleValue ?? 0,
      "leftEye": pair(eyes.left),
      "rightEye": pair(eyes.right),
      "nose": pair(noseTip),
      "outerLips": points(landmarks?.outerLips).map(pair),
      "faceContour": points(landmarks?.faceContour).map(pair),
      "imageWidth": width,
      "imageHeight": height,
    ]
  }
}
