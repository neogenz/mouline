#!/usr/bin/env swift
// Draws the icon, a paper windmill with one blade that works harder than the others, and writes Resources/AppIcon.icns.
import AppKit

let root = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appending(path: "Mouline-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws on a canvas of 1024, with the macOS shape of 824 in the middle.
func draw() {
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 26
    shadow.set()
    color(0x1F1F1F).setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x333333), ending: color(0x171717))!.draw(in: body, angle: -90)
    color(0xFFFFFF, 0.10).setStroke()
    body.lineWidth = 3
    body.stroke()

    for quarter in 0..<4 {
        // The blade points up from the centre; its outline, stroked in the same colour, rounds the corners.
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: 32, y: 38.4))
        blade.line(to: NSPoint(x: 32, y: 278))
        blade.curve(to: NSPoint(x: 232, y: 168), controlPoint1: NSPoint(x: 120, y: 278), controlPoint2: NSPoint(x: 200, y: 250))
        blade.close()
        var turn = AffineTransform(translationByX: 512, byY: 512)
        turn.rotate(byDegrees: -90 * CGFloat(quarter))
        blade.transform(using: turn)
        blade.lineWidth = 36
        blade.lineJoinStyle = .round
        color(quarter == 0 ? 0xF59E0B : 0xF5F5F5).set()
        blade.fill()
        blade.stroke()
    }
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw()
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: iconset.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(filePath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
