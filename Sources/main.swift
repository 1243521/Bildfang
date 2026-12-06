// Bildfang - Screenshot-Werkzeug für die Menüleiste mit Editor (Funktionsumfang nach Greenshot).
import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var prefs: PrefsWindow?
    var prefsVisible: Bool { prefs?.window?.isVisible == true }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            let img = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Bildfang")
            img?.isTemplate = true
            b.image = img
            b.toolTip = "Bildfang"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        if SelfTest.runIfRequested() || CopyTest.runIfRequested() { return }
        registerHotKeys(showConflicts: true)
        OCR.warmUp()

        // Beim ersten Start einmal die Berechtigung anfragen
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        EditorController.openFile(URL(fileURLWithPath: filename))
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for c in EditorController.open where c.doc.dirty {
            c.window?.makeKeyAndOrderFront(nil)
            if !c.windowShouldClose(c.window!) { return .terminateCancel }
            c.doc.dirty = false
        }
        return .terminateNow
    }

    func registerHotKeys(showConflicts: Bool = false) {
        var keys: [(HotKeyAction, HotKey?, () -> Void)] = []
        var mouse: [(HotKey, () -> Void)] = []
        for a in HotKeyAction.allCases {
            for k in Prefs.shared.hotKeys(a) {
                if k.isMouse { mouse.append((k, { Self.run(a) })) } else { keys.append((a, k, { Self.run(a) })) }
            }
        }
        let failed = HotKeyCenter.shared.register(keys)
        MouseHotKeys.shared.paused = false
        MouseHotKeys.shared.set(mouse)
        if showConflicts && !failed.isEmpty {
            Output.toast("Kürzel schon belegt: " + Set(failed.map(\.title)).sorted().joined(separator: ", "), url: nil)
        }
    }

    static func run(_ a: HotKeyAction) {
        switch a {
        case .region: Capturer.shared.start(.region)
        case .lastRegion: Capturer.shared.start(.lastRegion)
        case .window: Capturer.shared.start(.window)
        case .fullscreen: Capturer.shared.start(.fullscreen)
        case .ocr: Capturer.shared.start(.ocr)
        }
    }

    // MARK: Menüleisten-Menü (wird bei jedem Öffnen neu gebaut, damit Häkchen stimmen)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for a in HotKeyAction.allCases {
            let item = ClosureMenuItem(title: a.title) {
                // Menü muss erst zu sein, sonst landet es in der Aufnahme
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { Self.run(a) }
            }
            if let k = Prefs.shared.hotKeys(a).first(where: { !$0.isMouse }) {
                item.keyEquivalent = k.key.count == 1 ? k.key.lowercased() : ""
                item.keyEquivalentModifierMask = HotKey.cocoa(k.mods)
                if k.key.count > 1 { item.title += "   " + k.display }
            }
            item.image = NSImage(systemSymbolName: ["rectangle.dashed", "arrow.counterclockwise", "macwindow", "display", "text.viewfinder"][HotKeyAction.allCases.firstIndex(of: a)!], accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Bild aus Datei öffnen …") { EditorController.openPanel() })
        menu.addItem(ClosureMenuItem(title: "Bild aus Zwischenablage öffnen") { EditorController.openClipboard() })
        menu.addItem(.separator())

        // Schnelleinstellungen wie im Greenshot-Tray
        let quick = NSMenu()
        let p = Prefs.shared
        for d in Dest.allCases {
            let i = ClosureMenuItem(title: d.title) {
                var list = p.destinations
                if list.contains(d) { list.removeAll { $0 == d } } else { list.append(d) }
                p.destinations = list
            }
            i.state = p.destinations.contains(d) ? .on : .off
            quick.addItem(i)
        }
        let destItem = NSMenuItem(title: "Ziele", action: nil, keyEquivalent: "")
        destItem.submenu = quick
        menu.addItem(destItem)

        let cursor = ClosureMenuItem(title: "Mauszeiger aufnehmen") { p.captureCursor.toggle() }
        cursor.state = p.captureCursor ? .on : .off
        menu.addItem(cursor)
        let sound = ClosureMenuItem(title: "Kamera-Ton") { p.playSound.toggle() }
        sound.state = p.playSound ? .on : .off
        menu.addItem(sound)
        let login = ClosureMenuItem(title: "Beim Anmelden starten") {
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
            } catch { NSLog("Autostart: \(error)") }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(ClosureMenuItem(title: "Einstellungen …", key: ",") { [weak self] in self?.showPrefs(nil) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Über Bildfang") { [weak self] in self?.about(nil) })
        menu.addItem(ClosureMenuItem(title: "Bildfang beenden", key: "q") { NSApp.terminate(nil) })
    }

    @objc func showPrefs(_ sender: Any?) {
        if prefs == nil {
            let w = PrefsWindow()
            w.onHotKeysChanged = { [weak self] in self?.registerHotKeys(showConflicts: true) }
            w.onClose = { if EditorController.open.isEmpty { DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) } } }
            prefs = w
        }
        NSApp.setActivationPolicy(.regular)
        prefs?.showWindow(nil)
        prefs?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func about(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "Bildschirmfotos aufnehmen, beschriften und weitergeben.\nFunktionsumfang angelehnt an Greenshot.",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    @objc func newRegion(_ sender: Any?) { Capturer.shared.start(.region) }
    @objc func newWindow(_ sender: Any?) { Capturer.shared.start(.window) }
    @objc func newFullscreen(_ sender: Any?) { Capturer.shared.start(.fullscreen) }
    @objc func openDocument(_ sender: Any?) { EditorController.openPanel() }
    @objc func openFromClipboard(_ sender: Any?) { EditorController.openClipboard() }

    // MARK: Hauptmenü (sichtbar, solange ein Editor offen ist)

    private func buildMainMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.submenu = m
            main.addItem(i)
        }
        func item(_ t: String, _ sel: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let E = EditorController.self
        sub("Bildfang", [
            item("Über Bildfang", #selector(about(_:))),
            .separator(),
            item("Einstellungen …", #selector(showPrefs(_:)), ","),
            .separator(),
            item("Bildfang ausblenden", #selector(NSApplication.hide(_:)), "h"),
            item("Andere ausblenden", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Bildfang beenden", #selector(NSApplication.terminate(_:)), "q"),
        ])
        sub("Ablage", [
            item("Bereich aufnehmen", #selector(newRegion(_:)), "n"),
            item("Fenster aufnehmen", #selector(newWindow(_:)), "n", [.command, .shift]),
            item("Vollbild aufnehmen", #selector(newFullscreen(_:)), "n", [.command, .option]),
            .separator(),
            item("Öffnen …", #selector(openDocument(_:)), "o"),
            item("Aus Zwischenablage öffnen", #selector(openFromClipboard(_:)), "v", [.command, .shift]),
            .separator(),
            item("Schließen", #selector(NSWindow.performClose(_:)), "w"),
            item("Speichern", #selector(E.saveDocument(_:)), "s"),
            item("Speichern unter …", #selector(E.saveDocumentAs(_:)), "s", [.command, .shift]),
            item("Als Projekt speichern (bearbeitbar) …", #selector(E.saveProject(_:)), "s", [.command, .option]),
            .separator(),
            item("Bild kopieren", #selector(E.copyImage(_:)), "c", [.command, .shift]),
            item("Text im Bild hervorheben", #selector(E.recognizeText(_:)), "t", [.command, .shift]),
            item("Gesamten Text kopieren", #selector(E.copyAllText(_:)), "c", [.command, .option, .shift]),
            item("Per E-Mail senden …", #selector(E.mailImage(_:))),
            item("In App öffnen", #selector(E.openInApp(_:))),
            item("Teilen …", #selector(E.shareImage(_:))),
            .separator(),
            item("Drucken …", #selector(E.printDocument(_:)), "p"),
        ])
        sub("Bearbeiten", [
            item("Rückgängig", #selector(E.undoEdit(_:)), "z"),
            item("Wiederholen", #selector(E.redoEdit(_:)), "z", [.command, .shift]),
            .separator(),
            item("Ausschneiden", #selector(NSText.cut(_:)), "x"),
            item("Kopieren", #selector(NSText.copy(_:)), "c"),
            item("Einsetzen", #selector(NSText.paste(_:)), "v"),
            item("Löschen", #selector(NSText.delete(_:))),
            item("Duplizieren", #selector(E.duplicate(_:)), "d"),
            item("Alles auswählen", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Ganz nach vorne", #selector(E.bringToFront(_:)), "f", [.command, .shift]),
            item("Eine Ebene nach vorne", #selector(E.bringForward(_:)), "f", [.command, .option]),
            item("Eine Ebene nach hinten", #selector(E.sendBackward(_:)), "b", [.command, .option]),
            item("Ganz nach hinten", #selector(E.sendToBack(_:)), "b", [.command, .shift]),
        ])
        sub("Bild", [
            item("Zuschneiden", #selector(E.cropTool(_:)), "k"),
            item("Größe ändern …", #selector(E.resizeImage(_:)), "r", [.command, .option]),
            item("Links drehen", #selector(E.rotateLeft(_:)), "l"),
            item("Rechts drehen", #selector(E.rotateRight(_:)), "r"),
            .separator(),
            item("Schlagschatten", #selector(E.effectShadow(_:))),
            item("Abgerissene Kanten", #selector(E.effectTorn(_:))),
            item("Rahmen (Linienfarbe)", #selector(E.effectBorder(_:))),
            item("Graustufen", #selector(E.effectGray(_:))),
            item("Farben umkehren", #selector(E.effectInvert(_:))),
        ])
        sub("Darstellung", [
            item("Vergrößern", #selector(E.zoomIn(_:)), "+"),
            item("Verkleinern", #selector(E.zoomOut(_:)), "-"),
            item("Originalgröße", #selector(E.actualSize(_:)), "0"),
            item("Einpassen", #selector(E.zoomToFit(_:)), "9"),
        ])
        let win = NSMenu(title: "Fenster")
        win.addItem(item("Im Dock ablegen", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Zoomen", #selector(NSWindow.performZoom(_:))))
        let wi = NSMenuItem(title: "Fenster", action: nil, keyEquivalent: "")
        wi.submenu = win
        main.addItem(wi)
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
