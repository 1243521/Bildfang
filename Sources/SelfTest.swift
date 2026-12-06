// Selbsttest: BILDFANG_SELFTEST=<ordner> öffnet einen Editor mit jedem Objekttyp,
// schreibt Fenster-Schnappschuss + exportiertes Bild und beendet sich.
import AppKit

@MainActor
enum SelfTest {
    static func runIfRequested() -> Bool {
        guard let dir = ProcessInfo.processInfo.environment["BILDFANG_SELFTEST"] else { return false }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scale: CGFloat = 2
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
        let shot = Shot(image: ctx.makeImage()!, scale: scale, title: "Selbsttest")

        func el(_ k: Tool, _ a: CGPoint, _ b: CGPoint, _ f: (inout Element) -> Void = { _ in }) -> Element {
            var e = CanvasView.defaultTemplate(k); e.kind = k; e.a = a; e.b = b; f(&e); return e
        }
        var els: [Element] = [
            el(.rect, CGPoint(x: 30, y: 30), CGPoint(x: 200, y: 120)),
            el(.ellipse, CGPoint(x: 230, y: 30), CGPoint(x: 380, y: 120)) { $0.fill = RGBA(1, 1, 1, 0.4) },
            el(.line, CGPoint(x: 420, y: 40), CGPoint(x: 560, y: 110)),
            el(.arrow, CGPoint(x: 600, y: 120), CGPoint(x: 760, y: 40)) { $0.width = 4; $0.arrows = .both },
            el(.text, CGPoint(x: 30, y: 150), CGPoint(x: 260, y: 190)) { $0.text = "Hallo Text"; $0.fill = .white },
            el(.bubble, CGPoint(x: 330, y: 160), CGPoint(x: 520, y: 220)) { $0.text = "Sprechblase"; $0.tail = CGPoint(x: 300, y: 260) },
            el(.counter, CGPoint(x: 600, y: 160), CGPoint(x: 630, y: 190)),
            el(.counter, CGPoint(x: 650, y: 160), CGPoint(x: 680, y: 190)),
            el(.highlight, CGPoint(x: 18, y: 280), CGPoint(x: 400, y: 305)),
            el(.obfuscate, CGPoint(x: 18, y: 320), CGPoint(x: 400, y: 380)),
            el(.obfuscate, CGPoint(x: 420, y: 320), CGPoint(x: 700, y: 380)) { $0.omode = .blur },
            el(.highlight, CGPoint(x: 720, y: 280), CGPoint(x: 880, y: 440)) { $0.hmode = .magnify },
        ]
        var free = el(.freehand, .zero, .zero)
        free.points = (0..<40).map { CGPoint(x: 100 + CGFloat($0) * 8, y: 470 + sin(CGFloat($0) / 3) * 30) }
        els.append(free)

        let c = EditorController.open(shot, file: nil, elements: els)
        c.canvas.selection = [els[3].id]
        c.canvas.tool = .select
        c.canvas.selection = [els[3].id]

        // Bild-Operationen und Projekt-Rundreise prüfen
        var report: [String] = []
        let png = Output.encode(c.doc.shot(), format: .png)
        report.append("export png bytes: \(png?.count ?? 0)")
        for f in ImageFormat.allCases {
            report.append("encode \(f.rawValue): \(Output.encode(c.doc.shot(), format: f)?.count ?? -1)")
        }
        if let data = c.doc.projectData(), let (s2, e2) = EditorDoc.load(project: data) {
            report.append("project roundtrip: \(s2.image.width)x\(s2.image.height) elements \(e2.count)")
        }
        report.append("canvas frame: \(c.canvas.frame) zoom \(c.canvas.zoom) doc \(c.doc.size) clip \(c.canvas.superview!.bounds)")
        report.append("pattern: " + Prefs.shared.resolve(pattern: Prefs.shared.filePattern, title: "Test"))

        var ocrText = "(OCR nicht fertig)"
        OCR.recognize(shot.image) { ocrText = $0 }
        TextPicker.show(shot)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
            let lt = c.canvas.liveText
            report.append("livetext editor chars: \(lt.analysis?.transcript.count ?? -1)")
            // Zeile 10 liegt bei y≈400 (oben links), x≈100: Text, kein Objekt
            c.canvas.tool = .select
            c.canvas.selection = []
            func hit(_ p: CGPoint) -> String {
                let root = c.window!.contentView!.superview!
                let inRoot = root.convert(c.canvas.convert(NSPoint(x: p.x * c.canvas.zoom, y: p.y * c.canvas.zoom), to: nil), from: nil)
                let v = root.hitTest(inRoot)
                return v === c.canvas ? "canvas" : (v === lt || v?.isDescendant(of: lt) == true ? "livetext" : String(describing: v))
            }
            report.append("hit text line 10: \(hit(CGPoint(x: 120, y: 389)))")
            report.append("hit rect object: \(hit(CGPoint(x: 100, y: 75)))")
            report.append("hit empty area: \(hit(CGPoint(x: 700, y: 520)))")
            c.canvas.tool = .rect
            report.append("hit text with rect tool: \(hit(CGPoint(x: 120, y: 389)))")
            c.canvas.tool = .select
            lt.selectableItemsHighlighted = true
            snapshot(c.window!, to: out.appendingPathComponent("editor-livetext.png"))
            if let pw = NSApp.windows.first(where: { $0.title == "Text auswählen" }) {
                snapshot(pw, to: out.appendingPathComponent("textpicker.png"))
                report.append("textpicker open")
            }
            lt.selectableItemsHighlighted = false
            report.append("ocr lines: \(ocrText.split(separator: "\n").count)\n--- ocr ---\n\(ocrText)\n---")
            snapshot(c.window!, to: out.appendingPathComponent("editor.png"))
            try? png?.write(to: out.appendingPathComponent("export.png"))
            let d2 = EditorDoc(shot: shot); d2.elements = els
            d2.rotate(clockwise: true)
            try? Output.encode(d2.shot(), format: .png)?.write(to: out.appendingPathComponent("rotated.png"))
            d2.undo()
            report.append("undo after rotate size: \(d2.image.width)x\(d2.image.height)")
            d2.applyEffect(Effects.tornEdges)
            try? Output.encode(d2.shot(), format: .png)?.write(to: out.appendingPathComponent("torn.png"))
            d2.undo()
            d2.crop(CGRect(x: 100, y: 100, width: 300, height: 200))
            report.append("crop size: \(d2.image.width)x\(d2.image.height), first element a: \(d2.elements[0].a)")
            c.canvas.tool = .highlight
            snapshot(c.window!, to: out.appendingPathComponent("editor-highlight.png"))
            c.canvas.tool = .crop
            c.canvas.cropRect = CGRect(x: 50, y: 50, width: 400, height: 250)
            snapshot(c.window!, to: out.appendingPathComponent("editor-crop.png"))
            let p = PrefsWindow()
            p.showWindow(nil)
            snapshot(p.window!, to: out.appendingPathComponent("prefs.png"))
            try? report.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
            c.doc.dirty = false
            exit(0)
        }
        return true
    }

    static func snapshot(_ w: NSWindow, to url: URL) {
        guard let v = w.contentView?.superview ?? w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
