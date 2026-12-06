// Zeichenfläche des Editors: Werkzeuge, Auswahl, Anfasser, Texteingabe, Zuschneiden.
import AppKit
import VisionKit

final class CanvasView: NSView, NSTextViewDelegate, ImageAnalysisOverlayViewDelegate {
    let doc: EditorDoc
    var zoom: CGFloat = 1 { didSet { updateSize(); needsDisplay = true; onStatus?() } }
    var tool: Tool = .select { didSet { if tool != oldValue { cancelCrop(); if tool != .select { selection = [] }; onTool?(); window?.invalidateCursorRects(for: self) } } }
    var selection: Set<UUID> = [] { didSet { needsDisplay = true; onSelection?() } }
    var cropRect: CGRect? { didSet { needsDisplay = true; onTool?() } }
    /// Vorlagen pro Werkzeug (Farben, Stärke …)
    var templates: [Tool: Element] = [:]

    var onSelection: (() -> Void)?
    var onTool: (() -> Void)?
    var onStatus: (() -> Void)?

    private enum Drag {
        case none
        case create(UUID)
        case move(CGPoint, [Element])
        case handle(Int, Element)
        case rubber(CGPoint)
        case crop(CGPoint)
    }
    private var drag: Drag = .none
    private var rubber: CGRect?
    private var dragCheckpointed = false
    private var textView: NSTextView?
    private var editingID: UUID?
    var mouseModel: CGPoint?
    /// Live Text: Text im Bild markieren wie in Vorschau (mit dem Auswahlwerkzeug über Text fahren).
    let liveText = ImageAnalysisOverlayView()
    private weak var analyzedImage: CGImage?

    init(doc: EditorDoc) {
        self.doc = doc
        super.init(frame: .zero)
        clipsToBounds = true
        liveText.preferredInteractionTypes = .textSelection
        liveText.isSupplementaryInterfaceHidden = true   // kein Live-Text-Knopf, Hervorheben läuft über ⇧⌘T
        liveText.delegate = self
        liveText.autoresizingMask = [.width, .height]
        addSubview(liveText)
        for t in Tool.allCases { templates[t] = Self.defaultTemplate(t) }
        updateSize()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    static func defaultTemplate(_ t: Tool) -> Element {
        var e = Element(kind: t)
        switch t {
        case .text: e.line = .red; e.fill = .clear; e.width = 0; e.shadow = false; e.fontSize = 20
        case .bubble: e.line = .black; e.fill = .white; e.width = 2; e.fontSize = 16
        case .counter: e.line = .white; e.fill = .red; e.width = 2
        case .highlight: e.fill = .yellow; e.shadow = false; e.amount = 10
        case .obfuscate: e.shadow = false; e.amount = 10
        case .freehand: e.width = 3
        default: break
        }
        return e
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func updateSize() {
        let s = CGSize(width: doc.size.width * zoom, height: doc.size.height * zoom)
        setFrameSize(s)
        liveText.frame = bounds
        liveText.setContentsRectNeedsUpdate()
        textView.map { positionTextView($0) }
        refreshLiveText()
    }

    func model(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x / zoom, y: p.y / zoom)
    }

    /// Text im Grundbild neu erkennen, wenn sich das Bild geändert hat (Zuschneiden, Drehen, Effekte).
    func refreshLiveText() {
        let img = doc.image
        guard analyzedImage !== img else { return }
        analyzedImage = img
        liveText.analysis = nil
        Task { @MainActor [weak self] in
            let a = await LiveText.analyze(img)
            guard let self, self.doc.image === img else { return }
            let highlighted = self.liveText.selectableItemsHighlighted
            self.liveText.analysis = a
            self.liveText.isSupplementaryInterfaceHidden = true
            self.liveText.selectableItemsHighlighted = highlighted
        }
    }

    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }

