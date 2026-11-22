// Editor-Objekte: Datenmodell, Zeichnen, Treffertest. Koordinaten in Punkten, Ursprung oben links.
import AppKit
import CoreImage

struct RGBA: Codable, Equatable {
    var r, g, b, a: CGFloat
    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB) ?? .black
        r = s.redComponent; g = s.greenComponent; b = s.blueComponent; a = s.alphaComponent
    }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { ns.cgColor }
    var visible: Bool { a > 0.01 }
    static let clear = RGBA(0, 0, 0, 0)
    static let red = RGBA(0.93, 0.18, 0.18)
    static let white = RGBA(1, 1, 1)
    static let black = RGBA(0, 0, 0)
    static let yellow = RGBA(1, 0.92, 0.2)
}

enum Tool: String, CaseIterable, Codable {
    case select, rect, ellipse, line, arrow, freehand, text, bubble, counter, highlight, obfuscate, crop

    var title: String {
        switch self {
        case .select: return "Auswählen (V)"
        case .rect: return "Rechteck (R)"
        case .ellipse: return "Ellipse (E)"
        case .line: return "Linie (L)"
        case .arrow: return "Pfeil (A)"
        case .freehand: return "Freihand (F)"
        case .text: return "Text (T)"
        case .bubble: return "Sprechblase (S)"
        case .counter: return "Zähler (I)"
        case .highlight: return "Hervorheben (H)"
        case .obfuscate: return "Unkenntlich machen (O)"
        case .crop: return "Zuschneiden (C)"
        }
    }
    var key: Character {
        switch self {
        case .select: return "v"
        case .rect: return "r"
        case .ellipse: return "e"
        case .line: return "l"
        case .arrow: return "a"
        case .freehand: return "f"
        case .text: return "t"
        case .bubble: return "s"
        case .counter: return "i"
        case .highlight: return "h"
        case .obfuscate: return "o"
        case .crop: return "c"
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "scribble"
        case .text: return "textformat"
        case .bubble: return "bubble.left"
        case .counter: return "1.circle"
        case .highlight: return "highlighter"
        case .obfuscate: return "square.grid.3x3.fill"
        case .crop: return "crop"
        }
    }
}

enum HighlightMode: String, Codable, CaseIterable {
    case text, area, grayscale, magnify
    var title: String {
        switch self {
        case .text: return "Text markieren"
        case .area: return "Bereich hervorheben"
        case .grayscale: return "Rest in Graustufen"
        case .magnify: return "Vergrößern"
        }
    }
}

enum ObfuscateMode: String, Codable, CaseIterable {
    case pixelize, blur
    var title: String { self == .pixelize ? "Verpixeln" : "Weichzeichnen" }
}

enum ArrowHeads: String, Codable, CaseIterable {
    case end, start, both, none
    var title: String {
        switch self {
        case .end: return "Spitze am Ende"
        case .start: return "Spitze am Anfang"
        case .both: return "Beide Spitzen"
        case .none: return "Keine Spitze"
        }
    }
}

