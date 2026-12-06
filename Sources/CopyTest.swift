// Kopiertest: BILDFANG_COPYTEST=<ordner> zieht per simulierter Maus über Text im Editor und
// im Textfenster, drückt ⌘C und schreibt, was in der Zwischenablage landet. Stellt die Zwischenablage wieder her.
import AppKit

@MainActor
enum CopyTest {
    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["BILDFANG_COPYTEST"] else { return false }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let saved = savePasteboard()
        let shot = sampleShot()
        var report: [String] = []

        let ed = EditorController.open(shot, file: nil)
        let canvas = ed.canvas
        // Zeile n: Mitte bei y = 29 + (n-1)*40 (oben links), Text ab x = 20
        func line(_ n: Int) -> CGFloat { 29 + CGFloat(n - 1) * 40 }

        var steps: [(String, () -> Void)] = []
        func editorCase(_ name: String, from a: CGPoint, to b: CGPoint) {
            steps.append((name, {
                NSPasteboard.general.clearContents()
                let z = canvas.zoom
                let start = NSPoint(x: a.x * z, y: a.y * z)
                let inSuper = canvas.convert(start, to: canvas.superview)
                let hit = ed.window!.contentView!.superview!.hitTest(ed.window!.contentView!.superview!.convert(canvas.convert(start, to: nil), from: nil))
                report.append("[\(name)] analysis=\(canvas.liveText.analysis?.transcript.count ?? -1) canvasHit=\(String(describing: canvas.hitTest(inSuper).map { type(of: $0) })) windowHit=\(String(describing: hit.map { type(of: $0) })) hasText=\(canvas.liveText.hasText(at: canvas.liveText.convert(start, from: canvas)))")
                drag(canvas, NSPoint(x: a.x * z, y: a.y * z), NSPoint(x: b.x * z, y: b.y * z))
            }))
            steps.append((name + " ⌘C", {
                let lt = canvas.liveText
                report.append("[\(name)] selection=\(lt.hasActiveTextSelection) responder=\(type(of: ed.window!.firstResponder!)) selected=\(lt.selectedText.debugDescription)")
                pressCmdC(ed.window!)
                report.append("[\(name)] pasteboard=\(NSPasteboard.general.string(forType: .string).debugDescription) types=\(NSPasteboard.general.types?.map(\.rawValue) ?? [])")
            }))
        }
        editorCase("Editor: auf Text starten", from: CGPoint(x: 30, y: line(10)), to: CGPoint(x: 300, y: line(10)))
        editorCase("Editor: links neben Text starten", from: CGPoint(x: 8, y: line(5)), to: CGPoint(x: 300, y: line(5)))
        editorCase("Editor: mehrere Zeilen", from: CGPoint(x: 30, y: line(2)), to: CGPoint(x: 200, y: line(4)))
        editorCase("Editor: zwischen Zeilen starten", from: CGPoint(x: 30, y: line(7) + 20), to: CGPoint(x: 300, y: line(8)))

        var picker: TextPicker?
        steps.append(("Picker öffnen", {
            TextPicker.show(shot)
            picker = NSApp.windows.compactMap { $0.windowController as? TextPicker }.first
        }))
        steps.append(("Picker warten", {}))
        func pickerCase(_ name: String, from a: CGPoint, to b: CGPoint) {
            steps.append((name, {
                guard let p = picker, let iv = p.overlay.superview else { return }
                NSPasteboard.general.clearContents()
                drag(iv, viewPoint(iv, a, shot), viewPoint(iv, b, shot))
            }))
            steps.append((name + " ⌘C", {
                guard let p = picker, let w = p.window else { report.append("[\(name)] Fenster fehlt"); return }
                report.append("[\(name)] selection=\(p.overlay.hasActiveTextSelection) responder=\(type(of: w.firstResponder!)) selected=\(p.overlay.selectedText.debugDescription)")
                pressCmdC(w)
                report.append("[\(name)] pasteboard=\(NSPasteboard.general.string(forType: .string).debugDescription) open=\(w.isVisible) ivFlipped=\(p.overlay.superview?.isFlipped ?? false)")
            }))
        }
        pickerCase("Picker: auf Text starten", from: CGPoint(x: 30, y: line(3)), to: CGPoint(x: 300, y: line(3)))
        pickerCase("Picker: links neben Text", from: CGPoint(x: 6, y: line(6)), to: CGPoint(x: 260, y: line(6)))

        // Schritte nacheinander, nach 4 s Erkennung
        func run(_ i: Int) {
            guard i < steps.count else {
                try? report.joined(separator: "\n").write(to: out.appendingPathComponent("copytest.txt"), atomically: true, encoding: .utf8)
                restorePasteboard(saved)
                ed.doc.dirty = false
                exit(0)
            }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + (steps[i].0 == "Picker öffnen" ? 3 : 0.6)) { run(i + 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { run(0) }
        return true
    }

    /// Bildpunkt (oben links) -> Punkt in einer NSImageView mit proportionaler Skalierung.
    static func viewPoint(_ iv: NSView, _ p: CGPoint, _ shot: Shot) -> NSPoint {
        let s = shot.pointSize, b = iv.bounds
        let f = min(b.width / s.width, b.height / s.height)
        let ox = (b.width - s.width * f) / 2, oy = (b.height - s.height * f) / 2
        return iv.isFlipped ? NSPoint(x: ox + p.x * f, y: oy + p.y * f) : NSPoint(x: ox + p.x * f, y: oy + (s.height - p.y) * f)
    }

    static func drag(_ view: NSView, _ a: NSPoint, _ b: NSPoint) {
        guard let w = view.window else { return }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        let pa = view.convert(a, to: nil), pb = view.convert(b, to: nil)
        func ev(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseUp ? 0 : 1)!
        }
        for i in 1...12 {
            let t = CGFloat(i) / 12
            NSApp.postEvent(ev(.leftMouseDragged, NSPoint(x: pa.x + (pb.x - pa.x) * t, y: pa.y + (pb.y - pa.y) * t)), atStart: false)
        }
        NSApp.postEvent(ev(.leftMouseUp, pb), atStart: false)
        w.sendEvent(ev(.leftMouseDown, pa))
    }

    static func pressCmdC(_ w: NSWindow) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: w.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c",
                                 isARepeat: false, keyCode: 8)!
        // Reihenfolge wie bei AppKit: erst das Fenster, dann das Hauptmenü
        if !w.performKeyEquivalent(with: e) {
            _ = NSApp.mainMenu?.performKeyEquivalent(with: e)
        }
    }

    static func sampleShot() -> Shot {
        let w = 900, h = 560
        let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGradient(starting: .systemTeal, ending: .systemIndigo)!.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 30)
        for i in 0..<12 {
            ("Beispieltext Zeile \(i + 1): Bildfang Selbsttest 0123456789" as NSString)
                .draw(at: NSPoint(x: 20, y: 520 - i * 40), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
        }
        NSGraphicsContext.current = nil
        return Shot(image: ctx.makeImage()!, scale: 2, title: "Kopiertest")
    }

    static func savePasteboard() -> [[NSPasteboard.PasteboardType: Data]] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
    }
    static func restorePasteboard(_ items: [[NSPasteboard.PasteboardType: Data]]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let restored = items.map { dict -> NSPasteboardItem in
            let it = NSPasteboardItem()
            for (t, v) in dict { it.setData(v, forType: t) }
            return it
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
    }
}
