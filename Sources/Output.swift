// Ziele: Editor, Zwischenablage, Datei, Drucken, App, E-Mail, Ziel-Menü. Dazu Bild schreiben und Hinweis-Meldung.
import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum Output {
    static func handle(_ shot: Shot) {
        let dests = Prefs.shared.destinations
        if dests.isEmpty || dests.contains(.picker) {
            showPicker(shot, at: nil)
            return
        }
        // Editor zuletzt, damit gespeicherte Datei schon im Editor-Titel steht
        var savedURL: URL?
        for d in dests where d != .editor {
            if let u = run(d, shot, window: nil), d == .file || d == .saveAs { savedURL = u }
        }
        if dests.contains(.editor) { EditorController.open(shot, file: savedURL) }
    }

    /// Führt ein Ziel aus. Liefert die geschriebene Datei, falls es eine gibt.
    @discardableResult
    static func run(_ d: Dest, _ shot: Shot, window: NSWindow?) -> URL? {
        switch d {
        case .editor:
            EditorController.open(shot, file: nil)
        case .clipboard:
            copy(shot)
            toast("In die Zwischenablage kopiert", url: nil)
        case .file:
            return saveDirect(shot)
        case .saveAs:
            return saveAs(shot, window: window)
        case .print:
            printImage(shot, window: window)
        case .app:
            if let url = writeTemp(shot) {
                let app = URL(fileURLWithPath: Prefs.shared.externalApp)
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        case .ocr:
            TextPicker.show(shot)
        case .mail:
            if let url = writeTemp(shot), let svc = NSSharingService(named: .composeEmail) {
                svc.perform(withItems: [url])
            }
        case .picker:
            showPicker(shot, at: window)
        }
        return nil
    }

    static func showPicker(_ shot: Shot, at window: NSWindow?) {
        let menu = NSMenu()
        let header = NSMenuItem(title: "Aufnahme \(Int(shot.pointSize.width)) × \(Int(shot.pointSize.height)) …", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for d in Dest.allCases where d != .picker {
            let item = ClosureMenuItem(title: d.title) { run(d, shot, window: window) }
            item.image = NSImage(systemSymbolName: d.symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Verwerfen") {})
        NSApp.activate(ignoringOtherApps: true)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Zwischenablage

    static func copy(_ shot: Shot) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let img = shot.nsImage
        if let png = encode(shot, format: .png) { pb.setData(png, forType: .png) }
        if let tiff = img.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }

    // MARK: Datei

    nonisolated static func encode(_ shot: Shot, format: ImageFormat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * shot.scale,
            kCGImagePropertyDPIHeight: 72 * shot.scale,
        ]
        var image = shot.image
        if format == .jpg || format == .heic {
            props[kCGImageDestinationLossyCompressionQuality] = Double(Prefs.shared.jpegQuality) / 100
        }
        if format == .jpg || format == .bmp {
            image = flattenOnWhite(image) ?? image   // kein Alpha in JPG/BMP
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    nonisolated static func flattenOnWhite(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor.white)
        ctx.fill(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    @discardableResult
    static func write(_ shot: Shot, to url: URL, format: ImageFormat) -> Bool {
        guard let data = encode(shot, format: format) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    static func uniqueURL(folder: URL, base: String, ext: String) -> URL {
        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return url
    }

    static func saveDirect(_ shot: Shot) -> URL? {
        let p = Prefs.shared
        let folder = URL(fileURLWithPath: p.outputFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = p.resolve(pattern: p.filePattern, title: shot.title)
        let url = uniqueURL(folder: folder, base: name, ext: p.format.rawValue)
        guard write(shot, to: url, format: p.format) else { return nil }
        afterSave(url)
        return url
    }

    static func afterSave(_ url: URL) {
        if Prefs.shared.copyPath {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
        toast("Gespeichert: \(url.lastPathComponent)", url: url)
    }

    static func saveAs(_ shot: Shot, window: NSWindow?, suggested: String? = nil) -> URL? {
        let p = Prefs.shared
        let panel = NSSavePanel()
        let popup = NSPopUpButton()
        ImageFormat.allCases.forEach { popup.addItem(withTitle: $0.title) }
        popup.selectItem(at: ImageFormat.allCases.firstIndex(of: p.format) ?? 0)
        let target = ClosureTarget {
            let f = ImageFormat.allCases[popup.indexOfSelectedItem]
            panel.allowedContentTypes = [f.type]
        }
        popup.target = target
        popup.action = #selector(ClosureTarget.fire)
        let label = NSTextField(labelWithString: "Format:")
        let row = NSStackView(views: [label, popup])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = row
        panel.allowedContentTypes = [p.format.type]
        panel.directoryURL = URL(fileURLWithPath: p.outputFolder)
        panel.nameFieldStringValue = suggested ?? p.resolve(pattern: p.filePattern, title: shot.title)
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        _ = target
        let fmt = ImageFormat.from(ext: url.pathExtension) ?? ImageFormat.allCases[popup.indexOfSelectedItem]
        guard write(shot, to: url, format: fmt) else { return nil }
        afterSave(url)
        return url
    }

    static func writeTemp(_ shot: Shot) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Bildfang", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let p = Prefs.shared
        let url = uniqueURL(folder: folder, base: p.resolve(pattern: p.filePattern, title: shot.title), ext: "png")
        return write(shot, to: url, format: .png) ? url : nil
    }

    // MARK: Drucken

    static func printImage(_ shot: Shot, window: NSWindow?) {
        let view = NSImageView(frame: NSRect(origin: .zero, size: shot.pointSize))
        view.image = shot.nsImage
        view.imageScaling = .scaleProportionallyDown
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        info.orientation = shot.pointSize.width > shot.pointSize.height ? .landscape : .portrait
        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = shot.title
        NSApp.activate(ignoringOtherApps: true)
        if let window { op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { op.run() }
    }

    // MARK: Hinweis

    private static var toastPanel: NSPanel?

    static func toast(_ text: String, url: URL?, onClick: (() -> Void)? = nil) {
        guard Prefs.shared.notify else { return }
        toastPanel?.orderOut(nil)
        let label = NSTextField(labelWithString: text + (url != nil ? "\nKlicken zum Zeigen im Finder" : (onClick != nil ? "\nKlicken zum Anzeigen" : "")))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byTruncatingTail
        label.preferredMaxLayoutWidth = 388
        let size = label.fittingSize
        let w = min(max(size.width + 32, 220), 420), h = size.height + 24
        guard let screen = NSScreen.main else { return }
        let frame = NSRect(x: screen.visibleFrame.maxX - w - 16, y: screen.visibleFrame.maxY - h - 16, width: w, height: h)
        let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let fx = ClickEffectView(frame: NSRect(origin: .zero, size: frame.size))
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 12
        fx.onClick = {
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            onClick?()
            panel.orderOut(nil)
        }
        label.frame = NSRect(x: 16, y: 12, width: w - 32, height: size.height)
        fx.addSubview(label)
        panel.contentView = fx
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
        toastPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + (onClick != nil ? 6 : 3.5)) {
            guard toastPanel === panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 }) {
                panel.orderOut(nil)
            }
        }
    }
}

final class ClickEffectView: NSVisualEffectView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Menüeintrag mit Closure statt Selector.
final class ClosureMenuItem: NSMenuItem {
    private let block: () -> Void
    init(title: String, key: String = "", _ block: @escaping () -> Void) {
        self.block = block
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { block() }
}

/// Ziel-Objekt für Controls mit Closure. Muss vom Aufrufer gehalten werden.
final class ClosureTarget: NSObject {
    let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func fire() { block() }
}