    func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldBeginAt point: CGPoint, forAnalysisType analysisType: ImageAnalysisOverlayView.InteractionTypes) -> Bool {
        liveTextAllowed(at: convert(point, from: overlayView))
    }

    /// Text markieren nur mit dem Auswahlwerkzeug und nicht über einem Objekt.
    private func liveTextAllowed(at viewPoint: NSPoint) -> Bool {
        guard tool == .select, cropRect == nil, editingID == nil else { return false }
        let p = CGPoint(x: viewPoint.x / zoom, y: viewPoint.y / zoom)
        return topElement(at: p) == nil && hitHandle(p) == nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, hit === liveText || hit.isDescendant(of: liveText) else { return hit }
        let local = convert(point, from: superview)
        let inOverlay = liveText.convert(point, from: superview)
        if liveTextAllowed(at: local), liveText.hasText(at: inOverlay) { return hit }
        return self
    }

    var selectedElements: [Element] { doc.elements.filter { selection.contains($0.id) } }
    private func index(_ id: UUID) -> Int? { doc.elements.firstIndex { $0.id == id } }

    // MARK: Zeichnen

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Schachbrett für transparente Bereiche
        NSColor(white: 0.85, alpha: 1).setFill(); bounds.fill()
        NSColor(white: 0.75, alpha: 1).setFill()
        let c: CGFloat = 8
        var y: CGFloat = 0, row = 0
        while y < bounds.height {
            var x: CGFloat = row % 2 == 0 ? 0 : c
            while x < bounds.width { NSRect(x: x, y: y, width: c, height: c).fill(); x += 2 * c }
            y += c; row += 1
        }

        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.interpolationQuality = zoom >= 2 ? .none : .high
        drawFlipped(ctx, doc.image, in: doc.imageRect)
        let env = RenderEnv(ctx: ctx, base: doc.image, scale: doc.scale, imageRect: doc.imageRect, filters: doc.filters, shadowScale: zoom)
        for e in doc.elements where e.id != editingID {
            Renderer.draw(e, number: doc.number(of: e), env: env)
        }
        // Textfeld, das gerade bearbeitet wird: nur Hintergrund/Blase zeigen
        if let id = editingID, let i = index(id) {
            var e = doc.elements[i]; e.text = ""
            Renderer.draw(e, number: 0, env: env)
        }
        ctx.restoreGState()

        drawSelection()
        drawCrop()
        if let r = rubber {
            let v = NSRect(x: r.minX * zoom, y: r.minY * zoom, width: r.width * zoom, height: r.height * zoom)
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill(); v.fill()
            NSColor.controlAccentColor.setStroke(); NSBezierPath(rect: v).stroke()
        }
    }

    private func v(_ r: CGRect) -> NSRect { NSRect(x: r.minX * zoom, y: r.minY * zoom, width: r.width * zoom, height: r.height * zoom) }
    private func v(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x * zoom, y: p.y * zoom) }

    /// Anfasser: 0-7 Rahmen (im Uhrzeigersinn ab oben links), 8/9 Linienenden, 10 Blasenspitze.
    private func handles(_ e: Element) -> [(Int, CGPoint)] {
        if e.isLineLike { return [(8, e.a), (9, e.b)] }
        let r = e.frame
        var h: [(Int, CGPoint)] = [
            (0, CGPoint(x: r.minX, y: r.minY)), (1, CGPoint(x: r.midX, y: r.minY)), (2, CGPoint(x: r.maxX, y: r.minY)),
            (3, CGPoint(x: r.maxX, y: r.midY)), (4, CGPoint(x: r.maxX, y: r.maxY)), (5, CGPoint(x: r.midX, y: r.maxY)),
            (6, CGPoint(x: r.minX, y: r.maxY)), (7, CGPoint(x: r.minX, y: r.midY)),
        ]
        if e.kind == .bubble { h.append((10, e.tail)) }
        return h
    }

    private func drawSelection() {
        let sel = selectedElements
        for e in sel {
            let box = NSBezierPath(rect: v(e.isLineLike ? e.rect : e.frame).insetBy(dx: -0.5, dy: -0.5))
            box.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.controlAccentColor.setStroke()
            if !e.isLineLike { box.stroke() }
            guard sel.count == 1 else { continue }
            for (i, p) in handles(e) {
                let q = v(p)
                let r = NSRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8)
                (i == 10 ? NSColor.systemOrange : NSColor.white).setFill()
                let path = i >= 8 ? NSBezierPath(ovalIn: r) : NSBezierPath(rect: r)
                path.fill()
                NSColor.controlAccentColor.setStroke()
                path.stroke()
            }
        }
    }

    private func drawCrop() {
        guard let c = cropRect else { return }
        let r = v(c)
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: r)); dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill(); dim.fill()
        let b = NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5))
        b.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.white.setStroke(); b.stroke()
        let label = "\(Int(c.width)) × \(Int(c.height))  ↩ zuschneiden · esc abbrechen" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
        let s = label.size(withAttributes: attrs)
        let box = NSRect(x: r.minX, y: max(0, r.minY - s.height - 8), width: s.width + 10, height: s.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill(); NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        label.draw(at: NSPoint(x: box.minX + 5, y: box.minY + 2), withAttributes: attrs)
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: tool == .select ? .arrow : (tool == .text || tool == .bubble ? .iBeam : .crosshair))
    }

    // MARK: Maus

    private func hitHandle(_ p: CGPoint) -> (Int, Element)? {
        guard selection.count == 1, let e = selectedElements.first else { return nil }
        let t = 6 / zoom
        for (i, h) in handles(e) where abs(h.x - p.x) <= t && abs(h.y - p.y) <= t { return (i, e) }
        return nil
    }

    func topElement(at p: CGPoint) -> Element? {
        doc.elements.reversed().first { $0.hit(p, tolerance: 4 / zoom) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if liveText.hasActiveTextSelection { liveText.resetSelection() }
        commitText()
        let p = model(event)
        dragCheckpointed = false

        if event.clickCount == 2, let e = topElement(at: p), e.kind == .text || e.kind == .bubble {
            tool = .select
            selection = [e.id]
            beginEditing(e.id)
            return
        }

        switch tool {
        case .select:
            if let (i, e) = hitHandle(p) { drag = .handle(i, e); return }
            if let e = topElement(at: p) {
                if event.modifierFlags.contains(.shift) {
                    if selection.contains(e.id) { selection.remove(e.id) } else { selection.insert(e.id) }
                } else if !selection.contains(e.id) {
                    selection = [e.id]
                }
                if event.modifierFlags.contains(.option) {      // ⌥-Ziehen dupliziert
                    duplicateSelection(offset: 0)
                }
                drag = .move(p, selectedElements)
            } else {
                if !event.modifierFlags.contains(.shift) { selection = [] }
                drag = .rubber(p)
            }
        case .crop:
            drag = .crop(p)
            cropRect = CGRect(origin: p, size: .zero)
        default:
            // Klick auf ein Objekt mit Anfassern im Zeichenwerkzeug? -> Anfasser bedienen
            if let (i, e) = hitHandle(p) { drag = .handle(i, e); return }
            doc.checkpoint()
            dragCheckpointed = true
            var e = templates[tool] ?? Element(kind: tool)
            e.id = UUID()
            e.kind = tool
            e.a = p; e.b = p
            if tool == .freehand { e.points = [p] }
            doc.elements.append(e)
            selection = [e.id]
            drag = .create(e.id)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = model(event)
        mouseModel = p
        autoscroll(with: event)
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            break
        case .create(let id):
            guard let i = index(id) else { break }
            var e = doc.elements[i]
            if e.kind == .freehand {
                e.points.append(p)
            } else {
                if shift { p = constrain(e.a, p, line: e.isLineLike) }
                e.b = p
            }
            doc.elements[i] = e
        case .move(let start, let originals):
            ensureCheckpoint()
            var dx = p.x - start.x, dy = p.y - start.y
            if shift { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            for o in originals { if let i = index(o.id) { doc.elements[i] = o.moved(dx, dy) } }
        case .handle(let h, let original):
            ensureCheckpoint()
            guard let i = index(original.id) else { break }
            doc.elements[i] = resized(original, handle: h, to: p, keepAspect: shift)
        case .rubber(let start):
            rubber = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            let hits = doc.elements.filter { rubber!.intersects($0.isLineLike ? $0.rect.insetBy(dx: -1, dy: -1) : $0.frame) }.map(\.id)
            selection = Set(hits)
        case .crop(let start):
            let q = CGPoint(x: max(0, min(doc.size.width, p.x)), y: max(0, min(doc.size.height, p.y)))
            cropRect = CGRect(x: min(start.x, q.x), y: min(start.y, q.y), width: abs(q.x - start.x), height: abs(q.y - start.y))
        }
        needsDisplay = true
        onStatus?()
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none; rubber = nil; needsDisplay = true; onSelection?() }
        switch drag {
        case .create(let id):
            guard let i = index(id) else { return }
            var e = doc.elements[i]
            let r = e.rect
            let tiny = r.width < 4 && r.height < 4
            switch e.kind {
            case .counter:
                let d: CGFloat = 30
                e.a = CGPoint(x: e.a.x - d / 2, y: e.a.y - d / 2); e.b = CGPoint(x: e.a.x + d, y: e.a.y + d)
            case .text, .bubble:
                if tiny {
                    e.b = CGPoint(x: e.a.x + 220, y: e.a.y + Renderer.textHeight("X", width: 200, size: e.fontSize, bold: e.bold) + 20)
                }
                if e.kind == .bubble {
                    let rr = e.rect
                    e.tail = CGPoint(x: rr.minX - 30, y: rr.maxY + 40)
                }
            case .freehand:
                if e.points.count < 2 { e.points.append(CGPoint(x: e.a.x + 0.1, y: e.a.y + 0.1)) }
            default:
                if tiny {   // Klick ohne Ziehen erzeugt nichts
                    doc.elements.remove(at: i)
                    selection = []
                    return
                }
            }
            doc.elements[i] = e
            if e.kind == .text || e.kind == .bubble { beginEditing(e.id, isNew: true) }
        case .crop:
            if let c = cropRect, c.width < 3 || c.height < 3 { cropRect = nil }
        default:
            break
        }
    }

    private func ensureCheckpoint() {
        if !dragCheckpointed { doc.checkpoint(); dragCheckpointed = true }
    }

    private func constrain(_ a: CGPoint, _ p: CGPoint, line: Bool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if line {   // auf 45°-Schritte einrasten
            let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
        }
        let d = max(abs(dx), abs(dy))   // Quadrat / Kreis
        return CGPoint(x: a.x + (dx < 0 ? -d : d), y: a.y + (dy < 0 ? -d : d))
    }

    private func resized(_ e: Element, handle h: Int, to p: CGPoint, keepAspect: Bool) -> Element {
        if h == 8 { var n = e; n.a = keepAspect ? constrain(e.b, p, line: true) : p; return n }
        if h == 9 { var n = e; n.b = keepAspect ? constrain(e.a, p, line: true) : p; return n }
        if h == 10 { var n = e; n.tail = p; return n }
        let r = e.frame
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch h {
        case 0: minX = p.x; minY = p.y
        case 1: minY = p.y
        case 2: maxX = p.x; minY = p.y
        case 3: maxX = p.x
        case 4: maxX = p.x; maxY = p.y
        case 5: maxY = p.y
        case 6: minX = p.x; maxY = p.y
        case 7: minX = p.x
        default: break
        }
        var nr = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(2, abs(maxX - minX)), height: max(2, abs(maxY - minY)))
        if keepAspect, r.width > 0, r.height > 0, [0, 2, 4, 6].contains(h) {
            let f = max(nr.width / r.width, nr.height / r.height)
            nr.size = CGSize(width: r.width * f, height: r.height * f)
            if h == 0 || h == 6 { nr.origin.x = r.maxX - nr.width }
            if h == 0 || h == 2 { nr.origin.y = r.maxY - nr.height }
        }
        var n = e.refit(from: r, to: nr)
        if e.kind == .bubble { n.tail = e.tail }   // Spitze bleibt stehen
        return n
    }

    override func mouseMoved(with event: NSEvent) {
        mouseModel = model(event)
        onStatus?()
    }

    // MARK: Tastatur

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        switch event.keyCode {
        case 53:   // Esc
            if cropRect != nil { cancelCrop() } else if !selection.isEmpty { selection = [] } else { tool = .select }
            return
        case 36, 76:
            if cropRect != nil { applyCrop(); return }
            if selection.count == 1, let e = selectedElements.first, e.kind == .text || e.kind == .bubble { beginEditing(e.id); return }
        case 51, 117:
            deleteSelection(); return
        case 123, 124, 125, 126:
            guard !selection.isEmpty else { break }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let d: (CGFloat, CGFloat) = [123: (-step, 0), 124: (step, 0), 125: (0, step), 126: (0, -step)][event.keyCode]!
            if !event.isARepeat { doc.checkpoint() }
            doc.elements = doc.elements.map { selection.contains($0.id) ? $0.moved(d.0, d.1) : $0 }
            needsDisplay = true
            return
        default:
            break
        }
        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let t = Tool.allCases.first(where: { $0.key == ch }) {
            tool = t
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Bearbeiten

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        doc.elements.removeAll { selection.contains($0.id) }
        selection = []
    }

    func duplicateSelection(offset: CGFloat = 12) {
        let sel = selectedElements
        guard !sel.isEmpty else { return }
        doc.checkpoint()
        var ids: Set<UUID> = []
        for e in sel {
            var c = e.moved(offset, offset)
            c.id = UUID()
            doc.elements.append(c)
            ids.insert(c.id)
        }
        selection = ids
    }

    func selectAll() { tool = .select; selection = Set(doc.elements.map(\.id)) }

    func reorder(toFront: Bool, fully: Bool) {
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        let sel = doc.elements.filter { selection.contains($0.id) }
        var rest = doc.elements.filter { !selection.contains($0.id) }
        if fully {
            rest = toFront ? rest + sel : sel + rest
        } else {
            // um eine Ebene verschieben
            var arr = doc.elements
            let idx = arr.indices.filter { selection.contains(arr[$0].id) }
            if toFront {
                for i in idx.reversed() where i + 1 < arr.count && !selection.contains(arr[i + 1].id) { arr.swapAt(i, i + 1) }
            } else {
                for i in idx where i > 0 && !selection.contains(arr[i - 1].id) { arr.swapAt(i, i - 1) }
            }
            rest = arr
        }
        doc.elements = rest
        needsDisplay = true
    }

    /// Eigenschaft auf Auswahl und Werkzeug-Vorlage anwenden.
    func applyProperty(_ change: (inout Element) -> Void) {
        let targetTool = selection.count == 1 ? selectedElements.first!.kind : tool
        if var t = templates[targetTool] { change(&t); templates[targetTool] = t }
        guard !selection.isEmpty else { return }
        doc.checkpoint()
        doc.elements = doc.elements.map { e in
            guard selection.contains(e.id) else { return e }
            var m = e; change(&m)
            if m.kind == .text { m = fitText(m) }
            return m
        }
        needsDisplay = true
    }

    // MARK: Zuschneiden

    func applyCrop() {
        guard let c = cropRect else { return }
        cropRect = nil
        doc.crop(c)
        tool = .select
    }
    func cancelCrop() { if cropRect != nil { cropRect = nil } }

    // MARK: Text

    func beginEditing(_ id: UUID, isNew: Bool = false) {
        guard let i = index(id) else { return }
        let e = doc.elements[i]
        commitText()
        if !isNew { doc.checkpoint() }
        editingID = id
        let tv = NSTextView(frame: .zero)
        tv.delegate = self
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.allowsUndo = true
        tv.string = e.text
        tv.font = NSFont.systemFont(ofSize: e.fontSize * zoom, weight: e.bold ? .bold : .regular)
        tv.textColor = e.line.ns
        tv.insertionPointColor = e.line.ns
        tv.alignment = e.kind == .bubble ? .center : .left
        addSubview(tv)
        textView = tv
        positionTextView(tv)
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    private func positionTextView(_ tv: NSTextView) {
        guard let id = editingID, let i = index(id) else { return }
        let e = doc.elements[i]
        let inset: CGSize = e.kind == .bubble ? CGSize(width: 10, height: 8) : CGSize(width: 4, height: 4)
        let r = e.rect.insetBy(dx: inset.width, dy: inset.height)
        tv.frame = v(r)
        tv.textContainer?.containerSize = NSSize(width: r.width * zoom, height: .greatestFiniteMagnitude)
        tv.font = NSFont.systemFont(ofSize: e.fontSize * zoom, weight: e.bold ? .bold : .regular)
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = textView, let id = editingID, let i = index(id) else { return }
        var e = doc.elements[i]
        e.text = tv.string
        doc.elements[i] = e.kind == .text ? fitText(e) : e
        positionTextView(tv)
        needsDisplay = true
    }

    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(cancelOperation(_:)) { commitText(); window?.makeFirstResponder(self); return true }
        if sel == #selector(insertNewline(_:)), NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            commitText(); window?.makeFirstResponder(self); return true
        }
        return false
    }

    /// Textfeld so hoch machen, wie der Text braucht.
    private func fitText(_ e: Element) -> Element {
        var m = e
        let r = e.rect
        let h = Renderer.textHeight(e.text, width: r.width - 8, size: e.fontSize, bold: e.bold) + 8
        m.a = CGPoint(x: r.minX, y: r.minY)
        m.b = CGPoint(x: r.maxX, y: r.minY + max(h, r.height))
        return m
    }

    func commitText() {
        guard let tv = textView, let id = editingID else { return }
        textView = nil
        editingID = nil
        tv.removeFromSuperview()
        if let i = index(id) {
            if tv.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                doc.elements.remove(at: i)
                selection.remove(id)
            } else {
                doc.elements[i].text = tv.string
            }
        }
        needsDisplay = true
    }
}
