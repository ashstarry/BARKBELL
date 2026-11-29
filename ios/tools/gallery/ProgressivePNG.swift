// SPDX-License-Identifier: AGPL-3.0-only
import CoreGraphics
import Foundation
import ImageIO

// Adam7's first pass contains samples from the entire screen, including for readers
// that inspect only the beginning of a large image. Preserve the original XCTest attachment.
enum ExportError: Error {
  case decode(String)
  case encode(String)
  case verification(String)
}

func decode(_ url: URL) throws -> CGImage {
  guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else {
    throw ExportError.decode(url.path)
  }
  return image
}

func pixels(_ image: CGImage, in space: CGColorSpace) throws -> Data {
  let width = image.width
  let height = image.height
  var bytes = Data(count: width * height * 4)
  try bytes.withUnsafeMutableBytes { buffer in
    guard
      let context = CGContext(
        data: buffer.baseAddress, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
      throw ExportError.verification("RGBA context")
    }
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
  }
  return bytes
}

let jobs = try JSONDecoder().decode(
  [[String]].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
for job in jobs {
  try autoreleasepool {
    let original = try decode(URL(fileURLWithPath: job[0]))
    let target = URL(fileURLWithPath: job[1])
    guard
      let destination = CGImageDestinationCreateWithURL(
        target as CFURL, "public.png" as CFString, 1, nil)
    else {
      throw ExportError.encode(target.path)
    }
    let options = [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGInterlaceType: 1]]
    CGImageDestinationAddImage(destination, original, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw ExportError.encode(target.path) }
    let output = try decode(target)
    let space = original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard original.width == output.width, original.height == output.height,
      try pixels(original, in: space) == pixels(output, in: space)
    else {
      throw ExportError.verification(target.path)
    }
  }
}
print("Lossless PNG round trips verified: \(jobs.count)")
