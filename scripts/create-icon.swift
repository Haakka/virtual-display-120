import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: xcrun swift scripts/create-icon.swift OUTPUT.iconset")
}
let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: 1)
}

func drawIcon(pixels: Int) -> CGImage {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
               cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func fill(_ path: CGPath, _ fillColor: CGColor) {
        context.addPath(path)
        context.setFillColor(fillColor)
        context.fillPath()
    }

    context.saveGState()
    context.addPath(rounded(76, 76, 872, 872, 190))
    context.clip()
    let background = CGGradient(colorsSpace: space,
        colors: [color(0.10, 0.15, 0.29), color(0.26, 0.39, 0.63)] as CFArray,
        locations: nil)!
    context.drawLinearGradient(background, start: CGPoint(x: 76, y: 76),
                               end: CGPoint(x: 948, y: 948), options: [.drawsAfterEndLocation])
    context.restoreGState()

    fill(rounded(428, 256, 168, 142, 30), color(0.79, 0.86, 0.97))
    fill(rounded(335, 220, 354, 68, 34), color(0.87, 0.92, 1))
    fill(rounded(187, 349, 650, 438, 68), color(0.92, 0.96, 1))
    fill(rounded(230, 393, 564, 352, 36), color(0.12, 0.21, 0.39))
    fill(rounded(281, 480, 462, 170, 24), color(0.53, 0.82, 0.96))

    return context.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let url = iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, drawIcon(pixels: size * scale), nil)
        precondition(CGImageDestinationFinalize(destination), "Could not write \(url.lastPathComponent)")
    }
}
