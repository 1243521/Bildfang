// Einstellungen, Dateinamen-Muster und Bildformate.
import AppKit
import Carbon
import UniformTypeIdentifiers

/// Wohin eine Aufnahme geht (entspricht den "Zielen" in Greenshot).
enum Dest: String, CaseIterable, Codable {
    case editor, clipboard, ocr, file, saveAs, print, app, mail, picker

    var title: String {
        switch self {
        case .editor: return "Im Editor öffnen"
        case .clipboard: return "In die Zwischenablage"
        case .ocr: return "Text auswählen (Live Text)"
        case .file: return "Direkt speichern"
        case .saveAs: return "Speichern unter …"
        case .print: return "Drucken …"
        case .app: return "In App öffnen"
        case .mail: return "Per E-Mail senden"
        case .picker: return "Jedes Mal fragen (Ziel-Menü)"
        }
    }
    var symbol: String {
        switch self {
        case .editor: return "pencil.and.outline"
        case .clipboard: return "doc.on.clipboard"
        case .ocr: return "text.viewfinder"
        case .file: return "square.and.arrow.down"
        case .saveAs: return "square.and.arrow.down.on.square"
        case .print: return "printer"
        case .app: return "arrow.up.forward.app"
        case .mail: return "envelope"
        case .picker: return "list.bullet"
        }
    }
}

enum ImageFormat: String, CaseIterable, Codable {
    case png, jpg, tiff, heic, gif, bmp
    var title: String { rawValue.uppercased() }
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .tiff: return .tiff
        case .heic: return .heic
        case .gif: return .gif
        case .bmp: return .bmp
        }
    }
    static func from(ext: String) -> ImageFormat? {
        switch ext.lowercased() {
        case "png": return .png
        case "jpg", "jpeg": return .jpg
        case "tif", "tiff": return .tiff
        case "heic": return .heic
        case "gif": return .gif
        case "bmp": return .bmp
        default: return nil
        }
    }
}

