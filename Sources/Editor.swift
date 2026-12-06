// Editor-Fenster: Werkzeugleiste links, Eigenschaften oben, Zeichenfläche, Statuszeile, Menü-Befehle.
import AppKit
import UniformTypeIdentifiers

/// Eigene Ebene über der Scroll-Ansicht für Live Text. VisionKit rechnet Mauspositionen falsch,
/// sobald das Overlay in einer gespiegelten Ansicht steckt (die Zeichenfläche ist gespiegelt).
/// Klicks, die nicht auf Bildtext gehen, fallen zur Zeichenfläche durch.
final class LiveTextLayer: NSView {
    weak var canvas: CanvasView?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let type = NSApp.currentEvent?.type
        // Scrollen und Zoomen gehen immer an die Zeichenfläche
        guard let canvas, type != .scrollWheel, type != .magnify, type != .smartMagnify else { return nil }
        guard let hit = super.hitTest(point), hit !== self, hit !== canvas.liveTextTracker else { return nil }
        let lt = canvas.liveText
        // hasText(at:) erwartet die Position von oben gemessen, auch wenn das Overlay nicht gespiegelt ist
        var inOverlay = lt.convert(point, from: superview)
        if !lt.isFlipped { inOverlay.y = lt.bounds.height - inOverlay.y }
        let inCanvas = canvas.convert(point, from: superview)
        if canvas.liveTextAllowed(at: inCanvas), lt.hasText(at: inOverlay) || (type == .rightMouseDown && lt.hasActiveTextSelection) {
            return hit
        }
        return nil
    }
}

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

