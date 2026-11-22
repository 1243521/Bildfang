// Einstellungen: Allgemein, Aufnahme, Ausgabe, Ziele.
import AppKit
import ServiceManagement

@MainActor
final class PrefsWindow: NSWindowController, NSWindowDelegate {
    private var targets: [ClosureTarget] = []
    var onHotKeysChanged: (() -> Void)?
    var onClose: (() -> Void)?

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Bildfang Einstellungen"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        let tabs = NSTabView()
        tabs.addTabViewItem(tab("Allgemein", general()))
        tabs.addTabViewItem(tab("Aufnahme", capture()))
        tabs.addTabViewItem(tab("Ausgabe", output()))
        tabs.addTabViewItem(tab("Ziele", destinations()))
        w.contentView = tabs
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func tab(_ title: String, _ v: NSView) -> NSTabViewItem {
        let t = NSTabViewItem(identifier: title)
        t.label = title
        let box = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: box.topAnchor, constant: 16),
            v.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            v.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -20),
            v.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor, constant: -16),
        ])
        t.view = box
        return t
    }

    private func t(_ b: @escaping () -> Void) -> ClosureTarget { let x = ClosureTarget(b); targets.append(x); return x }

    private func check(_ title: String, _ get: Bool, _ set: @escaping (Bool) -> Void) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = get ? .on : .off
        b.target = t { set(b.state == .on) }
        b.action = #selector(ClosureTarget.fire)
        return b
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.alignment = .right
        return l
    }

    private func hint(_ s: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = 360
        l.widthAnchor.constraint(equalToConstant: 360).isActive = true
        return l
    }

    private func grid(_ rows: [[NSView]]) -> NSGridView {
        let g = NSGridView(views: rows)
        g.rowSpacing = 10
        g.columnSpacing = 10
        g.column(at: 0).xPlacement = .trailing
        g.rowAlignment = .firstBaseline
        return g
    }

    // MARK: Allgemein

    private func general() -> NSView {
        var rows: [[NSView]] = []
        for a in HotKeyAction.allCases {
            let list = HotKeyList(Prefs.shared.hotKeys(a), onRecording: { rec in
                if rec { HotKeyCenter.shared.unregisterAll(); MouseHotKeys.shared.paused = true } else { self.onHotKeysChanged?() }
            }, onChange: { keys in
                Prefs.shared.setHotKeys(keys, for: a)
                self.onHotKeysChanged?()
            })
            rows.append([label(a.title + ":"), list])
        }
        rows.append([NSGridCell.emptyContentView, hint("Pro Aktion sind mehrere Kürzel möglich. Klicke in ein Feld und drücke eine Taste oder eine Zusatz-Maustaste (mittlere Taste, Daumentasten) über dem Feld. ⌫ entfernt ein Kürzel. Maustasten brauchen die Freigabe unter Bedienungshilfen.")])
        let login = check("Beim Anmelden starten", SMAppService.mainApp.status == .enabled) { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSLog("Autostart: \(error)") }
        }
        rows.append([NSGridCell.emptyContentView, login])
        rows.append([NSGridCell.emptyContentView, check("Hinweis nach Speichern/Kopieren anzeigen", Prefs.shared.notify) { Prefs.shared.notify = $0 }])
        return grid(rows)
    }

    // MARK: Aufnahme

    private func capture() -> NSView {
        let p = Prefs.shared
        let delay = NSPopUpButton()
        for s in [0, 1, 2, 3, 5, 10] { delay.addItem(withTitle: s == 0 ? "Keine" : "\(s) Sekunden"); delay.lastItem?.tag = s }
        delay.selectItem(withTag: p.delay)
        delay.target = t { p.delay = delay.selectedTag() }
        delay.action = #selector(ClosureTarget.fire)
        let full = NSPopUpButton()
        full.addItems(withTitles: ["Bildschirm mit Mauszeiger", "Alle Bildschirme"])
        full.selectItem(at: p.fullscreenAll ? 1 : 0)
        full.target = t { p.fullscreenAll = full.indexOfSelectedItem == 1 }
        full.action = #selector(ClosureTarget.fire)
        return grid([
            [label("Verzögerung:"), delay],
            [label("Vollbild:"), full],
            [NSGridCell.emptyContentView, check("Mauszeiger mit aufnehmen", p.captureCursor) { p.captureCursor = $0 }],
            [NSGridCell.emptyContentView, check("Kamera-Ton abspielen", p.playSound) { p.playSound = $0 }],
            [NSGridCell.emptyContentView, check("Lupe bei der Bereichsauswahl zeigen", p.magnifier) { p.magnifier = $0 }],
            [NSGridCell.emptyContentView, check("Fensterschatten bei Fensteraufnahme", p.windowShadow) { p.windowShadow = $0 }],
            [NSGridCell.emptyContentView, hint("Bereichsauswahl: ziehen für einen Bereich, klicken für das Fenster unter der Maus, Pfeiltasten für pixelgenaues Zielen, Esc oder Rechtsklick bricht ab.")],
        ])
    }

    // MARK: Ausgabe

    private func output() -> NSView {
        let p = Prefs.shared
        let folder = NSPathControl()
        folder.url = URL(fileURLWithPath: p.outputFolder)
        folder.pathStyle = .popUp
        folder.isEditable = false
        let choose = NSButton(title: "Wählen …", target: nil, action: nil)
        choose.target = t {
            let o = NSOpenPanel()
            o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true
            o.directoryURL = URL(fileURLWithPath: p.outputFolder)
            if o.runModal() == .OK, let u = o.url { p.outputFolder = u.path; folder.url = u }
        }
        choose.action = #selector(ClosureTarget.fire)

        let preview = hint("")
        let pattern = NSTextField(string: p.filePattern)
        pattern.widthAnchor.constraint(equalToConstant: 330).isActive = true
        func update() { preview.stringValue = "Beispiel: " + p.resolve(pattern: p.filePattern.replacingOccurrences(of: "${NUM}", with: "000001"), title: "Safari") + "." + p.format.rawValue }
        let pt = t { p.filePattern = pattern.stringValue; update() }
        pattern.target = pt
        pattern.action = #selector(ClosureTarget.fire)
        NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification, object: pattern, queue: .main) { _ in pt.fire() }

        let fmt = NSPopUpButton()
        ImageFormat.allCases.forEach { fmt.addItem(withTitle: $0.title) }
        fmt.selectItem(at: ImageFormat.allCases.firstIndex(of: p.format) ?? 0)
        fmt.target = t { p.format = ImageFormat.allCases[fmt.indexOfSelectedItem]; update() }
        fmt.action = #selector(ClosureTarget.fire)

        let q = NSSlider(value: Double(p.jpegQuality), minValue: 10, maxValue: 100, target: nil, action: nil)
        q.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let ql = NSTextField(labelWithString: "\(p.jpegQuality) %")
        q.target = t { p.jpegQuality = Int(q.intValue); ql.stringValue = "\(p.jpegQuality) %" }
        q.action = #selector(ClosureTarget.fire)

        let app = NSPathControl()
        app.url = URL(fileURLWithPath: p.externalApp)
        app.pathStyle = .popUp
        app.isEditable = false
        let chooseApp = NSButton(title: "Wählen …", target: nil, action: nil)
        chooseApp.target = t {
            let o = NSOpenPanel()
            o.allowedContentTypes = [.application]
            o.directoryURL = URL(fileURLWithPath: "/Applications")
            if o.runModal() == .OK, let u = o.url { p.externalApp = u.path; app.url = u }
        }
        chooseApp.action = #selector(ClosureTarget.fire)

        update()
        return grid([
            [label("Speicherort:"), NSStackView(views: [folder, choose])],
            [label("Dateiname:"), pattern],
            [NSGridCell.emptyContentView, preview],
            [NSGridCell.emptyContentView, hint("Platzhalter: ${YYYY} ${MM} ${DD} ${hh} ${mm} ${ss} ${title} ${user} ${host} ${NUM}")],
            [label("Format:"), fmt],
            [label("JPEG/HEIC-Qualität:"), NSStackView(views: [q, ql])],
            [NSGridCell.emptyContentView, check("Dateipfad nach Speichern in die Zwischenablage", p.copyPath) { p.copyPath = $0 }],
            [label("\"In App öffnen\":"), NSStackView(views: [app, chooseApp])],
        ])
    }

    // MARK: Ziele

    private func destinations() -> NSView {
        let p = Prefs.shared
        var rows: [[NSView]] = [[NSGridCell.emptyContentView, hint("Was nach einer Aufnahme passiert. Mehrere Ziele gleichzeitig sind möglich. \"Jedes Mal fragen\" zeigt stattdessen ein Menü an der Maus.")]]
        var boxes: [Dest: NSButton] = [:]
        for d in Dest.allCases {
            let b = check(d.title, p.destinations.contains(d)) { on in
                var list = p.destinations
                if on { if !list.contains(d) { list.append(d) } } else { list.removeAll { $0 == d } }
                p.destinations = list
                if d == .picker { for (k, v) in boxes where k != .picker { v.isEnabled = !on } }
            }
            boxes[d] = b
            rows.append([NSGridCell.emptyContentView, b])
        }
        if p.destinations.contains(.picker) { for (k, v) in boxes where k != .picker { v.isEnabled = false } }
        return grid(rows)
    }
}