/// Globales Tastenkürzel (Carbon-Codes, damit keine Bedienungshilfen-Freigabe nötig ist).
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var mods: UInt32
    var key: String
    /// Gesetzt, wenn das Kürzel eine Maustaste ist (2 = Mitte, 3 = Zurück, 4 = Vor …).
    var mouseButton: Int? = nil

    var display: String { HotKey.symbols(mods) + key }
    var isMouse: Bool { mouseButton != nil }

    static func mouse(_ button: Int, mods: UInt32) -> HotKey {
        let names = [2: "Mittlere Maustaste", 3: "Maustaste 4 (Zurück)", 4: "Maustaste 5 (Vor)"]
        return HotKey(keyCode: 0, mods: mods, key: names[button] ?? "Maustaste \(button + 1)", mouseButton: button)
    }

    static func symbols(_ m: UInt32) -> String {
        var s = ""
        if m & UInt32(controlKey) != 0 { s += "⌃" }
        if m & UInt32(optionKey) != 0 { s += "⌥" }
        if m & UInt32(shiftKey) != 0 { s += "⇧" }
        if m & UInt32(cmdKey) != 0 { s += "⌘" }
        return s
    }
    static func carbon(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }
    static func cocoa(_ m: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & UInt32(cmdKey) != 0 { f.insert(.command) }
        if m & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if m & UInt32(optionKey) != 0 { f.insert(.option) }
        if m & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }
    static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]
    static let specialKeys: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Leertaste", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]
    static func name(for event: NSEvent) -> String {
        if let f = functionKeys[event.keyCode] { return f }
        if let s = specialKeys[event.keyCode] { return s }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

enum HotKeyAction: String, CaseIterable {
    case region, lastRegion, window, fullscreen, ocr
    var title: String {
        switch self {
        case .region: return "Bereich aufnehmen"
        case .lastRegion: return "Letzten Bereich aufnehmen"
        case .window: return "Fenster aufnehmen"
        case .fullscreen: return "Vollbild aufnehmen"
        case .ocr: return "Text aus Bereich auswählen"
        }
    }
    var defaultKey: HotKey {
        let m = UInt32(optionKey | shiftKey)
        switch self {
        case .region: return HotKey(keyCode: 18, mods: m, key: "1")
        case .lastRegion: return HotKey(keyCode: 19, mods: m, key: "2")
        case .window: return HotKey(keyCode: 20, mods: m, key: "3")
        case .fullscreen: return HotKey(keyCode: 21, mods: m, key: "4")
        case .ocr: return HotKey(keyCode: 23, mods: m, key: "5")
        }
    }
}

final class Prefs {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    init() {
        d.register(defaults: [
            "outputFolder": ("~/Desktop" as NSString).expandingTildeInPath,
            "filePattern": "Bildfang ${YYYY}-${MM}-${DD} um ${hh}.${mm}.${ss}",
            "format": ImageFormat.png.rawValue,
            "jpegQuality": 85,
            "copyPath": false,
            "destinations": [Dest.editor.rawValue],
            "captureCursor": false,
            "playSound": true,
            "delay": 0,
            "magnifier": true,
            "windowShadow": true,
            "fullscreenAll": false,
            "notify": true,
            "externalApp": "/System/Applications/Preview.app",
            "counter": 1,
        ])
    }

    var outputFolder: String { get { d.string(forKey: "outputFolder")! } set { d.set(newValue, forKey: "outputFolder") } }
    var filePattern: String { get { d.string(forKey: "filePattern")! } set { d.set(newValue, forKey: "filePattern") } }
    var format: ImageFormat {
        get { ImageFormat(rawValue: d.string(forKey: "format") ?? "") ?? .png }
        set { d.set(newValue.rawValue, forKey: "format") }
    }
    var jpegQuality: Int { get { d.integer(forKey: "jpegQuality") } set { d.set(newValue, forKey: "jpegQuality") } }
    var copyPath: Bool { get { d.bool(forKey: "copyPath") } set { d.set(newValue, forKey: "copyPath") } }
    var destinations: [Dest] {
        get { (d.stringArray(forKey: "destinations") ?? []).compactMap(Dest.init) }
        set { d.set(newValue.map(\.rawValue), forKey: "destinations") }
    }
    var captureCursor: Bool { get { d.bool(forKey: "captureCursor") } set { d.set(newValue, forKey: "captureCursor") } }
    var playSound: Bool { get { d.bool(forKey: "playSound") } set { d.set(newValue, forKey: "playSound") } }
    var delay: Int { get { d.integer(forKey: "delay") } set { d.set(newValue, forKey: "delay") } }
    var magnifier: Bool { get { d.bool(forKey: "magnifier") } set { d.set(newValue, forKey: "magnifier") } }
    var windowShadow: Bool { get { d.bool(forKey: "windowShadow") } set { d.set(newValue, forKey: "windowShadow") } }
    var fullscreenAll: Bool { get { d.bool(forKey: "fullscreenAll") } set { d.set(newValue, forKey: "fullscreenAll") } }
    var notify: Bool { get { d.bool(forKey: "notify") } set { d.set(newValue, forKey: "notify") } }
    var externalApp: String { get { d.string(forKey: "externalApp")! } set { d.set(newValue, forKey: "externalApp") } }

    var lastRegion: NSRect? {
        get { d.string(forKey: "lastRegion").map(NSRectFromString).flatMap { $0.isEmpty ? nil : $0 } }
        set { d.set(newValue.map(NSStringFromRect), forKey: "lastRegion") }
    }

    func hotKey(_ a: HotKeyAction) -> HotKey? {
        guard let data = d.data(forKey: "hk." + a.rawValue) else { return a.defaultKey }
        if data.isEmpty { return nil }   // bewusst gelöscht
        return try? JSONDecoder().decode(HotKey.self, from: data)
    }
    func setHotKey(_ k: HotKey?, for a: HotKeyAction) {
        d.set(k.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "hk." + a.rawValue)
    }

    /// Alle Kürzel einer Aktion (Tastatur und Maus). Übernimmt das alte Einzel-Kürzel.
    func hotKeys(_ a: HotKeyAction) -> [HotKey] {
        if let data = d.data(forKey: "hks." + a.rawValue), let list = try? JSONDecoder().decode([HotKey].self, from: data) {
            return list
        }
        return hotKey(a).map { [$0] } ?? []
    }
    func setHotKeys(_ list: [HotKey], for a: HotKeyAction) {
        d.set(try? JSONEncoder().encode(list), forKey: "hks." + a.rawValue)
    }

    /// Löst Platzhalter wie ${YYYY} auf. ${NUM} zählt hoch.
    func resolve(pattern: String, title: String) -> String {
        let now = Date()
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        func two(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        var s = pattern
        let map: [String: String] = [
            "YYYY": String(c.year ?? 0), "MM": two(c.month), "DD": two(c.day),
            "hh": two(c.hour), "mm": two(c.minute), "ss": two(c.second),
            "title": title.isEmpty ? "Aufnahme" : title,
            "user": NSUserName(), "host": Host.current().localizedName ?? "Mac",
        ]
        for (k, v) in map { s = s.replacingOccurrences(of: "${\(k)}", with: v) }
        if s.contains("${NUM}") {
            let n = d.integer(forKey: "counter")
            d.set(n + 1, forKey: "counter")
            s = s.replacingOccurrences(of: "${NUM}", with: String(format: "%06d", n))
        }
        // Zeichen, die im Dateisystem stören
        for bad in ["/", ":"] { s = s.replacingOccurrences(of: bad, with: "-") }
        return s.trimmingCharacters(in: .whitespaces).isEmpty ? "Aufnahme" : s
    }
}