@MainActor
final class EditorController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    static var open: [EditorController] = []

    let doc: EditorDoc
    let canvas: CanvasView
    private let scroll = NSScrollView()
    private let liveTextLayer = LiveTextLayer()
    private var toolButtons: [Tool: NSButton] = [:]
    private let status = NSTextField(labelWithString: "")
    private var targets: [ClosureTarget] = []

    // Eigenschaften
    private let lineWell = NSColorWell()
    private let fillWell = NSColorWell()
    private let widthPop = NSPopUpButton()
    private let shadowBox = NSButton(checkboxWithTitle: "Schatten", target: nil, action: nil)
    private let fontPop = NSPopUpButton()
    private let boldBox = NSButton(checkboxWithTitle: "Fett", target: nil, action: nil)
    private let arrowPop = NSPopUpButton()
    private let modePop = NSPopUpButton()
    private let amountPop = NSPopUpButton()
    private let cropApply = NSButton(title: "Zuschneiden", target: nil, action: nil)
    private let cropCancel = NSButton(title: "Abbrechen", target: nil, action: nil)
    private var propRows: [String: NSView] = [:]
    private var updatingBar = false

    // MARK: Öffnen

    @discardableResult
    static func open(_ shot: Shot, file: URL?, elements: [Element] = []) -> EditorController {
        let c = EditorController(shot: shot)
        c.doc.fileURL = file
        c.doc.elements = elements
        c.updateTitle()
        open.append(c)
        NSApp.setActivationPolicy(.regular)
        c.showWindow(nil)
        c.window?.center()
        NSApp.activate(ignoringOtherApps: true)
        c.window?.makeKeyAndOrderFront(nil)
        c.window?.makeFirstResponder(c.canvas)
        return c
    }

    static func openFile(_ url: URL) {
        if url.pathExtension.lowercased() == "bildfang" {
            guard let data = try? Data(contentsOf: url), let (shot, els) = EditorDoc.load(project: data) else { return failOpen(url) }
            let c = open(shot, file: nil, elements: els)
            c.projectURL = url
            c.updateTitle()
        } else {
            guard let s = EditorDoc.loadImage(url) else { return failOpen(url) }
            open(s, file: url)
        }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    private static func failOpen(_ url: URL) {
        let a = NSAlert()
        a.messageText = "\"\(url.lastPathComponent)\" lässt sich nicht öffnen."
        a.informativeText = "Die Datei ist kein lesbares Bild."
        a.runModal()
    }

    static func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image, UTType(filenameExtension: "bildfang") ?? .data]
        p.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK else { return }
        p.urls.forEach(openFile)
    }

    static func openClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let u = urls.first,
           EditorDoc.loadImage(u) != nil {
            openFile(u); return
        }
        guard let img = NSImage(pasteboard: pb), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            let a = NSAlert()
            a.messageText = "In der Zwischenablage ist kein Bild."
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            return
        }
        let scale = img.size.width > 0 ? max(1, (CGFloat(cg.width) / img.size.width).rounded()) : 1
        open(Shot(image: cg, scale: scale, title: "Zwischenablage"), file: nil)
    }

    var projectURL: URL?

    // MARK: Aufbau

    init(shot: Shot) {
        doc = EditorDoc(shot: shot)
        canvas = CanvasView(doc: doc)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let want = NSSize(width: min(max(doc.size.width + 120, 760), screen.width * 0.9),
                          height: min(max(doc.size.height + 130, 480), screen.height * 0.9))
        let w = CopyWindow(contentRect: NSRect(origin: .zero, size: want),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.minSize = NSSize(width: 640, height: 360)
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        super.init(window: w)
        w.delegate = self
        build()
        // Markierter Bildtext hat bei ⌘C Vorrang vor Objekten und Bild
        w.copyHandler = { [weak self] in
            guard let lt = self?.canvas.liveText, lt.hasActiveTextSelection, !lt.selectedText.isEmpty else { return false }
            LiveText.copy(lt.selectedText, note: "Text kopiert")
            return true
        }
        doc.onChange = { [weak self] in self?.docChanged() }
        canvas.onSelection = { [weak self] in self?.refreshBar() }
        canvas.onTool = { [weak self] in self?.refreshTools(); self?.refreshBar() }
        canvas.onStatus = { [weak self] in self?.refreshStatus() }
        // Passend einpassen, wenn das Bild größer als das Fenster ist
        let avail = NSSize(width: want.width - 70, height: want.height - 110)
        let fit = min(1, avail.width / doc.size.width, avail.height / doc.size.height)
        canvas.zoom = fit < 1 ? max(0.1, (fit * 20).rounded(.down) / 20) : 1
        refreshTools(); refreshBar(); refreshStatus()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func target(_ b: @escaping () -> Void) -> ClosureTarget {
        let t = ClosureTarget(b); targets.append(t); return t
    }

    private func build() {
        guard let content = window?.contentView else { return }

        // Werkzeugleiste links
        let tools = NSStackView()
        tools.orientation = .vertical
        tools.spacing = 2
        tools.edgeInsets = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        for t in Tool.allCases {
            let b = NSButton(image: NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)!, target: nil, action: nil)
            b.bezelStyle = .toolbar
            b.setButtonType(.pushOnPushOff)
            b.toolTip = t.title
            b.widthAnchor.constraint(equalToConstant: 34).isActive = true
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            let tg = target { [weak self] in self?.canvas.tool = t; self?.window?.makeFirstResponder(self?.canvas) }
            b.target = tg; b.action = #selector(ClosureTarget.fire)
            toolButtons[t] = b
            tools.addArrangedSubview(b)
            if t == .select || t == .counter || t == .obfuscate { tools.addArrangedSubview(spacer(6)) }
        }

        // Aktionen oben
        func action(_ symbol: String, _ tip: String, _ sel: Selector) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: sel)
            b.bezelStyle = .toolbar
            b.toolTip = tip
            return b
        }
        let actions = NSStackView(views: [
            action("square.and.arrow.down", "Speichern (⌘S)", #selector(saveDocument(_:))),
            action("square.and.arrow.down.on.square", "Speichern unter … (⇧⌘S)", #selector(saveDocumentAs(_:))),
            action("doc.on.clipboard", "Bild kopieren (⇧⌘C)", #selector(copyImage(_:))),
            action("text.viewfinder", "Text im Bild hervorheben (⇧⌘T). Text markieren geht immer mit dem Auswahlwerkzeug, kopieren mit ⌘C.", #selector(recognizeText(_:))),
            action("printer", "Drucken … (⌘P)", #selector(printDocument(_:))),
            action("envelope", "Per E-Mail senden", #selector(mailImage(_:))),
            action("arrow.up.forward.app", "In App öffnen", #selector(openInApp(_:))),
            action("square.and.arrow.up", "Teilen …", #selector(shareImage(_:))),
            sep(),
            action("arrow.uturn.backward", "Rückgängig (⌘Z)", #selector(undoEdit(_:))),
            action("arrow.uturn.forward", "Wiederholen (⇧⌘Z)", #selector(redoEdit(_:))),
            action("trash", "Löschen (⌫)", #selector(delete(_:))),
            sep(),
            action("rotate.left", "Links drehen", #selector(rotateLeft(_:))),
            action("rotate.right", "Rechts drehen", #selector(rotateRight(_:))),
            effectsButton(),
        ])
        actions.spacing = 2

        // Eigenschaften
        NSColorPanel.shared.showsAlpha = true
        for w in [lineWell, fillWell] {
            if #available(macOS 14.0, *) { w.colorWellStyle = .minimal }
            w.widthAnchor.constraint(equalToConstant: 38).isActive = true
            w.heightAnchor.constraint(equalToConstant: 22).isActive = true
        }
        lineWell.target = target { [weak self] in self?.prop { $0.line = RGBA(self!.lineWell.color) } }
        lineWell.action = #selector(ClosureTarget.fire)
        fillWell.target = target { [weak self] in self?.prop { $0.fill = RGBA(self!.fillWell.color) } }
        fillWell.action = #selector(ClosureTarget.fire)
        let noFill = NSButton(image: NSImage(systemSymbolName: "circle.slash", accessibilityDescription: "Keine Füllung")!, target: nil, action: nil)
        noFill.bezelStyle = .toolbar
        noFill.toolTip = "Keine Füllung"
        noFill.target = target { [weak self] in self?.prop { $0.fill = .clear }; self?.refreshBar() }
        noFill.action = #selector(ClosureTarget.fire)

        for n in [0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 16, 20] { widthPop.addItem(withTitle: n == 0 ? "Keine Linie" : "\(n) pt"); widthPop.lastItem?.tag = n }
        widthPop.target = target { [weak self] in self?.prop { $0.width = CGFloat(self!.widthPop.selectedTag()) } }
        widthPop.action = #selector(ClosureTarget.fire)

        shadowBox.target = target { [weak self] in self?.prop { $0.shadow = self!.shadowBox.state == .on } }
        shadowBox.action = #selector(ClosureTarget.fire)

        for n in [10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48, 64, 80] { fontPop.addItem(withTitle: "\(n) pt"); fontPop.lastItem?.tag = n }
        fontPop.target = target { [weak self] in self?.prop { $0.fontSize = CGFloat(self!.fontPop.selectedTag()) } }
        fontPop.action = #selector(ClosureTarget.fire)
        boldBox.target = target { [weak self] in self?.prop { $0.bold = self!.boldBox.state == .on } }
        boldBox.action = #selector(ClosureTarget.fire)

        ArrowHeads.allCases.forEach { arrowPop.addItem(withTitle: $0.title) }
        arrowPop.target = target { [weak self] in self?.prop { $0.arrows = ArrowHeads.allCases[self!.arrowPop.indexOfSelectedItem] } }
        arrowPop.action = #selector(ClosureTarget.fire)

        modePop.target = target { [weak self] in self?.modeChanged() }
        modePop.action = #selector(ClosureTarget.fire)
        amountPop.target = target { [weak self] in self?.prop { $0.amount = CGFloat(self!.amountPop.selectedTag()) } }
        amountPop.action = #selector(ClosureTarget.fire)

        cropApply.bezelStyle = .push
        cropApply.keyEquivalent = ""
        cropApply.target = target { [weak self] in self?.canvas.applyCrop() }
        cropApply.action = #selector(ClosureTarget.fire)
        cropCancel.target = target { [weak self] in self?.canvas.cancelCrop() }
        cropCancel.action = #selector(ClosureTarget.fire)

        func row(_ key: String, _ label: String?, _ views: [NSView]) -> NSView {
            let s = NSStackView(views: (label.map { [NSTextField(labelWithString: $0)] } ?? []) + views)
            s.spacing = 4
            propRows[key] = s
            return s
        }
        let props = NSStackView(views: [
            row("line", "Linie", [lineWell]),
            row("fill", "Füllung", [fillWell, noFill]),
            row("width", nil, [widthPop]),
            row("font", nil, [fontPop, boldBox]),
            row("arrow", nil, [arrowPop]),
            row("mode", nil, [modePop]),
            row("amount", nil, [amountPop]),
            row("shadow", nil, [shadowBox]),
            row("crop", "Bereich aufziehen, dann:", [cropApply, cropCancel]),
        ])
        props.spacing = 14
        props.setHuggingPriority(.defaultLow, for: .horizontal)

        let top = NSStackView(views: [actions, sep(), props])
        top.spacing = 10
        top.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        top.alignment = .centerY

        // Zeichenfläche
        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = false
        scroll.backgroundColor = NSColor(white: 0.32, alpha: 1)
        scroll.drawsBackground = true

        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        let zoomOut = NSButton(image: NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "Verkleinern")!, target: self, action: #selector(zoomOut(_:)))
        let zoomIn = NSButton(image: NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "Vergrößern")!, target: self, action: #selector(zoomIn(_:)))
        let zoom100 = NSButton(title: "100 %", target: self, action: #selector(actualSize(_:)))
        let zoomFit = NSButton(title: "Einpassen", target: self, action: #selector(zoomToFit(_:)))
        [zoomOut, zoomIn, zoom100, zoomFit].forEach { $0.bezelStyle = .accessoryBarAction; $0.controlSize = .small }
        let bottom = NSStackView(views: [status, NSView(), zoomOut, zoomIn, zoom100, zoomFit])
        bottom.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)

        let topBox = NSVisualEffectView()
        topBox.material = .titlebar
        let leftBox = NSVisualEffectView()
        leftBox.material = .sidebar
        for (box, v) in [(topBox, top), (leftBox, tools)] as [(NSView, NSView)] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.topAnchor.constraint(equalTo: box.topAnchor),
                                         v.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor), v.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor)])
        }
        liveTextLayer.canvas = canvas
        liveTextLayer.clipsToBounds = true
        let tracker = canvas.liveTextTracker
        tracker.imageScaling = .scaleAxesIndependently
        tracker.isEditable = false
        liveTextLayer.addSubview(tracker)
        canvas.liveText.autoresizingMask = [.width, .height]
        tracker.addSubview(canvas.liveText)
        canvas.liveText.trackingImageView = tracker
        scroll.contentView.postsBoundsChangedNotifications = true
        for (name, obj) in [(NSView.boundsDidChangeNotification, scroll.contentView as NSView),
                            (NSView.frameDidChangeNotification, canvas as NSView),
                            (NSView.frameDidChangeNotification, liveTextLayer as NSView)] {
            NotificationCenter.default.addObserver(forName: name, object: obj, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncLiveText() }
            }
        }
        let topLine = NSBox(); topLine.boxType = .separator
        let leftLine = NSBox(); leftLine.boxType = .separator
        let bottomLine = NSBox(); bottomLine.boxType = .separator
        for v in [topBox, leftBox, scroll, liveTextLayer, bottom, topLine, leftLine, bottomLine] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            topBox.topAnchor.constraint(equalTo: content.topAnchor),
            topBox.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topBox.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topBox.heightAnchor.constraint(equalTo: top.heightAnchor),
            topLine.topAnchor.constraint(equalTo: topBox.bottomAnchor),
            topLine.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            leftBox.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            leftBox.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            leftBox.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            leftBox.widthAnchor.constraint(equalTo: tools.widthAnchor),
            leftLine.leadingAnchor.constraint(equalTo: leftBox.trailingAnchor),
            leftLine.topAnchor.constraint(equalTo: leftBox.topAnchor),
            leftLine.bottomAnchor.constraint(equalTo: leftBox.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leftLine.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            liveTextLayer.topAnchor.constraint(equalTo: scroll.topAnchor),
            liveTextLayer.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            liveTextLayer.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            liveTextLayer.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    /// Overlay deckungsgleich über das Bild legen (nach Scrollen, Zoomen, Fenstergröße).
    private func syncLiveText() {
        let r = liveTextLayer.convert(canvas.bounds, from: canvas)
        canvas.liveTextTracker.frame = r
        canvas.liveText.frame = canvas.liveTextTracker.bounds
        canvas.liveText.setContentsRectNeedsUpdate()
    }

    private func spacer(_ h: CGFloat) -> NSView {
        let v = NSView(); v.heightAnchor.constraint(equalToConstant: h).isActive = true; return v
    }
    private func sep() -> NSView {
        let b = NSBox(); b.boxType = .separator
        b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        b.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }

    private func effectsButton() -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Effekte")!, target: nil, action: nil)
        b.bezelStyle = .toolbar
        b.toolTip = "Effekte"
        b.target = target { [weak self, weak b] in
            guard let self, let b else { return }
            let m = self.effectsMenu()
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
        }
        b.action = #selector(ClosureTarget.fire)
        return b
    }

    func effectsMenu() -> NSMenu {
        let m = NSMenu(title: "Bild")
        m.addItem(withTitle: "Schlagschatten", action: #selector(effectShadow(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Abgerissene Kanten", action: #selector(effectTorn(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Rahmen (Linienfarbe)", action: #selector(effectBorder(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Graustufen", action: #selector(effectGray(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Farben umkehren", action: #selector(effectInvert(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Größe ändern …", action: #selector(resizeImage(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Links drehen", action: #selector(rotateLeft(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Rechts drehen", action: #selector(rotateRight(_:)), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        return m
    }

    // MARK: Aktualisieren

    private func docChanged() {
        canvas.selection = canvas.selection.filter { id in doc.elements.contains { $0.id == id } }
        canvas.updateSize()
        canvas.needsDisplay = true
        updateTitle()
        refreshStatus()
    }

    func updateTitle() {
        let name = projectURL?.lastPathComponent ?? doc.fileURL?.lastPathComponent ?? doc.title
        window?.title = name.isEmpty ? "Bildfang" : name
        window?.representedURL = projectURL ?? doc.fileURL
        window?.isDocumentEdited = doc.dirty
    }

    private func refreshTools() {
        for (t, b) in toolButtons { b.state = t == canvas.tool ? .on : .off }
    }

    private func refreshStatus() {
        var s = "\(Int(doc.size.width * doc.scale)) × \(Int(doc.size.height * doc.scale)) px   \(Int((canvas.zoom * 100).rounded())) %"
        if let p = canvas.mouseModel, doc.imageRect.contains(p) { s += "   x \(Int(p.x * doc.scale))  y \(Int(p.y * doc.scale))" }
        if !canvas.selection.isEmpty { s += "   \(canvas.selection.count) ausgewählt" }
        status.stringValue = s
        window?.isDocumentEdited = doc.dirty
    }

    /// Zeigt die Eigenschaften des gewählten Objekts oder des aktiven Werkzeugs.
    private func refreshBar() {
        updatingBar = true
        defer { updatingBar = false }
        let sel = canvas.selectedElements
        let kind: Tool = sel.count == 1 ? sel[0].kind : canvas.tool
        let e = sel.count == 1 ? sel[0] : (canvas.templates[kind] ?? Element(kind: kind))
        let show: Set<String>
        switch kind {
        case .rect, .ellipse: show = ["line", "fill", "width", "shadow"]
        case .line, .freehand: show = ["line", "width", "shadow"]
        case .arrow: show = ["line", "width", "arrow", "shadow"]
        case .text: show = ["line", "fill", "font", "shadow"]
        case .bubble: show = ["line", "fill", "width", "font", "shadow"]
        case .counter: show = ["line", "fill", "width", "shadow"]
        case .highlight: show = e.hmode == .text ? ["mode", "fill"] : (e.hmode == .magnify ? ["mode", "amount"] : ["mode"])
        case .obfuscate: show = ["mode", "amount"]
        case .crop: show = ["crop"]
        case .select: show = []
        }
        for (k, v) in propRows { v.isHidden = !show.contains(k) }
        cropApply.isEnabled = canvas.cropRect != nil
        lineWell.color = e.line.ns
        fillWell.color = e.fill.ns
        widthPop.selectItem(withTag: Int(e.width.rounded()))
        shadowBox.state = e.shadow ? .on : .off
        if fontPop.indexOfItem(withTag: Int(e.fontSize.rounded())) < 0 {
            fontPop.addItem(withTitle: "\(Int(e.fontSize.rounded())) pt"); fontPop.lastItem?.tag = Int(e.fontSize.rounded())
        }
        fontPop.selectItem(withTag: Int(e.fontSize.rounded()))
        boldBox.state = e.bold ? .on : .off
        arrowPop.selectItem(at: ArrowHeads.allCases.firstIndex(of: e.arrows) ?? 0)
        modePop.removeAllItems()
        amountPop.removeAllItems()
        if kind == .highlight {
            HighlightMode.allCases.forEach { modePop.addItem(withTitle: $0.title) }
            modePop.selectItem(at: HighlightMode.allCases.firstIndex(of: e.hmode) ?? 0)
            for (t, v) in [("1,5-fach", 7), ("2-fach", 10), ("3-fach", 15), ("4-fach", 20)] { amountPop.addItem(withTitle: t); amountPop.lastItem?.tag = v }
        } else if kind == .obfuscate {
            ObfuscateMode.allCases.forEach { modePop.addItem(withTitle: $0.title) }
            modePop.selectItem(at: ObfuscateMode.allCases.firstIndex(of: e.omode) ?? 0)
            for v in [3, 5, 8, 10, 15, 20, 30] { amountPop.addItem(withTitle: "Stärke \(v)"); amountPop.lastItem?.tag = v }
        }
        if amountPop.indexOfItem(withTag: Int(e.amount)) < 0, kind == .highlight || kind == .obfuscate {
            amountPop.addItem(withTitle: "\(Int(e.amount))"); amountPop.lastItem?.tag = Int(e.amount)
        }
        amountPop.selectItem(withTag: Int(e.amount))
        refreshStatus()
    }

    private func prop(_ change: (inout Element) -> Void) {
        guard !updatingBar else { return }
        canvas.applyProperty(change)
    }

    private func modeChanged() {
        let i = modePop.indexOfSelectedItem
        let kind = canvas.selectedElements.first?.kind ?? canvas.tool
        if kind == .highlight { prop { $0.hmode = HighlightMode.allCases[i] } }
        if kind == .obfuscate { prop { $0.omode = ObfuscateMode.allCases[i] } }
        refreshBar()
    }

    // MARK: Fenster

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard doc.dirty else { return true }
        let a = NSAlert()
        a.messageText = "Änderungen an \"\(sender.title)\" sichern?"
        a.informativeText = "Ohne Sichern gehen die Änderungen verloren."
        a.addButton(withTitle: "Sichern …")
        a.addButton(withTitle: "Abbrechen")
        a.addButton(withTitle: "Nicht sichern")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            saveDocument(nil)
            return !doc.dirty
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
        if Self.open.isEmpty && !(NSApp.delegate as! AppDelegate).prefsVisible {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // MARK: Ablage

    @objc func saveDocument(_ sender: Any?) {
        canvas.commitText()
        if let p = projectURL { writeProject(p); return }
        if let url = doc.fileURL, let fmt = ImageFormat.from(ext: url.pathExtension) {
            if Output.write(doc.shot(), to: url, format: fmt) { doc.dirty = false; Output.afterSave(url); updateTitle() }
            return
        }
        if let url = Output.saveDirect(doc.shot()) { doc.fileURL = url; doc.dirty = false; updateTitle() }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        canvas.commitText()
        let name = doc.fileURL?.deletingPathExtension().lastPathComponent
        if let url = Output.saveAs(doc.shot(), window: window, suggested: name) {
            doc.fileURL = url; projectURL = nil; doc.dirty = false; updateTitle()
        }
    }

    @objc func saveProject(_ sender: Any?) {
        canvas.commitText()
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "bildfang") ?? .json]
        p.nameFieldStringValue = (doc.fileURL?.deletingPathExtension().lastPathComponent ?? doc.title) + ".bildfang"
        p.directoryURL = URL(fileURLWithPath: Prefs.shared.outputFolder)
        guard p.runModal() == .OK, let url = p.url else { return }
        writeProject(url)
    }

    private func writeProject(_ url: URL) {
        guard let data = doc.projectData() else { return }
        do {
            try data.write(to: url, options: .atomic)
            projectURL = url; doc.dirty = false; updateTitle()
            Output.toast("Projekt gespeichert: \(url.lastPathComponent)", url: url)
        } catch { NSAlert(error: error).runModal() }
    }

    @objc func copyImage(_ sender: Any?) { canvas.commitText(); Output.copy(doc.shot()); Output.toast("Bild kopiert", url: nil) }
    /// Wie der Live-Text-Knopf in Vorschau: allen erkannten Text hervorheben.
    @objc func recognizeText(_ sender: Any?) {
        canvas.commitText()
        canvas.tool = .select
        guard let a = canvas.liveText.analysis, !a.transcript.isEmpty else {
            Output.toast(canvas.liveText.analysis == nil ? "Text wird noch erkannt …" : "Kein Text im Bild gefunden", url: nil)
            return
        }
        canvas.liveText.selectableItemsHighlighted.toggle()
        window?.makeFirstResponder(canvas)
    }
    @objc func copyAllText(_ sender: Any?) {
        guard let t = canvas.liveText.analysis?.transcript, !t.isEmpty else { Output.toast("Kein Text im Bild gefunden", url: nil); return }
        LiveText.copy(t, note: "Text kopiert (\(t.count) Zeichen)")
    }
    @objc func printDocument(_ sender: Any?) { canvas.commitText(); Output.printImage(doc.shot(), window: window) }
    @objc func mailImage(_ sender: Any?) { canvas.commitText(); Output.run(.mail, doc.shot(), window: window) }
    @objc func openInApp(_ sender: Any?) { canvas.commitText(); Output.run(.app, doc.shot(), window: window) }
    @objc func shareImage(_ sender: Any?) {
        canvas.commitText()
        guard let url = Output.writeTemp(doc.shot()), let v = window?.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: NSRect(x: v.bounds.midX, y: v.bounds.maxY - 40, width: 1, height: 1), of: v, preferredEdge: .minY)
    }

    // MARK: Bearbeiten

    @objc func undoEdit(_ sender: Any?) { canvas.commitText(); doc.undo() }
    @objc func redoEdit(_ sender: Any?) { canvas.commitText(); doc.redo() }
    @objc func delete(_ sender: Any?) { canvas.deleteSelection() }
    @objc func duplicate(_ sender: Any?) { canvas.duplicateSelection() }
    @objc override func selectAll(_ sender: Any?) { canvas.selectAll() }
    @objc func bringToFront(_ sender: Any?) { canvas.reorder(toFront: true, fully: true) }
    @objc func sendToBack(_ sender: Any?) { canvas.reorder(toFront: false, fully: true) }
    @objc func bringForward(_ sender: Any?) { canvas.reorder(toFront: true, fully: false) }
    @objc func sendBackward(_ sender: Any?) { canvas.reorder(toFront: false, fully: false) }

    private static let elementType = NSPasteboard.PasteboardType("local.bildfang.elements")

    @objc func copy(_ sender: Any?) {
        if canvas.liveText.hasActiveTextSelection {
            LiveText.copy(canvas.liveText.selectedText, note: "Text kopiert")
            return
        }
        let sel = canvas.selectedElements
        guard !sel.isEmpty else { copyImage(sender); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let data = try? JSONEncoder().encode(sel) { pb.setData(data, forType: Self.elementType) }
    }
    @objc func cut(_ sender: Any?) { copy(sender); canvas.deleteSelection() }
    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let data = pb.data(forType: Self.elementType), let els = try? JSONDecoder().decode([Element].self, from: data) {
            doc.checkpoint()
            var ids: Set<UUID> = []
            for e in els { var c = e.moved(12, 12); c.id = UUID(); doc.elements.append(c); ids.insert(c.id) }
            canvas.tool = .select
            canvas.selection = ids
            return
        }
        // Bild aus der Zwischenablage als neues Fenster
        EditorController.openClipboard()
    }

    // MARK: Bild

    @objc func rotateLeft(_ sender: Any?) { canvas.commitText(); doc.rotate(clockwise: false) }
    @objc func rotateRight(_ sender: Any?) { canvas.commitText(); doc.rotate(clockwise: true) }
    @objc func effectShadow(_ sender: Any?) { canvas.commitText(); doc.applyEffect(Effects.dropShadow) }
    @objc func effectTorn(_ sender: Any?) { canvas.commitText(); doc.applyEffect(Effects.tornEdges) }
    @objc func effectGray(_ sender: Any?) { canvas.commitText(); doc.applyEffect(Effects.grayscale) }
    @objc func effectInvert(_ sender: Any?) { canvas.commitText(); doc.applyEffect(Effects.invert) }
    @objc func effectBorder(_ sender: Any?) {
        canvas.commitText()
        let c = (canvas.templates[.rect] ?? Element(kind: .rect)).line.ns
        doc.applyEffect(Effects.border(c, width: 3))
    }
    @objc func cropTool(_ sender: Any?) { canvas.tool = .crop }

    @objc func resizeImage(_ sender: Any?) {
        canvas.commitText()
        let w0 = doc.image.width, h0 = doc.image.height
        let a = NSAlert()
        a.messageText = "Bildgröße ändern"
        a.informativeText = "Aktuell \(w0) × \(h0) Pixel."
        let wf = NSTextField(string: "\(w0)"), hf = NSTextField(string: "\(h0)")
        let lock = NSButton(checkboxWithTitle: "Seitenverhältnis beibehalten", target: nil, action: nil)
        lock.state = .on
        [wf, hf].forEach { $0.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        let tw = target { if lock.state == .on, let w = Double(wf.stringValue) { hf.stringValue = "\(Int((w * Double(h0) / Double(w0)).rounded()))" } }
        let th = target { if lock.state == .on, let h = Double(hf.stringValue) { wf.stringValue = "\(Int((h * Double(w0) / Double(h0)).rounded()))" } }
        wf.target = tw; wf.action = #selector(ClosureTarget.fire)
        hf.target = th; hf.action = #selector(ClosureTarget.fire)
        let obs1 = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification, object: wf, queue: .main) { _ in tw.fire() }
        let obs2 = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification, object: hf, queue: .main) { _ in th.fire() }
        defer { NotificationCenter.default.removeObserver(obs1); NotificationCenter.default.removeObserver(obs2) }
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Breite:"), wf, NSTextField(labelWithString: "px")],
                                      [NSTextField(labelWithString: "Höhe:"), hf, NSTextField(labelWithString: "px")],
                                      [NSView(), lock, NSView()]])
        grid.frame = NSRect(x: 0, y: 0, width: 260, height: 80)
        a.accessoryView = grid
        a.addButton(withTitle: "Ändern")
        a.addButton(withTitle: "Abbrechen")
        a.window.initialFirstResponder = wf
        guard a.runModal() == .alertFirstButtonReturn, let w = Int(wf.stringValue), let h = Int(hf.stringValue),
              w > 0, h > 0, w <= 20000, h <= 20000 else { return }
        doc.resize(to: CGSize(width: w, height: h))
    }

    // MARK: Ansicht

    @objc func zoomIn(_ sender: Any?) { setZoom(canvas.zoom * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setZoom(canvas.zoom / 1.25) }
    @objc func actualSize(_ sender: Any?) { setZoom(1) }
    @objc func zoomToFit(_ sender: Any?) {
        let avail = scroll.contentSize
        setZoom(min(avail.width / doc.size.width, avail.height / doc.size.height) * 0.98)
    }
    private func setZoom(_ z: CGFloat) {
        canvas.zoom = max(0.05, min(16, z))
        refreshStatus()
    }

    // MARK: Menü-Zustand

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoEdit(_:)): return doc.canUndo
        case #selector(redoEdit(_:)): return doc.canRedo
        case #selector(delete(_:)), #selector(duplicate(_:)), #selector(cut(_:)),
             #selector(bringToFront(_:)), #selector(sendToBack(_:)), #selector(bringForward(_:)), #selector(sendBackward(_:)):
            return !canvas.selection.isEmpty
        default: return true
        }
    }
}
