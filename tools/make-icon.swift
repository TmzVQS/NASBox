// Draws Resources/AppIcon.icns: a stack of three drives on a teal tile.
// Run with: swift tools/make-icon.swift
import AppKit

func render(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    let inset = 100 * s
    let tile = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    NSGradient(colors: [NSColor(red: 0.05, green: 0.45, blue: 0.50, alpha: 1),
                        NSColor(red: 0.04, green: 0.18, blue: 0.28, alpha: 1)])!
        .draw(in: NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s), angle: -90)
    for i in 0..<3 {
        let y = (250 + CGFloat(i) * 180) * s
        let bay = NSRect(x: 230 * s, y: y, width: 564 * s, height: 150 * s)
        NSColor(white: 0.93, alpha: 1).setFill()
        NSBezierPath(roundedRect: bay, xRadius: 28 * s, yRadius: 28 * s).fill()
        NSColor(red: 0.25, green: 0.85, blue: 0.55, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 690 * s, y: y + 55 * s, width: 40 * s, height: 40 * s)).fill()
        NSColor(white: 0.6, alpha: 1).setFill()
        for j in 0..<4 {
            NSBezierPath(roundedRect: NSRect(x: (290 + CGFloat(j) * 70) * s, y: y + 45 * s, width: 30 * s, height: 60 * s),
                         xRadius: 8 * s, yRadius: 8 * s).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NASBox.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! render(CGFloat(base * scale)).representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print("✓ Resources/AppIcon.icns")
