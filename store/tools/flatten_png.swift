// Removes the alpha channel from PNG files, in place. Pixels and size stay the same.
// App Store Connect rejects screenshots with an alpha channel.
// It needs no Python packages, only macOS. (From the North Star repo.)
// Usage: swift store/tools/flatten_png.swift store/screenshots/*/*.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

for path in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: path) as CFURL
  guard let src = CGImageSourceCreateWithURL(url, nil),
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
  else {
    FileHandle.standardError.write("Cannot read \(path)\n".data(using: .utf8)!)
    exit(1)
  }
  let w = img.width, h = img.height
  // An RGB context with no alpha. A white fill sits under clear pixels.
  guard
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else { exit(1) }
  ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  guard let out = ctx.makeImage(),
    let dst = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)
  else { exit(1) }
  CGImageDestinationAddImage(dst, out, nil)
  if !CGImageDestinationFinalize(dst) { exit(1) }
}
