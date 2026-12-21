// Draws the OpenMonitorCare app icon and writes:
//   Support/AppIcon.icns   the app's icon, every size macOS asks for
//   docs/icon.png          512 px, for the README
// Run from the repository root:  swift scripts/make-icon.swift
//
// The mark, "Sunrise screen": a white screen on a small stand, with a half sun rising above a horizon line.
// docs/logo.svg draws the same shapes on the same 104-unit grid.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let amberTop = CGColor(srgbRed: 1.0, green: 0xC2 / 255.0, blue: 0x4B / 255.0, alpha: 1)
let amberBottom = CGColor(srgbRed: 0xF2 / 255.0, green: 0x70 / 255.0, blue: 0x1E / 255.0, alpha: 1)
let sunTop = CGColor(srgbRed: 1.0, green: 0xB4 / 255.0, blue: 0x3F / 255.0, alpha: 1)
let white = CGColor(gray: 1, alpha: 1)

/// One icon at `pixels` × `pixels`, drawn on Apple's 1024-point grid (an 824-point body with room for its shadow).
func render(pixels: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    // Top-left origin, 1024 units across.
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)

    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    let gradient = CGGradient(colorsSpace: space, colors: [amberTop, amberBottom] as CFArray, locations: [0, 1])!
    func fillAmber() {
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: body.minY), end: CGPoint(x: 512, y: body.maxY), options: [])
    }

    // The 104-unit grid laid over the body.
    let s = body.width / 104
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: body.minX + x * s, y: body.minY + y * s, width: w * s, height: h * s)
    }

    // Body: drop shadow, then the amber gradient.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: CGColor(gray: 0, alpha: 0.28))
    ctx.addPath(bodyPath)
    ctx.setFillColor(amberBottom)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    fillAmber()
    ctx.restoreGState()

    // Screen and stand, white, with a soft warm shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 22, color: CGColor(srgbRed: 0.55, green: 0.2, blue: 0, alpha: 0.22))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(white)
    ctx.addPath(CGPath(roundedRect: r(18, 24, 68, 44), cornerWidth: 10 * s, cornerHeight: 10 * s, transform: nil))
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: r(38, 75, 28, 5.5), cornerWidth: 2.75 * s, cornerHeight: 2.75 * s, transform: nil))
    ctx.fillPath()
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // On the screen, a half sun above a horizon line.
    ctx.saveGState()
    ctx.clip(to: r(0, 0, 104, 57))
    ctx.addEllipse(in: r(52 - 14, 57 - 14, 28, 28))
    ctx.clip()
    let sun = CGGradient(colorsSpace: space, colors: [sunTop, amberBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sun, start: CGPoint(x: 512, y: body.minY + 43 * s), end: CGPoint(x: 512, y: body.minY + 57 * s), options: [])
    ctx.restoreGState()
    ctx.setFillColor(amberBottom)
    ctx.addPath(CGPath(roundedRect: r(30, 59.5, 44, 3.6), cornerWidth: 1.8 * s, cornerHeight: 1.8 * s, transform: nil))
    ctx.fillPath()

    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    writePNG(render(pixels: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(render(pixels: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try fm.createDirectory(atPath: "Support", withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Support/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
try fm.createDirectory(atPath: "docs", withIntermediateDirectories: true)
writePNG(render(pixels: 512), to: URL(fileURLWithPath: "docs/icon.png"))
print("Wrote Support/AppIcon.icns and docs/icon.png")
