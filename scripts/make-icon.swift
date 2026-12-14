// Draws the CTR2 Bridge app icon and writes Resources/AppIcon.icns.
// Run from the project root:  swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

/// A tuning knob seen from above: the Quad's big VFO knob, with an amber marker and radio waves.
func drawIcon(in ctx: CGContext) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0x1C1E22))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Warm graphite tile, lighter at the top.
    let bg = CGGradient(colorsSpace: srgb, colors: [color(0x4A4740), color(0x1E1D1B)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    let c = CGPoint(x: 512, y: 470)

    // Radio waves above the knob, top right.
    ctx.setStrokeColor(color(0xF4B942, 0.85))
    ctx.setLineCap(.round)
    for (i, r) in [CGFloat(320), 372, 424].enumerated() {
        ctx.setLineWidth(26 - CGFloat(i) * 4)
        ctx.addArc(center: c, radius: r, startAngle: .pi * 0.17, endAngle: .pi * 0.35, clockwise: false)
        ctx.strokePath()
    }

    // Knurled skirt: a ring of short ridges.
    ctx.setFillColor(color(0x101010))
    ctx.fillEllipse(in: CGRect(x: c.x - 290, y: c.y - 290, width: 580, height: 580))
    ctx.setStrokeColor(color(0x3A3A3A))
    ctx.setLineWidth(10)
    for i in 0..<60 {
        let a = CGFloat(i) / 60 * 2 * .pi
        ctx.move(to: CGPoint(x: c.x + cos(a) * 245, y: c.y + sin(a) * 245))
        ctx.addLine(to: CGPoint(x: c.x + cos(a) * 285, y: c.y + sin(a) * 285))
    }
    ctx.strokePath()

    // Knob face: brushed metal.
    let face = CGRect(x: c.x - 235, y: c.y - 235, width: 470, height: 470)
    ctx.saveGState()
    ctx.addEllipse(in: face)
    ctx.clip()
    let metal = CGGradient(colorsSpace: srgb, colors: [color(0xE6E2D8), color(0x8E8A82)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(metal, start: CGPoint(x: face.minX, y: face.maxY), end: CGPoint(x: face.maxX, y: face.minY), options: [])
    ctx.restoreGState()

    // Finger dimple and the amber marker.
    ctx.setFillColor(color(0x000000, 0.12))
    ctx.fillEllipse(in: CGRect(x: c.x - 95 + 60, y: c.y - 95 - 40, width: 190, height: 190))
    let m = CGPoint(x: c.x + cos(.pi * 0.62) * 175, y: c.y + sin(.pi * 0.62) * 175)
    ctx.setFillColor(color(0xF4B942))
    ctx.fillEllipse(in: CGRect(x: m.x - 34, y: m.y - 34, width: 68, height: 68))
    ctx.restoreGState()
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = gc.cgContext
    ctx.scaleBy(x: CGFloat(pixels) / size, y: CGFloat(pixels) / size)
    drawIcon(in: ctx)
    gc.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(pixels: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! png(pixels: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! png(pixels: 1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-1024.png"))

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
