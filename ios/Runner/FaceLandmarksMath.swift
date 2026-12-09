import CoreGraphics
import Foundation
import ImageIO

/// Pure conversion math for the face landmarks plugin.
///
/// This file has no UIKit, Vision or Flutter import. A macOS script can
/// compile it and test the values.
///
/// Coordinate rules:
/// - Vision gives normalized values with the origin at the BOTTOM-LEFT of the
///   upright image. The y axis goes up.
/// - Vision gives landmark points normalized to the face bounding box.
/// - Dart wants normalized values with the origin at the TOP-LEFT of the
///   upright image. The y axis goes down.
enum FaceLandmarksMath {
  /// Returns the orientation for an EXIF or CGImagePropertyOrientation raw
  /// value. A value that is not 1...8 gives `.up`.
  static func orientation(fromRaw raw: Int) -> CGImagePropertyOrientation {
    guard raw >= 1, raw <= 8, let value = CGImagePropertyOrientation(rawValue: UInt32(raw)) else {
      return .up
    }
    return value
  }

  /// Returns true if the orientation turns the image by 90 degrees.
  /// For these orientations, the upright width is the stored height.
  static func swapsAxes(_ orientation: CGImagePropertyOrientation) -> Bool {
    switch orientation {
    case .left, .leftMirrored, .right, .rightMirrored:
      return true
    default:
      return false
    }
  }

  /// Returns the size of the upright image for a stored size and an
  /// orientation.
  static func uprightSize(width: Int, height: Int, orientation: CGImagePropertyOrientation) -> (
    width: Int, height: Int
  ) {
    return swapsAxes(orientation) ? (height, width) : (width, height)
  }

  /// Converts a normalized point from a bottom-left origin to a top-left
  /// origin.
  static func topLeft(_ p: CGPoint) -> CGPoint {
    return CGPoint(x: p.x, y: 1 - p.y)
  }

  /// Converts a normalized rectangle from a bottom-left origin to a top-left
  /// origin. The rectangle keeps its size.
  static func topLeft(_ r: CGRect) -> CGRect {
    return CGRect(x: r.minX, y: 1 - r.minY - r.height, width: r.width, height: r.height)
  }

  /// Converts a landmark point (normalized to the face box, bottom-left
  /// origin) to an image point (normalized to the image, top-left origin).
  /// The face box is in Vision image coordinates (bottom-left origin).
  static func imagePoint(landmark p: CGPoint, faceBox box: CGRect) -> CGPoint {
    let x = box.minX + p.x * box.width
    let y = box.minY + p.y * box.height
    return topLeft(CGPoint(x: x, y: y))
  }

  /// Returns the mean of the points, or nil for an empty list.
  static func centroid(_ points: [CGPoint]) -> CGPoint? {
    guard !points.isEmpty else { return nil }
    var sx: CGFloat = 0
    var sy: CGFloat = 0
    for p in points {
      sx += p.x
      sy += p.y
    }
    let n = CGFloat(points.count)
    return CGPoint(x: sx / n, y: sy / n)
  }

  /// Returns the nose tip from the nose crest points (top-left origin).
  ///
  /// The tip is the crest point that is farthest from the middle of the eyes.
  /// This rule works when the head turns. If the eye middle is nil, the tip
  /// is the lowest point (the largest y).
  static func noseTip(crest: [CGPoint], eyeMiddle: CGPoint?) -> CGPoint? {
    guard !crest.isEmpty else { return nil }
    if let mid = eyeMiddle {
      return crest.max { a, b in
        distanceSquared(a, mid) < distanceSquared(b, mid)
      }
    }
    return crest.max { a, b in a.y < b.y }
  }

  /// Puts the two eye centers in order: the eye on the left side of the
  /// image comes first.
  static func orderedEyes(_ a: CGPoint, _ b: CGPoint) -> (left: CGPoint, right: CGPoint) {
    return a.x <= b.x ? (a, b) : (b, a)
  }

  /// Converts a Vision roll angle (y axis up) to the angle for a y axis that
  /// goes down. A flip of the y axis reverses the direction of turn.
  static func topLeftRoll(_ visionRoll: Double) -> Double {
    return visionRoll == 0 ? 0 : -visionRoll
  }

  /// Returns the area of a rectangle. The plugin keeps the largest face.
  static func area(_ r: CGRect) -> CGFloat {
    return r.width * r.height
  }

  private static func distanceSquared(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = a.x - b.x
    let dy = a.y - b.y
    return dx * dx + dy * dy
  }
}
