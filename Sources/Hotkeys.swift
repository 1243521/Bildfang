// Globale Tastenkürzel über Carbon (funktioniert ohne Bedienungshilfen-Freigabe) und ein Aufnahme-Feld dafür.
import AppKit
import Carbon
import ApplicationServices

final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var refs: [EventHotKeyRef] = []
    fileprivate var handlers: [UInt32: () -> Void] = [:]
    private var installed = false

    /// Meldet alle Kürzel an. Liefert die Aktionen, deren Kürzel schon belegt war.
    @discardableResult
    func register(_ list: [(HotKeyAction, HotKey?, () -> Void)]) -> [HotKeyAction] {
        unregisterAll()
        install()
        var failed: [HotKeyAction] = []
        for (i, (action, hk, handler)) in list.enumerated() {
            guard let hk else { continue }
            let id = EventHotKeyID(signature: OSType(0x4246_4E47), id: UInt32(i + 1))
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(hk.keyCode, hk.mods, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                refs.append(ref)
                handlers[UInt32(i + 1)] = handler
            } else {
                failed.append(action)
            }
        }
        return failed
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        handlers = [:]
    }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hid = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hid)
            let id = hid.id
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// Klick hinein, Kürzel drücken. ⌫ löscht, Esc bricht ab.
final class HotKeyField: NSButton {
    var hotKey: HotKey? { didSet { refresh() } }
    var onChange: ((HotKey?) -> Void)?
    var onRecording: ((Bool) -> Void)?
    private var recording = false { didSet { refresh(); onRecording?(recording) } }

    init(_ k: HotKey?) {
        super.init(frame: .zero)
        bezelStyle = .push
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(start)
        hotKey = k
        widthAnchor.constraint(equalToConstant: 170).isActive = true
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        title = recording ? "Kürzel drücken …" : (hotKey?.display ?? "Kein Kürzel")
    }
    @objc private func start() {
        recording = true
        window?.makeFirstResponder(self)
    }
    override var acceptsFirstResponder: Bool { true }
    override func resignFirstResponder() -> Bool {
        if recording { recording = false }
        return super.resignFirstResponder()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 && mods.isEmpty { recording = false; return }
        if (event.keyCode == 51 || event.keyCode == 117) && mods.isEmpty {
            hotKey = nil
            recording = false
            onChange?(nil)
            return
        }
        let isF = HotKey.functionKeys[event.keyCode] != nil
        // Ohne Modifikator nur F-Tasten zulassen, sonst wäre z. B. "A" überall weg
        guard isF || !mods.subtracting(.shift).isEmpty else { NSSound.beep(); return }
        let k = HotKey(keyCode: UInt32(event.keyCode), mods: HotKey.carbon(mods), key: HotKey.name(for: event))
        hotKey = k
        recording = false
        onChange?(k)
    }

    /// Mittlere und Zusatz-Maustasten (z. B. Daumentasten der MX Master) aufnehmen.
    override func otherMouseDown(with event: NSEvent) {
        guard recording else { return super.otherMouseDown(with: event) }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let k = HotKey.mouse(event.buttonNumber, mods: HotKey.carbon(mods))
        hotKey = k
        recording = false
        onChange?(k)
    }
}

/// Liste von Kürzeln für eine Aktion: jedes Feld einzeln änderbar, "+" fügt eines hinzu.
final class HotKeyList: NSStackView {
    private var keys: [HotKey]
    private let onChange: ([HotKey]) -> Void
    private let onRecording: (Bool) -> Void

    init(_ keys: [HotKey], onRecording: @escaping (Bool) -> Void, onChange: @escaping ([HotKey]) -> Void) {
        self.keys = keys
        self.onChange = onChange
        self.onRecording = onRecording
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 4
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rebuild() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, k) in keys.enumerated() {
            let f = HotKeyField(k)
            f.onRecording = onRecording
            f.onChange = { [weak self] new in
                guard let self else { return }
                if let new { self.keys[i] = new } else { self.keys.remove(at: i) }
                self.commit()
            }
            let minus = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Kürzel entfernen")!, target: nil, action: nil)
            minus.isBordered = false
            minus.toolTip = "Dieses Kürzel entfernen"
            let t = ClosureTarget { [weak self] in self?.keys.remove(at: i); self?.commit() }
            objc_setAssociatedObject(minus, "t", t, .OBJC_ASSOCIATION_RETAIN)
            minus.target = t
            minus.action = #selector(ClosureTarget.fire)
            addArrangedSubview(NSStackView(views: [f, minus]))
        }
        let plus = NSButton(title: keys.isEmpty ? "Kürzel hinzufügen" : "Weiteres Kürzel", target: nil, action: nil)
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        plus.imagePosition = .imageLeading
        plus.bezelStyle = .push
        plus.controlSize = .small
        let t = ClosureTarget { [weak self] in self?.addNew() }
        objc_setAssociatedObject(plus, "t", t, .OBJC_ASSOCIATION_RETAIN)
        plus.target = t
        plus.action = #selector(ClosureTarget.fire)
        addArrangedSubview(plus)
    }

    /// Neues Feld anlegen und sofort aufnehmen lassen.
    private func addNew() {
        let f = HotKeyField(nil)
        f.onRecording = onRecording
        f.onChange = { [weak self] new in
            guard let self, let new else { self?.rebuild(); return }
            self.keys.append(new)
            self.commit()
        }
        insertArrangedSubview(f, at: max(0, arrangedSubviews.count - 1))
        f.performClick(nil)
    }

    private func commit() {
        onChange(keys)
        rebuild()
    }
}

/// Maustasten als globale Auslöser. Braucht die Freigabe unter Bedienungshilfen,
/// damit der Klick abgefangen werden kann (sonst würde z. B. "Zurück" im Browser auch ausgelöst).
final class MouseHotKeys {
    static let shared = MouseHotKeys()
    fileprivate var bindings: [(HotKey, () -> Void)] = []
    fileprivate var swallowedUp: Set<Int64> = []
    var paused = false
    fileprivate var tap: CFMachPort?
    private var waitTimer: Timer?
    private var asked = false

    var needsPermission: Bool { !bindings.isEmpty && !AXIsProcessTrusted() }

    func set(_ b: [(HotKey, () -> Void)]) {
        bindings = b
        if b.isEmpty { return }
        start()
    }

    private func start() {
        guard tap == nil else { return }
        guard AXIsProcessTrusted() else {
            if !asked {
                asked = true
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            // warten, bis die Freigabe erteilt ist
            waitTimer?.invalidate()
            waitTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                if AXIsProcessTrusted() { t.invalidate(); self?.start() }
            }
            return
        }
        let mask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue) | CGEventMask(1 << CGEventType.otherMouseUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, _ in
            let me = MouseHotKeys.shared
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if type == .otherMouseUp {
                if me.swallowedUp.remove(button) != nil { return nil }
                return Unmanaged.passUnretained(event)
            }
            guard !me.paused else { return Unmanaged.passUnretained(event) }
            var mods: NSEvent.ModifierFlags = []
            let f = event.flags
            if f.contains(.maskCommand) { mods.insert(.command) }
            if f.contains(.maskAlternate) { mods.insert(.option) }
            if f.contains(.maskControl) { mods.insert(.control) }
            if f.contains(.maskShift) { mods.insert(.shift) }
            let m = HotKey.carbon(mods)
            if let hit = me.bindings.first(where: { $0.0.mouseButton == Int(button) && $0.0.mods == m }) {
                me.swallowedUp.insert(button)
                let action = hit.1
                DispatchQueue.main.async { action() }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return }
        tap = port
        let src = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }
}