struct Element: Codable, Identifiable {
    var id = UUID()
    var kind: Tool
    var a: CGPoint = .zero          // Startpunkt bzw. Ecke
    var b: CGPoint = .zero          // Endpunkt bzw. Gegenecke
    var points: [CGPoint] = []      // Freihand
    var tail: CGPoint = .zero       // Spitze der Sprechblase
    var line: RGBA = .red
    var fill: RGBA = .clear
    var width: CGFloat = 2
    var shadow = true
    var text = ""
    var fontSize: CGFloat = 20
    var bold = false
    var arrows: ArrowHeads = .end
    var hmode: HighlightMode = .text
    var omode: ObfuscateMode = .pixelize
    var amount: CGFloat = 10

    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)) }
    var isLineLike: Bool { kind == .line || kind == .arrow }

    /// Umriss inkl. Linienbreite, Freihandpunkten und Blasenspitze.
    var bounds: CGRect {
        var r: CGRect
        switch kind {
        case .freehand: r = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        case .bubble: r = rect.union(CGRect(origin: tail, size: .zero))
        default: r = rect
        }
        return r.insetBy(dx: -width - 6, dy: -width - 6)
    }

    func mapped(_ f: (CGPoint) -> CGPoint) -> Element {
        var e = self
        e.a = f(a); e.b = f(b); e.tail = f(tail)
        e.points = points.map(f)
        return e
    }
    func moved(_ dx: CGFloat, _ dy: CGFloat) -> Element { mapped { CGPoint(x: $0.x + dx, y: $0.y + dy) } }

    /// Bildet das Rechteck `from` auf `to` ab (für Größenänderung über Anfasser).
    func refit(from: CGRect, to: CGRect) -> Element {
        let sx = from.width > 0.001 ? to.width / from.width : 1
        let sy = from.height > 0.001 ? to.height / from.height : 1
        return mapped { CGPoint(x: to.minX + ($0.x - from.minX) * sx, y: to.minY + ($0.y - from.minY) * sy) }
    }

    /// Rahmen, den die Anfasser bearbeiten.
    var frame: CGRect {
        kind == .freehand ? points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } : rect
    }

    func hit(_ p: CGPoint, tolerance t: CGFloat) -> Bool {
        switch kind {
        case .line, .arrow:
            return distance(p, a, b) <= width / 2 + t
        case .freehand:
            guard points.count > 1 else { return points.first.map { hypot($0.x - p.x, $0.y - p.y) <= t + width } ?? false }
            for i in 1..<points.count where distance(p, points[i - 1], points[i]) <= width / 2 + t { return true }
            return false
        case .bubble:
            return rect.insetBy(dx: -t, dy: -t).contains(p) || distance(p, CGPoint(x: rect.midX, y: rect.midY), tail) <= t
        default:
            return rect.insetBy(dx: -t, dy: -t).contains(p)
        }
    }
}

func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

/// Gefilterte Fassungen des Grundbilds (verpixelt, weich, grau), zwischengespeichert.
final class FilterCache {
    private var cache: [String: CGImage] = [:]
    private let ci = CIContext(options: [.useSoftwareRenderer: false])
    private(set) var base: CGImage?

    func reset(_ img: CGImage) {
        if base !== img { cache = [:]; base = img }
    }

    func image(_ key: String, scale: CGFloat, _ make: (CIImage) -> CIImage?) -> CGImage? {
        guard let base else { return nil }
        if let c = cache[key] { return c }
        let input = CIImage(cgImage: base)
        guard let out = make(input), let cg = ci.createCGImage(out, from: input.extent) else { return nil }
        cache[key] = cg
        return cg
    }

    func pixelized(_ size: CGFloat, scale: CGFloat) -> CGImage? {
        image("px\(size)", scale: scale) { img in
            let f = CIFilter(name: "CIPixellate")!
            f.setValue(img.clampedToExtent(), forKey: kCIInputImageKey)
            f.setValue(max(2, size * scale), forKey: kCIInputScaleKey)
            f.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
            return f.outputImage?.cropped(to: img.extent)
        }
    }
    func blurred(_ radius: CGFloat, scale: CGFloat) -> CGImage? {
        image("bl\(radius)", scale: scale) { img in
            img.clampedToExtent().applyingGaussianBlur(sigma: Double(max(1, radius * scale))).cropped(to: img.extent)
        }
    }
    func gray(scale: CGFloat) -> CGImage? {
        image("gray", scale: scale) { img in
            img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        }
    }
}

/// Zeichnet ein CGImage richtig herum in einen gespiegelten (oben-links) Kontext.
func drawFlipped(_ ctx: CGContext, _ img: CGImage, in r: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: 0, y: r.origin.y + r.height)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(img, in: CGRect(x: r.origin.x, y: 0, width: r.width, height: r.height))
    ctx.restoreGState()
}

struct RenderEnv {
    let ctx: CGContext
    let base: CGImage
    let scale: CGFloat           // Pixel pro Punkt des Grundbilds
    let imageRect: CGRect        // Grundbild in Punkten
    let filters: FilterCache
    let shadowScale: CGFloat     // Gerätefaktor für Schatten (Schatten ignorieren die CTM)
}

