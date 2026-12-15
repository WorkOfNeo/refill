// Draws the app icon: a form field with its level rising. Run: swift scripts/icon.swift
import AppKit

func draw(_ size: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = size / 1024
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * u, y: y * u, width: w * u, height: h * u) }
    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    let tile = NSBezierPath(roundedRect: rect(100, 100, 824, 824), xRadius: 186 * u, yRadius: 186 * u)
    NSGradient(starting: color(0.10, 0.55, 0.44), ending: color(0.03, 0.31, 0.25))!.draw(in: tile, angle: -90)

    for (y, height, level) in [(566.0, 150.0, 1.0), (316.0, 150.0, 0.56)] {
        let box = rect(212, y, 600, height)
        let slot = NSBezierPath(roundedRect: box, xRadius: 48 * u, yRadius: 48 * u)
        color(1, 1, 1, 0.20).setFill()
        slot.fill()
        NSGraphicsContext.saveGraphicsState()
        slot.addClip()
        color(0.72, 0.97, 0.87).setFill()
        NSRect(x: box.minX, y: box.minY, width: box.width * level, height: box.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        if level < 1 {
            color(1, 1, 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: box.minX + box.width * level - 11 * u, y: box.minY - 30 * u, width: 22 * u, height: box.height + 60 * u),
                         xRadius: 11 * u, yRadius: 11 * u).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appending(path: "Refill-\(UUID()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(CGFloat(size)).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(CGFloat(size * 2)).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", root.appending(path: "Resources/AppIcon.icns").path])
tool.waitUntilExit()
try draw(512).write(to: root.appending(path: "Resources/icon.png"))
