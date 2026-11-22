// Editor-Dokument: Grundbild + Objekte, Rückgängig/Wiederholen, Bild-Operationen, Projektdatei.
import AppKit
import CoreImage

final class EditorDoc {
    struct State { let image: CGImage; let scale: CGFloat; let elements: [Element] }

    var image: CGImage { didSet { filters.reset(image) } }
    var scale: CGFloat
    var elements: [Element] = []
    var title: String
    var fileURL: URL?
    var dirty = false
    let filters = FilterCache()
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    var onChange: (() -> Void)?

    init(shot: Shot) {
        image = shot.image
        scale = shot.scale
        title = shot.title
        filters.reset(image)
    }

    var size: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
    var imageRect: CGRect { CGRect(origin: .zero, size: size) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private var state: State { State(image: image, scale: scale, elements: elements) }
    private func apply(_ s: State) { image = s.image; scale = s.scale; elements = s.elements }

    /// Vor jeder Änderung aufrufen.
    func checkpoint() {
        undoStack.append(state)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        dirty = true
    }
    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(state); apply(s); dirty = true; onChange?()
    }
    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(state); apply(s); dirty = true; onChange?()
    }

    func number(of e: Element) -> Int {
        var n = 0
        for x in elements where x.kind == .counter {
            n += 1
            if x.id == e.id { return n }
        }
        return n
    }

    // MARK: Rendern

    /// Alles in ein Bild in voller Pixelgröße.
    func render(skip: Set<UUID> = []) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard !elements.isEmpty else { return ctx.makeImage() ?? image }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let env = RenderEnv(ctx: ctx, base: image, scale: scale, imageRect: imageRect, filters: filters, shadowScale: scale)
        for e in elements where !skip.contains(e.id) { Renderer.draw(e, number: number(of: e), env: env) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? image
    }

    func shot() -> Shot { Shot(image: render(), scale: scale, title: title) }

    // MARK: Bild-Operationen (Objekte bleiben bearbeitbar)

    func crop(_ r: CGRect) {
        let rr = r.intersection(imageRect).integral
        guard rr.width >= 1, rr.height >= 1 else { return }
        let px = CGRect(x: rr.minX * scale, y: rr.minY * scale, width: rr.width * scale, height: rr.height * scale).integral
        guard let c = image.cropping(to: px) else { return }
        checkpoint()
        image = c
        elements = elements.map { $0.moved(-rr.minX, -rr.minY) }
        onChange?()
    }

    func rotate(clockwise: Bool) {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: h, height: w, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        // CG-Koordinaten (unten links): im Uhrzeigersinn = -90°
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(w))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(h), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return }
        checkpoint()
        let old = size
        image = out
        // Editor-Koordinaten (oben links): cw (x,y) -> (H - y, x), ccw (x,y) -> (y, W - x)
        elements = elements.map { e in
            e.mapped { p in clockwise ? CGPoint(x: old.height - p.y, y: p.x) : CGPoint(x: p.y, y: old.width - p.x) }
        }
        onChange?()
    }

    func resize(to newPx: CGSize) {
        let w = Int(newPx.width), h = Int(newPx.height)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return }
        checkpoint()
        let fx = CGFloat(w) / CGFloat(image.width), fy = CGFloat(h) / CGFloat(image.height)
        image = out
        elements = elements.map { e in
            var m = e.mapped { CGPoint(x: $0.x * fx, y: $0.y * fy) }
            let f = (fx + fy) / 2
            m.width *= f; m.fontSize *= f
            return m
        }
        onChange?()
    }

    /// Effekte verschmelzen die Objekte mit dem Bild (wie beim Anwenden eines Filters).
    func applyEffect(_ effect: (CGImage, CGFloat) -> CGImage?) {
        let flat = render()
        guard let out = effect(flat, scale) else { return }
        checkpoint()
        image = out
        elements = []
        onChange?()
    }

    // MARK: Projektdatei (.bildfang)

    struct Project: Codable {
        var version = 1
        var scale: CGFloat
        var title: String
        var image: Data
        var elements: [Element]
    }

    func projectData() -> Data? {
        guard let png = Output.encode(Shot(image: image, scale: scale, title: title), format: .png) else { return nil }
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        return try? enc.encode(Project(scale: scale, title: title, image: png, elements: elements))
    }

    static func load(project data: Data) -> (Shot, [Element])? {
        guard let p = try? JSONDecoder().decode(Project.self, from: data),
              let src = CGImageSourceCreateWithData(p.image as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return (Shot(image: img, scale: p.scale, title: p.title), p.elements)
    }

    static func loadImage(_ url: URL) -> Shot? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        let scale = dpi >= 140 ? 2.0 : 1.0
        return Shot(image: img, scale: scale, title: url.deletingPathExtension().lastPathComponent)
    }
}

// MARK: - Effekte

enum Effects {
    static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func ci(_ img: CGImage, _ f: (CIImage) -> CIImage) -> CGImage? {
        let input = CIImage(cgImage: img)
        return CIContext().createCGImage(f(input), from: input.extent)
    }

    static func grayscale(_ img: CGImage, _ s: CGFloat) -> CGImage? {
        ci(img) { $0.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0]) }
    }

    static func invert(_ img: CGImage, _ s: CGFloat) -> CGImage? {
        ci(img) { $0.applyingFilter("CIColorInvert") }
    }

    static func border(_ color: NSColor, width pts: CGFloat) -> (CGImage, CGFloat) -> CGImage? {
        { img, s in
            let b = Int(pts * s)
            guard let ctx = context(img.width + 2 * b, img.height + 2 * b) else { return nil }
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            ctx.draw(img, in: CGRect(x: b, y: b, width: img.width, height: img.height))
            return ctx.makeImage()
        }
    }

    static func dropShadow(_ img: CGImage, _ s: CGFloat) -> CGImage? {
        let m = Int(18 * s)
        guard let ctx = context(img.width + 2 * m, img.height + 2 * m) else { return nil }
        ctx.setShadow(offset: CGSize(width: 4 * s, height: -4 * s), blur: 12 * s, color: CGColor(gray: 0, alpha: 0.6))
        ctx.draw(img, in: CGRect(x: m, y: m, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// Abgerissene Kanten: gezackter Rand mit Schatten.
    static func tornEdges(_ img: CGImage, _ s: CGFloat) -> CGImage? {
        let m = Int(18 * s)
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let tooth = 12 * s, depth = 7 * s
        var rng = SystemRandomNumberGenerator()
        func j() -> CGFloat { CGFloat.random(in: 0...depth, using: &rng) }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: j()))
        var x: CGFloat = 0
        while x < w { x = min(w, x + tooth); path.addLine(to: CGPoint(x: x, y: j())) }               // unten
        var y: CGFloat = 0
        while y < h { y = min(h, y + tooth); path.addLine(to: CGPoint(x: w - j(), y: y)) }           // rechts
        x = w
        while x > 0 { x = max(0, x - tooth); path.addLine(to: CGPoint(x: x, y: h - j())) }           // oben
        y = h
        while y > 0 { y = max(0, y - tooth); path.addLine(to: CGPoint(x: j(), y: y)) }               // links
        path.closeSubpath()
        guard let ctx = context(img.width + 2 * m, img.height + 2 * m) else { return nil }
        ctx.translateBy(x: CGFloat(m), y: CGFloat(m))
        ctx.setShadow(offset: CGSize(width: 3 * s, height: -3 * s), blur: 8 * s, color: CGColor(gray: 0, alpha: 0.55))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.endTransparencyLayer()
        return ctx.makeImage()
    }
}
