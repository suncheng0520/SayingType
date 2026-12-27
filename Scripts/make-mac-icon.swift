// Draws the Mac icon's master from the logo: `swift Scripts/make-mac-icon.swift`.
//
// The logo's rounded square fills its whole canvas, which is what a phone wants, because
// the system cuts the shape there. A Mac draws an icon as it is given, and every other
// icon in a folder leaves a margin: a body of 824 points in a canvas of 1024, with a soft
// shadow under it. One that fills the canvas stands a fifth larger than its neighbours.
// So the body is drawn here at 824 with that shadow, once, and the result is kept in the
// repository; `make-app.sh` only makes the smaller sizes from it. Run this again when the
// logo changes.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let source = root.appendingPathComponent("branding/Logo/Icon-Rounded.png")
let destination = root.appendingPathComponent("branding/mac/AppIcon-1024.png")

let canvas = 1024
let body = CGRect(x: 100, y: 100, width: 824, height: 824)

guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
    let logo = CGImageSourceCreateImageAtIndex(input, 0, nil)
else {
    FileHandle.standardError.write("cannot read \(source.path)\n".data(using: .utf8)!)
    exit(1)
}

guard
    let context = CGContext(
        data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else {
    FileHandle.standardError.write("cannot make a canvas\n".data(using: .utf8)!)
    exit(1)
}

context.interpolationQuality = .high
// Down the page: Core Graphics counts upwards, so the offset is negative.
context.setShadow(
    offset: CGSize(width: 0, height: -10), blur: 10,
    color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.3))
context.draw(logo, in: body)

try FileManager.default.createDirectory(
    at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let image = context.makeImage(),
    let output = CGImageDestinationCreateWithURL(
        destination as CFURL, UTType.png.identifier as CFString, 1, nil)
else {
    FileHandle.standardError.write("cannot write \(destination.path)\n".data(using: .utf8)!)
    exit(1)
}
CGImageDestinationAddImage(output, image, nil)
guard CGImageDestinationFinalize(output) else {
    FileHandle.standardError.write("cannot write \(destination.path)\n".data(using: .utf8)!)
    exit(1)
}
print("wrote \(destination.path)")
