// Aufnahme: Bildschirme einfrieren, Bereich/Fenster wählen, Fenster sauber per ScreenCaptureKit holen.
import AppKit
import ScreenCaptureKit

/// Eine fertige Aufnahme. scale = Pixel pro Punkt (2 auf Retina).
struct Shot {
    var image: CGImage
    var scale: CGFloat
    var title: String
    var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
    var nsImage: NSImage { NSImage(cgImage: image, size: pointSize) }
}

struct Frozen {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

/// Fenster auf dem Bildschirm, Rahmen in Cocoa-Koordinaten (Ursprung unten links).
struct WinInfo {
    let id: CGWindowID
    let frame: NSRect
    let title: String
}

enum CaptureMode { case region, lastRegion, window, fullscreen, ocr }

enum CaptureError: Error { case noDisplay }

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

@MainActor
final class Capturer {
    static let shared = Capturer()
    private var busy = false
    private var overlay: SelectionOverlay?

    func start(_ mode: CaptureMode) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            await run(mode)
            busy = false
        }
    }

    private func run(_ mode: CaptureMode) async {
        let p = Prefs.shared
        if p.delay > 0 { try? await Task.sleep(nanoseconds: UInt64(p.delay) * 1_000_000_000) }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let frozen = try await freeze(content)
            guard !frozen.isEmpty else { throw CaptureError.noDisplay }
            switch mode {
            case .fullscreen:
                let mouse = NSEvent.mouseLocation
                let rect: NSRect
                if p.fullscreenAll {
                    rect = frozen.map(\.screen.frame).reduce(NSRect.null) { $0.union($1) }
                } else {
                    rect = (frozen.first { NSMouseInRect(mouse, $0.screen.frame, false) } ?? frozen[0]).screen.frame
                }
                finish(compose(rect, frozen), title: "Vollbild")
            case .lastRegion:
                if let r = p.lastRegion {
                    finish(compose(r, frozen), title: "Bereich")
                } else {
                    await select(.region, frozen: frozen, content: content)
                }
            case .region, .window, .ocr:
                await select(mode, frozen: frozen, content: content)
            }
        } catch {
            NSLog("Bildfang: Aufnahme fehlgeschlagen: \(error)")
            permissionAlert(error)
        }
    }

    private func select(_ mode: CaptureMode, frozen: [Frozen], content: SCShareableContent) async {
        let windows = Self.windowList()
        let result: SelectionOverlay.Result = await withCheckedContinuation { cont in
            let o = SelectionOverlay(frozen: frozen, windows: windows, windowMode: mode == .window) { cont.resume(returning: $0) }
            overlay = o
            o.show()
        }
        overlay = nil
        switch result {
        case .cancel:
            return
        case .rect(let r):
            if mode == .ocr { if let s = compose(r, frozen) { TextPicker.show(s) }; return }
            Prefs.shared.lastRegion = r
            finish(compose(r, frozen), title: Self.frontAppName())
        case .window(let w):
            if mode == .ocr { if let s = compose(w.frame, frozen) { TextPicker.show(s) }; return }
            Prefs.shared.lastRegion = w.frame
            if mode == .window, let img = try? await captureWindow(w, content: content) {
                finish(Shot(image: img.0, scale: img.1, title: w.title))
            } else if let s = compose(w.frame, frozen) {
                finish(Shot(image: s.image, scale: s.scale, title: w.title))
            }
        }
    }

    private func finish(_ shot: Shot?, title: String) {
        guard var s = shot else { return }
        s.title = title
        finish(s)
    }

    private func finish(_ shot: Shot) {
        if Prefs.shared.playSound {
            let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
            (NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Tink"))?.play()
        }
        Output.handle(shot)
    }

    // MARK: Einfrieren

    private func freeze(_ content: SCShareableContent) async throws -> [Frozen] {
        var out: [Frozen] = []
        for display in content.displays {
            guard let screen = NSScreen.screens.first(where: { $0.displayID == display.displayID }) else { continue }
            let scale = screen.backingScaleFactor
            let cfg = SCStreamConfiguration()
            cfg.width = Int(CGFloat(display.width) * scale)
            cfg.height = Int(CGFloat(display.height) * scale)
            cfg.showsCursor = Prefs.shared.captureCursor
            cfg.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            out.append(Frozen(screen: screen, image: img, scale: scale))
        }
        return out
    }

    /// Setzt einen beliebigen Rechteck-Ausschnitt (auch über mehrere Bildschirme) zusammen.
    func compose(_ rect: NSRect, _ frozen: [Frozen]) -> Shot? {
        let r = rect.integral
        let hits = frozen.filter { $0.screen.frame.intersects(r) }
        guard !hits.isEmpty, r.width >= 1, r.height >= 1 else { return nil }
        let scale = hits.map(\.scale).max() ?? 2
        let w = Int((r.width * scale).rounded()), h = Int((r.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        for f in hits {
            let fr = f.screen.frame
            let dest = CGRect(x: (fr.minX - r.minX) * scale, y: (fr.minY - r.minY) * scale,
                              width: fr.width * scale, height: fr.height * scale)
            ctx.draw(f.image, in: dest)
        }
        guard let img = ctx.makeImage() else { return nil }
        return Shot(image: img, scale: scale, title: "")
    }

    // MARK: Fenster

    /// Sichtbare normale Fenster, vorderstes zuerst.
    static func windowList() -> [WinInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let me = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { d in
            guard (d[kCGWindowLayer as String] as? Int) == 0,
                  (d[kCGWindowOwnerPID as String] as? Int32) != me,
                  (d[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bd = d[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  b.width > 20, b.height > 20,
                  let id = d[kCGWindowNumber as String] as? CGWindowID else { return nil }
            let owner = d[kCGWindowOwnerName as String] as? String ?? ""
            let name = d[kCGWindowName as String] as? String ?? ""
            let title = name.isEmpty ? owner : (owner.isEmpty ? name : "\(owner) - \(name)")
            return WinInfo(id: id, frame: NSRect(x: b.minX, y: mainH - b.maxY, width: b.width, height: b.height), title: title)
        }
    }

    private func captureWindow(_ w: WinInfo, content: SCShareableContent) async throws -> (CGImage, CGFloat)? {
        guard let scw = content.windows.first(where: { $0.windowID == w.id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: scw)
        let cfg = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        cfg.width = Int(filter.contentRect.width * scale)
        cfg.height = Int(filter.contentRect.height * scale)
        cfg.ignoreShadowsSingleWindow = !Prefs.shared.windowShadow
        cfg.showsCursor = false
        cfg.captureResolution = .best
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return (img, scale)
    }

    static func frontAppName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Bereich"
    }

    // MARK: Berechtigung

    private func permissionAlert(_ error: Error) {
        let a = NSAlert()
        a.messageText = "Bildschirmaufnahme nicht erlaubt"
        a.informativeText = "Bildfang braucht die Berechtigung \"Bildschirm- und Systemaudioaufnahme\". Schalte Bildfang unter Systemeinstellungen > Datenschutz & Sicherheit ein und starte die App danach neu.\n\n(\(error.localizedDescription))"
        a.addButton(withTitle: "Einstellungen öffnen")
        a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn {
            CGRequestScreenCaptureAccess()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
}

// MARK: - Auswahl-Overlay

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class SelectionOverlay {
    enum Result { case rect(NSRect), window(WinInfo), cancel }

    let frozen: [Frozen]
    let windows: [WinInfo]
    let windowMode: Bool
    private let done: (Result) -> Void
    private var panels: [OverlayWindow] = []
    private var finished = false

    // geteilter Zustand, alle Bildschirme zeichnen daraus
    var mouse = NSEvent.mouseLocation
    var dragStart: NSPoint?
    var dragging = false
    var hovered: WinInfo?

    init(frozen: [Frozen], windows: [WinInfo], windowMode: Bool, done: @escaping (Result) -> Void) {
        self.frozen = frozen
        self.windows = windows
        self.windowMode = windowMode
        self.done = done
    }

    var selection: NSRect? {
        guard dragging, let s = dragStart else { return nil }
        return NSRect(x: min(s.x, mouse.x), y: min(s.y, mouse.y), width: abs(mouse.x - s.x), height: abs(mouse.y - s.y)).integral
    }

    func show() {
        for f in frozen {
            let w = OverlayWindow(contentRect: f.screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.setFrame(f.screen.frame, display: false)
            w.level = .screenSaver
            w.isOpaque = true
            w.hasShadow = false
            w.acceptsMouseMovedEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isReleasedWhenClosed = false
            let v = OverlayView(owner: self, frozen: f)
            w.contentView = v
            panels.append(w)
        }
        updateHover()
        NSApp.activate(ignoringOtherApps: true)
        for w in panels { w.orderFrontRegardless() }
        let key = panels.first { NSMouseInRect(mouse, $0.frame, false) } ?? panels.first
        key?.makeKey()
        if let v = key?.contentView { key?.makeFirstResponder(v) }
        NSCursor.crosshair.push()
    }

    func updateHover() {
        hovered = windows.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    func moved() {
        mouse = NSEvent.mouseLocation
        if !dragging { updateHover() }
        if let s = dragStart, !dragging, hypot(mouse.x - s.x, mouse.y - s.y) > 3, !windowMode { dragging = true }
        // Tastaturfokus folgt dem Bildschirm
        if let w = panels.first(where: { NSMouseInRect(mouse, $0.frame, false) }), !w.isKeyWindow {
            w.makeKey()
            w.makeFirstResponder(w.contentView)
        }
        redraw()
    }

    func redraw() { panels.forEach { $0.contentView?.needsDisplay = true } }

    func down() { mouse = NSEvent.mouseLocation; dragStart = mouse; dragging = false }

    func up() {
        mouse = NSEvent.mouseLocation
        if let r = selection, r.width >= 2, r.height >= 2 {
            finish(.rect(r))
        } else if let h = hovered {
            // geklicktes Fenster auf die Bildschirme begrenzen
            let union = frozen.map(\.screen.frame).reduce(NSRect.null) { $0.union($1) }
            let fr = windowMode ? h.frame : h.frame.intersection(union)
            finish(.window(WinInfo(id: h.id, frame: fr, title: h.title)))
        } else {
            dragStart = nil
            dragging = false
            redraw()
        }
    }

    func key(_ e: NSEvent) {
        switch e.keyCode {
        case 53: finish(.cancel)                                   // Esc
        case 36, 76: if let h = hovered { finish(.window(h)) }      // Enter: Fenster unter der Maus
        case 123, 124, 125, 126:                                    // Pfeile verschieben die Maus pixelgenau
            let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            var p = NSEvent.mouseLocation
            switch e.keyCode {
            case 123: p.x -= step
            case 124: p.x += step
            case 125: p.y -= step
            default: p.y += step
            }
            let mainH = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: p.x, y: mainH - p.y))
            CGAssociateMouseAndMouseCursorPosition(1)
            moved()
        default: break
        }
    }

    private func finish(_ r: Result) {
        guard !finished else { return }
        finished = true
        NSCursor.pop()
        for w in panels { w.orderOut(nil) }
        panels.removeAll()
        // Fenster müssen wirklich weg sein, bevor ein Fenster neu aufgenommen wird
        DispatchQueue.main.async { self.done(r) }
    }
}

final class OverlayView: NSView {
    unowned let owner: SelectionOverlay
    let frozen: Frozen
    private let ns: NSImage

    init(owner: SelectionOverlay, frozen: Frozen) {
        self.owner = owner
        self.frozen = frozen
        self.ns = NSImage(cgImage: frozen.image, size: frozen.screen.frame.size)
        super.init(frame: NSRect(origin: .zero, size: frozen.screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseMoved(with event: NSEvent) { owner.moved() }
    override func mouseDragged(with event: NSEvent) { owner.moved() }
    override func mouseDown(with event: NSEvent) { owner.down() }
    override func mouseUp(with event: NSEvent) { owner.up() }
    override func rightMouseDown(with event: NSEvent) { owner.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)!) }
    override func keyDown(with event: NSEvent) { owner.key(event) }

    private func local(_ r: NSRect) -> NSRect { r.offsetBy(dx: -frozen.screen.frame.minX, dy: -frozen.screen.frame.minY) }
    private func local(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x - frozen.screen.frame.minX, y: p.y - frozen.screen.frame.minY) }

    override func draw(_ dirtyRect: NSRect) {
        ns.draw(in: bounds)
        let hole: NSRect? = owner.selection.map(local) ?? owner.hovered.map { local($0.frame) }

        // Abdunkeln außer der Auswahl
        let dim = NSBezierPath(rect: bounds)
        if let h = hole { dim.append(NSBezierPath(rect: h)); dim.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(owner.selection == nil && owner.hovered == nil ? 0.25 : 0.4).setFill()
        dim.fill()

        if let h = hole {
            let border = NSBezierPath(rect: h.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = owner.selection == nil ? 3 : 1
            NSColor.controlAccentColor.setStroke()
            border.stroke()
        }

        let m = local(owner.mouse)
        guard bounds.contains(m) else { return }

        // Fadenkreuz
        if owner.selection == nil {
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: 0, y: m.y.rounded() + 0.5)); cross.line(to: NSPoint(x: bounds.maxX, y: m.y.rounded() + 0.5))
            cross.move(to: NSPoint(x: m.x.rounded() + 0.5, y: 0)); cross.line(to: NSPoint(x: m.x.rounded() + 0.5, y: bounds.maxY))
            cross.setLineDash([4, 4], count: 2, phase: 0)
            cross.lineWidth = 1
            NSColor.white.withAlphaComponent(0.7).setStroke()
            cross.stroke()
        }

        // Info: Koordinaten (Ursprung oben links wie bei Greenshot) bzw. Größe
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        var info: String
        if let s = owner.selection {
            info = "\(Int(s.width)) × \(Int(s.height))"
        } else {
            info = "\(Int(owner.mouse.x)), \(Int(mainH - owner.mouse.y))"
            if let h = owner.hovered { info += "   \(h.title)  \(Int(h.frame.width)) × \(Int(h.frame.height))" }
        }
        if owner.selection == nil { info += owner.windowMode ? "   Klick: Fenster · Esc: Abbrechen" : "   Ziehen: Bereich · Klick: Fenster · Esc" }

        let magSize: CGFloat = Prefs.shared.magnifier ? 130 : 0
        var origin = NSPoint(x: m.x + 20, y: m.y - 20 - magSize - 28)
        if origin.x + max(magSize, 240) > bounds.maxX { origin.x = m.x - 20 - max(magSize, 240) }
        if origin.y < 0 { origin.y = m.y + 20 }

        if magSize > 0 { drawMagnifier(at: NSRect(x: origin.x, y: origin.y + 28, width: magSize, height: magSize), center: m) }

        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
        let size = (info as NSString).size(withAttributes: attrs)
        let box = NSRect(x: origin.x, y: origin.y, width: size.width + 12, height: 22)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        (info as NSString).draw(at: NSPoint(x: box.minX + 6, y: box.minY + (22 - size.height) / 2), withAttributes: attrs)
    }

    private func drawMagnifier(at r: NSRect, center m: NSPoint) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let zoom: CGFloat = 8
        let s = frozen.scale
        let srcW = r.width / zoom * s
        // Bildpixel (Ursprung oben links)
        let px = m.x * s, py = (bounds.height - m.y) * s
        let src = CGRect(x: (px - srcW / 2).rounded(), y: (py - srcW / 2).rounded(), width: srcW.rounded(), height: srcW.rounded())
        ctx.saveGState()
        let circle = CGPath(ellipseIn: r, transform: nil)
        ctx.addPath(circle)
        ctx.clip()
        NSColor.black.setFill()
        r.fill()
        if let crop = frozen.image.cropping(to: src.intersection(CGRect(x: 0, y: 0, width: frozen.image.width, height: frozen.image.height))) {
            ctx.interpolationQuality = .none
            // Teilbild an die richtige Stelle, falls am Rand abgeschnitten
            let clipped = src.intersection(CGRect(x: 0, y: 0, width: frozen.image.width, height: frozen.image.height))
            let k = r.width / src.width
            let dest = CGRect(x: r.minX + (clipped.minX - src.minX) * k,
                              y: r.maxY - (clipped.maxY - src.minY) * k,
                              width: clipped.width * k, height: clipped.height * k)
            ctx.draw(crop, in: dest)
        }
        // Mittelpixel markieren
        let cell = zoom / s * s
        let c = NSRect(x: r.midX - cell / 2, y: r.midY - cell / 2, width: cell, height: cell)
        NSColor.systemRed.setStroke()
        NSBezierPath(rect: c).stroke()
        ctx.restoreGState()
        let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
        ring.lineWidth = 2
        NSColor.white.setStroke()
        ring.stroke()
    }
}