enum Renderer {
    static func draw(_ e: Element, number: Int, env: RenderEnv) {
        let ctx = env.ctx
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        func shadowOn() {
            guard e.shadow else { return }
            let s = env.shadowScale
            ctx.setShadow(offset: CGSize(width: 2 * s, height: -2 * s), blur: 4 * s, color: CGColor(gray: 0, alpha: 0.5))
        }

        switch e.kind {
        case .rect, .ellipse:
            let r = e.rect
            let path = e.kind == .rect ? CGPath(rect: r, transform: nil) : CGPath(ellipseIn: r, transform: nil)
            shadowOn()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if e.fill.visible { ctx.setFillColor(e.fill.cg); ctx.addPath(path); ctx.fillPath() }
            if e.width > 0 && e.line.visible { ctx.setStrokeColor(e.line.cg); ctx.setLineWidth(e.width); ctx.addPath(path); ctx.strokePath() }
            ctx.endTransparencyLayer()

        case .line, .arrow:
            shadowOn()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setStrokeColor(e.line.cg)
            ctx.setFillColor(e.line.cg)
            ctx.setLineWidth(e.width)
            var start = e.a, end = e.b
            let head = max(10, e.width * 4)
            if e.kind == .arrow {
                if e.arrows == .end || e.arrows == .both { end = arrowHead(ctx, from: e.a, to: e.b, size: head) }
                if e.arrows == .start || e.arrows == .both { start = arrowHead(ctx, from: e.b, to: e.a, size: head) }
            }
            ctx.move(to: start); ctx.addLine(to: end); ctx.strokePath()
            ctx.endTransparencyLayer()

        case .freehand:
            guard let first = e.points.first else { return }
            shadowOn()
            ctx.setStrokeColor(e.line.cg)
            ctx.setLineWidth(e.width)
            ctx.move(to: first)
            if e.points.count == 1 { ctx.addLine(to: first) }
            // geglättet über Mittelpunkte
            for i in 1..<max(1, e.points.count) {
                let p0 = e.points[i - 1], p1 = e.points[i]
                ctx.addQuadCurve(to: CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2), control: p0)
            }
            if let last = e.points.last { ctx.addLine(to: last) }
            ctx.strokePath()

        case .text:
            let r = e.rect
            shadowOn()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if e.fill.visible { ctx.setFillColor(e.fill.cg); ctx.fill(r) }
            drawText(e.text, in: r.insetBy(dx: 4, dy: 4), color: e.line.ns, size: e.fontSize, bold: e.bold, center: false)
            ctx.endTransparencyLayer()

        case .bubble:
            let r = e.rect
            let path = bubblePath(r, tail: e.tail)
            shadowOn()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if e.fill.visible { ctx.setFillColor(e.fill.cg); ctx.addPath(path); ctx.fillPath() }
            if e.width > 0 && e.line.visible { ctx.setStrokeColor(e.line.cg); ctx.setLineWidth(e.width); ctx.addPath(path); ctx.strokePath() }
            drawText(e.text, in: r.insetBy(dx: 10, dy: 8), color: e.line.ns, size: e.fontSize, bold: e.bold, center: true)
            ctx.endTransparencyLayer()

        case .counter:
            let r = e.rect
            let d = min(r.width, r.height)
            let c = CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)
            shadowOn()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(e.fill.visible ? e.fill.cg : RGBA.red.cg)
            ctx.fillEllipse(in: c)
            if e.width > 0 && e.line.visible {
                ctx.setStrokeColor(e.line.cg); ctx.setLineWidth(e.width); ctx.strokeEllipse(in: c.insetBy(dx: e.width / 2, dy: e.width / 2))
            }
            let f = e.fill.visible ? e.fill : RGBA.red
            let lum = 0.299 * f.r + 0.587 * f.g + 0.114 * f.b
            let size = d * 0.55
            let font = NSFont.systemFont(ofSize: size, weight: .bold)
            let str = "\(number)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: lum > 0.6 ? NSColor.black : NSColor.white]
            let ts = str.size(withAttributes: attrs)
            str.draw(at: CGPoint(x: c.midX - ts.width / 2, y: c.midY - ts.height / 2), withAttributes: attrs)
            ctx.endTransparencyLayer()

