// Zeichnet das App-Symbol (Sucherrahmen mit Markierung) und schreibt Icon/AppIcon.iconset
import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let path = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.42, blue: 0.95, alpha: 1), ending: NSColor(srgbRed: 0.33, green: 0.20, blue: 0.70, alpha: 1))!.draw(in: path, angle: -60)
    // "Foto" im Sucher
    let photo = NSRect(x: 300 * s, y: 330 * s, width: 424 * s, height: 340 * s)
    NSColor.white.withAlphaComponent(0.18).setFill()
    NSBezierPath(roundedRect: photo, xRadius: 30 * s, yRadius: 30 * s).fill()
    let hill = NSBezierPath()
    hill.move(to: NSPoint(x: photo.minX, y: photo.minY + 60 * s))
    hill.line(to: NSPoint(x: photo.minX + 150 * s, y: photo.minY + 200 * s))
    hill.line(to: NSPoint(x: photo.minX + 250 * s, y: photo.minY + 110 * s))
    hill.line(to: NSPoint(x: photo.minX + 320 * s, y: photo.minY + 170 * s))
    hill.line(to: NSPoint(x: photo.maxX, y: photo.minY + 80 * s))
    hill.line(to: NSPoint(x: photo.maxX, y: photo.minY))
    hill.line(to: NSPoint(x: photo.minX, y: photo.minY))
    hill.close()
    NSColor.white.withAlphaComponent(0.55).setFill()
    hill.fill()
    NSColor(srgbRed: 1.0, green: 0.82, blue: 0.25, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: photo.maxX - 120 * s, y: photo.maxY - 120 * s, width: 70 * s, height: 70 * s)).fill()
    // Sucher-Ecken
    NSColor.white.setStroke()
    let c = NSBezierPath()
    c.lineWidth = 44 * s
    c.lineCapStyle = .round
    c.lineJoinStyle = .round
    let f = NSRect(x: 230 * s, y: 250 * s, width: 564 * s, height: 500 * s), l = 130 * s
    for (p, dx, dy) in [(NSPoint(x: f.minX, y: f.maxY), 1.0, -1.0), (NSPoint(x: f.maxX, y: f.maxY), -1.0, -1.0),
                        (NSPoint(x: f.minX, y: f.minY), 1.0, 1.0), (NSPoint(x: f.maxX, y: f.minY), -1.0, 1.0)] {
        c.move(to: NSPoint(x: p.x, y: p.y + dy * l)); c.line(to: p); c.line(to: NSPoint(x: p.x + dx * l, y: p.y))
    }
    c.stroke()
    // Markierungsstift-Strich
    let mark = NSBezierPath()
    mark.lineWidth = 34 * s
    mark.lineCapStyle = .round
    mark.move(to: NSPoint(x: 560 * s, y: 190 * s))
    mark.curve(to: NSPoint(x: 840 * s, y: 300 * s), controlPoint1: NSPoint(x: 660 * s, y: 160 * s), controlPoint2: NSPoint(x: 780 * s, y: 200 * s))
    NSColor(srgbRed: 1.0, green: 0.30, blue: 0.35, alpha: 1).setStroke()
    mark.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
