// Globale Tastenkürzel über Carbon (funktioniert ohne Bedienungshilfen-Freigabe) und ein Aufnahme-Feld dafür.
import AppKit
import Carbon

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
}
