// Texterkennung (OCR) über Apples Vision: Text aus einer Aufnahme herauskopieren.
import AppKit
import Vision
import VisionKit

enum OCR {
    /// Erkennt Text im Bild. Läuft im Hintergrund, Ergebnis kommt auf dem Hauptthread.
    static func recognize(_ image: CGImage, completion: @escaping @MainActor (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.automaticallyDetectsLanguage = true
            req.recognitionLanguages = ["de-DE", "en-US"]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            var text = ""
            let t0 = Date()
            defer { if ProcessInfo.processInfo.environment["BILDFANG_SELFTEST"] != nil { NSLog("Bildfang OCR: %.2fs, %d Zeichen", Date().timeIntervalSince(t0), text.count) } }
            do {
                try handler.perform([req])
                text = lines(req.results ?? []).joined(separator: "\n")
            } catch {
                NSLog("Bildfang OCR: \(error)")
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(text) } }
        }
    }

    /// Lädt die Erkennungsmodelle einmal vor, damit die erste echte Erkennung nicht viele Sekunden dauert.
    static func warmUp() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8) {
            guard let ctx = CGContext(data: nil, width: 240, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(CGColor.white)
            ctx.fill(CGRect(x: 0, y: 0, width: 240, height: 60))
            guard let img = ctx.makeImage() else { return }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.automaticallyDetectsLanguage = true
            req.recognitionLanguages = ["de-DE", "en-US"]
            try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        }
    }

    /// Fasst Textstücke, die auf derselben Höhe liegen, zu Zeilen zusammen (z. B. Tabellenspalten).
    static func lines(_ obs: [VNRecognizedTextObservation]) -> [String] {
        let items = obs.compactMap { o -> (CGRect, String)? in
            guard let s = o.topCandidates(1).first?.string else { return nil }
            return (o.boundingBox, s)
        }
        // Vision-Koordinaten: Ursprung unten links, 0...1
        let sorted = items.sorted { $0.0.midY > $1.0.midY }
        var rows: [[(CGRect, String)]] = []
        for it in sorted {
            if let last = rows.last?.first, abs(last.0.midY - it.0.midY) < min(last.0.height, it.0.height) * 0.5 {
                rows[rows.count - 1].append(it)
            } else {
                rows.append([it])
            }
        }
        return rows.map { $0.sorted { $0.0.minX < $1.0.minX }.map(\.1).joined(separator: "  ") }
    }
}

/// Fenster, das ⌘C abfängt, bevor VisionKit-Ansichten es schlucken.
final class CopyWindow: NSWindow {
    /// Liefert true, wenn ⌘C erledigt ist.
    var copyHandler: (() -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "c", copyHandler?() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Live Text wie in Vorschau: Bild zeigen, Text darin markieren und kopieren.
enum LiveText {
    static let analyzer = ImageAnalyzer()

    static func analyze(_ image: CGImage) async -> ImageAnalysis? {
        try? await analyzer.analyze(image, orientation: .up, configuration: ImageAnalyzer.Configuration([.text]))
    }

    @MainActor static func copy(_ s: String, note: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        Output.toast(note, url: nil)
    }
}

/// Kleines Fenster für ⌥⇧5 und das Ziel "Text auswählen": Text markieren, ⌘C, oder alles kopieren.
@MainActor
final class TextPicker: NSWindowController, NSWindowDelegate {
    private static var open: [TextPicker] = []
    private let shot: Shot
    private let imageView = NSImageView()
    let overlay = ImageAnalysisOverlayView()
    private let status = NSTextField(labelWithString: "Text wird erkannt …")
    private let copyAll = NSButton(title: "Alles kopieren", target: nil, action: nil)
    private var targets: [ClosureTarget] = []

    static func show(_ shot: Shot) {
        let p = TextPicker(shot)
        open.append(p)
        NSApp.setActivationPolicy(.regular)
        p.showWindow(nil)
        p.window?.center()
        NSApp.activate(ignoringOtherApps: true)
        p.window?.makeKeyAndOrderFront(nil)
    }

    init(_ shot: Shot) {
        self.shot = shot
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1400, height: 900)
        let img = shot.pointSize
        let f = min(1, screen.width * 0.7 / img.width, (screen.height * 0.7 - 50) / img.height)
        let size = NSSize(width: max(420, img.width * f), height: max(160, img.height * f) + 50)
        let w = CopyWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Text auswählen"
        w.minSize = NSSize(width: 360, height: 180)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self

        imageView.image = shot.nsImage
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.isEditable = false
        overlay.trackingImageView = imageView
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true   // kein Live-Text-Knopf, Hervorheben läuft über ⇧⌘T
        overlay.autoresizingMask = [.width, .height]
        imageView.addSubview(overlay)

        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        copyAll.keyEquivalent = "\r"
        copyAll.isEnabled = false
        let t1 = ClosureTarget { [weak self] in self?.copyEverything(close: true) }
        copyAll.target = t1; copyAll.action = #selector(ClosureTarget.fire)
        let edit = NSButton(title: "Im Editor öffnen", target: nil, action: nil)
        let t2 = ClosureTarget { [weak self] in
            guard let self else { return }
            EditorController.open(self.shot, file: nil)
            self.window?.performClose(nil)
        }
        edit.target = t2; edit.action = #selector(ClosureTarget.fire)
        targets = [t1, t2]
        let bottom = NSStackView(views: [status, NSView(), edit, copyAll])
        bottom.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [imageView, bottom])
        stack.orientation = .vertical
        stack.spacing = 0
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        w.contentView = stack
        w.copyHandler = { [weak self] in self?.copy(nil); return true }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let a = await LiveText.analyze(shot.image)
            self.overlay.frame = self.imageView.bounds
            self.overlay.analysis = a
            self.overlay.isSupplementaryInterfaceHidden = true
            let found = !(a?.transcript.isEmpty ?? true)
            self.overlay.selectableItemsHighlighted = found
            self.copyAll.isEnabled = found
            self.status.stringValue = found ? "Text markieren und mit ⌘C kopieren, oder alles kopieren." : "Kein Text im Bild gefunden."
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func copyEverything(close: Bool) {
        guard let t = overlay.analysis?.transcript, !t.isEmpty else { return }
        LiveText.copy(t, note: "Text kopiert (\(t.count) Zeichen)")
        if close { window?.performClose(nil) }
    }

    /// ⌘C: markierten Text kopieren, ohne Markierung alles.
    @objc func copy(_ sender: Any?) {
        if overlay.hasActiveTextSelection {
            LiveText.copy(overlay.selectedText, note: "Auswahl kopiert")
        } else {
            copyEverything(close: false)
        }
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
        if Self.open.isEmpty && EditorController.open.isEmpty && !(NSApp.delegate as! AppDelegate).prefsVisible {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }
}