        case .highlight:
            let r = e.rect
            switch e.hmode {
            case .text:
                ctx.setBlendMode(.multiply)
                ctx.setFillColor((e.fill.visible ? e.fill : .yellow).cg)
                ctx.fill(r)
            case .area:
                ctx.addRect(env.imageRect); ctx.addRect(r)
                ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
                ctx.fillPath(using: .evenOdd)
            case .grayscale:
                guard let g = env.filters.gray(scale: env.scale) else { break }
                ctx.addRect(env.imageRect); ctx.addRect(r)
                ctx.clip(using: .evenOdd)
                drawFlipped(ctx, g, in: env.imageRect)
            case .magnify:
                let f = max(1.2, e.amount / 5)   // amount 10 = 2-fach
                let src = CGRect(x: r.midX - r.width / f / 2, y: r.midY - r.height / f / 2, width: r.width / f, height: r.height / f)
                let px = CGRect(x: src.minX * env.scale, y: src.minY * env.scale, width: src.width * env.scale, height: src.height * env.scale).integral
                if let crop = env.base.cropping(to: px) {
                    ctx.addRect(r); ctx.clip()
                    drawFlipped(ctx, crop, in: r)
                }
                ctx.resetClip()
                ctx.setStrokeColor(CGColor(gray: 0.3, alpha: 1)); ctx.setLineWidth(1); ctx.stroke(r)
            }

        case .obfuscate:
            let img = e.omode == .pixelize ? env.filters.pixelized(e.amount, scale: env.scale) : env.filters.blurred(e.amount, scale: env.scale)
            guard let img else { break }
            ctx.addRect(e.rect); ctx.clip()
            drawFlipped(ctx, img, in: env.imageRect)

        case .select, .crop:
            break
        }
    }

    /// Zeichnet die Pfeilspitze und liefert den Punkt, an dem die Linie enden soll.
    static func arrowHead(_ ctx: CGContext, from a: CGPoint, to b: CGPoint, size: CGFloat) -> CGPoint {
        let ang = atan2(b.y - a.y, b.x - a.x)
        let spread: CGFloat = .pi / 7
        let p1 = CGPoint(x: b.x - size * cos(ang - spread), y: b.y - size * sin(ang - spread))
        let p2 = CGPoint(x: b.x - size * cos(ang + spread), y: b.y - size * sin(ang + spread))
        ctx.move(to: b); ctx.addLine(to: p1); ctx.addLine(to: p2); ctx.closePath(); ctx.fillPath()
        let back = size * cos(spread) * 0.8
        return CGPoint(x: b.x - back * cos(ang), y: b.y - back * sin(ang))
    }

    static func bubblePath(_ r: CGRect, tail: CGPoint) -> CGPath {
        let p = CGMutablePath()
        let rad = min(14, min(r.width, r.height) / 3)
        p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
        if !r.contains(tail) {
            let c = CGPoint(x: r.midX, y: r.midY)
            let ang = atan2(tail.y - c.y, tail.x - c.x)
            let base = min(r.width, r.height) * 0.18
            let n = CGPoint(x: -sin(ang) * base, y: cos(ang) * base)
            let t = CGMutablePath()
            t.move(to: CGPoint(x: c.x + n.x, y: c.y + n.y))
            t.addLine(to: tail)
            t.addLine(to: CGPoint(x: c.x - n.x, y: c.y - n.y))
            t.closeSubpath()
            return p.union(t)
        }
        return p
    }

    static func drawText(_ s: String, in r: CGRect, color: NSColor, size: CGFloat, bold: Bool, center: Bool) {
        let para = NSMutableParagraphStyle()
        para.alignment = center ? .center : .left
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
            .foregroundColor: color, .paragraphStyle: para,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        var box = r
        if center {
            let h = str.boundingRect(with: CGSize(width: r.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            box = CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
        }
        str.draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }

    static func textHeight(_ s: String, width: CGFloat, size: CGFloat, bold: Bool) -> CGFloat {
        let str = NSAttributedString(string: s.isEmpty ? "X" : s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)])
        return ceil(str.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }
}
