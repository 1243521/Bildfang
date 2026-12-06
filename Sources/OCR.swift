// Texterkennung (OCR) über Apples Vision: Text aus einer Aufnahme herauskopieren.
import AppKit
import Vision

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

    /// Für Tastenkürzel und Ziel: erkennen, kopieren, kurz melden.
    @MainActor
    static func copyText(_ shot: Shot) {
        Output.toast("Text wird erkannt …", url: nil)
        recognize(shot.image) { text in
            guard !text.isEmpty else {
                Output.toast("Kein Text erkannt", url: nil)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let preview = text.count > 60 ? String(text.prefix(60)) + " …" : text
            Output.toast("Text kopiert (\(text.count) Zeichen)\n\(preview.replacingOccurrences(of: "\n", with: " "))", url: nil) {
                TextPanel.show(text)
            }
        }
    }
}

/// Fenster mit dem erkannten Text zum Nachbearbeiten und Kopieren.
@MainActor
final class TextPanel: NSWindowController, NSWindowDelegate {
    private static var open: [TextPanel] = []
    private let textView = NSTextView()
    private var targets: [ClosureTarget] = []

    static func show(_ text: String) {
        let p = TextPanel(text)
        open.append(p)
        NSApp.setActivationPolicy(.regular)
        p.showWindow(nil)
        p.window?.center()
        NSApp.activate(ignoringOtherApps: true)
        p.window?.makeKeyAndOrderFront(nil)
    }

    init(_ text: String) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Erkannter Text"
        w.minSize = NSSize(width: 320, height: 200)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self

        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.string = text
        tv.font = .systemFont(ofSize: 13)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.textContainerInset = NSSize(width: 8, height: 8)
        let info = NSTextField(labelWithString: "\(text.count) Zeichen, \(text.split(separator: "\n").count) Zeilen. Du kannst den Text hier noch ändern.")
        info.textColor = .secondaryLabelColor
        info.font = .systemFont(ofSize: 11)
        let copy = NSButton(title: "Alles kopieren", target: nil, action: nil)
        copy.keyEquivalent = "\r"
        let t = ClosureTarget { [weak tv, weak w] in
            guard let tv else { return }
            let sel = tv.selectedRange()
            let s = sel.length > 0 ? (tv.string as NSString).substring(with: sel) : tv.string
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s, forType: .string)
            Output.toast(sel.length > 0 ? "Auswahl kopiert" : "Text kopiert", url: nil)
            if sel.length == 0 { w?.performClose(nil) }
        }
        targets.append(t)
        copy.target = t
        copy.action = #selector(ClosureTarget.fire)
        let bottom = NSStackView(views: [info, NSView(), copy])
        bottom.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
        let stack = NSStackView(views: [scroll, bottom])
        stack.orientation = .vertical
        stack.spacing = 0
        w.contentView = stack
        w.initialFirstResponder = tv
    }
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
        if Self.open.isEmpty && EditorController.open.isEmpty && !(NSApp.delegate as! AppDelegate).prefsVisible {
            DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        }
    }
}
