import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Hashable, Sendable {
    let code: UInt32
    let modifiers: UInt32

    static let capture = Shortcut(code: 1, modifiers: UInt32(controlKey | shiftKey))
    static let suggested = Shortcut(code: 49, modifiers: UInt32(optionKey | shiftKey))
    static let clipboard = Shortcut(code: 9, modifiers: UInt32(optionKey))
    static let space = Shortcut(code: 49, modifiers: UInt32(optionKey))
    static let alternate = Shortcut(code: 49, modifiers: UInt32(controlKey | optionKey))
    static let commandGrave = Shortcut(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(cmdKey))
    static let names: [UInt32: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V", 11:"B", 12:"Q", 13:"W", 14:"E",
        15:"R", 16:"Y", 17:"T", 18:"1", 19:"2", 20:"3", 21:"4", 22:"6", 23:"5", 25:"9", 26:"7", 28:"8", 29:"0",
        31:"O", 32:"U", 34:"I", 35:"P", 37:"L", 38:"J", 40:"K", 45:"N", 46:"M", 49: L.text("shortcuts.space"),
        UInt32(kVK_ANSI_Grave): "`",
    ]

    init(code: UInt32, modifiers: UInt32) {
        self.code = code
        self.modifiers = modifiers
    }

    init(event: NSEvent) {
        var bits = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { bits |= cmdKey }
        if flags.contains(.option) { bits |= optionKey }
        if flags.contains(.control) { bits |= controlKey }
        if flags.contains(.shift) { bits |= shiftKey }
        self.init(code: UInt32(event.keyCode), modifiers: UInt32(bits))
    }

    var display: String {
        var label = ""
        if modifiers & UInt32(controlKey) != 0 { label += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { label += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { label += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { label += "⌘" }
        return label + (Self.names[code] ?? "?")
    }

    var problem: String? {
        let modifiers = Int(modifiers)
        guard let name = Self.names[code], modifiers & (cmdKey | controlKey | optionKey) != 0,
              modifiers & ~(cmdKey | controlKey | optionKey | shiftKey) == 0 else { return L.text("shortcuts.useOrWithALetter") }
        if code == 49 && modifiers == controlKey {
            return L.text("shortcuts.avoidTheInputSourceShortcut")
        }
        if modifiers == cmdKey && code != kVK_Space && self != .commandGrave ||
            modifiers == optionKey && Int(name) != nil ||
            modifiers == shiftKey | cmdKey && ["3", "4", "5", "6", "Z", "Q"].contains(name) {
            return L.text("shortcuts.avoidCommonEditingNumberingAnd")
        }
        return nil
    }

    func matchesSystemShortcut() -> Bool {
        var values: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&values) == noErr, let symbols = values?.takeRetainedValue() as? [[String: Any]] else { return false }
        return symbols.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
                ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == code &&
                ($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == modifiers
        }
    }
}

enum HotTarget: Hashable {
    case launcher, clipboard, capture, language(LanguageCommand), item(String)

    var takesScreenshot: Bool {
        self == .capture || self == .language(.scan) || self == .language(.jtfy)
    }
}

@MainActor
final class HotKeys {
    private final class Registration {
        let key: Shortcut
        let id: UInt32
        let handle: EventHotKeyRef
        init(key: Shortcut, id: UInt32, handle: EventHotKeyRef) {
            self.key = key
            self.id = id
            self.handle = handle
        }
    }
    static let signature: OSType = 0x50494D54 // PIMT
    private var serial: UInt32 = 0
    private var handler: EventHandlerRef?
    private var menuTimer: Timer?
    private var entries: [HotTarget: Registration] = [:]
    private var held = Set<UInt32>()
    var onPress: ((HotTarget) -> Void)?
    var diagnostics: DiagnosticLog?

    init() {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let pointer, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKeys>.fromOpaque(pointer).takeUnretainedValue()
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let id = key.id
            let signature = key.signature
            return MainActor.assumeIsolated {
                guard signature == HotKeys.signature else { return OSStatus(eventNotHandledErr) }
                return owner.receive(id: id, down: down)
            }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // AppKit defers Carbon delivery while NSMenu tracks the pointer. Only drain
    // this app's registered screenshot press/release, leaving all other events
    // queued for normal dispatch. No keyboard monitoring permission is needed.
    func trackStatusMenu(_ open: Bool) {
        menuTimer?.invalidate(); menuTimer = nil
        guard open, entries[.capture] != nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.receiveMenuShortcut() }
        }
        menuTimer = timer
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    private func receiveMenuShortcut() {
        guard let registration = entries[.capture] else { return }
        var expected = EventHotKeyID(signature: Self.signature, id: registration.id)
        let queue = GetMainEventQueue()
        while let event = FindSpecificEventInQueue(queue, { event, context in
            guard let event, let context, GetEventClass(event) == UInt32(kEventClassKeyboard),
                  GetEventKind(event) == UInt32(kEventHotKeyPressed) || GetEventKind(event) == UInt32(kEventHotKeyReleased)
            else { return false }
            let expected = context.load(as: EventHotKeyID.self)
            var actual = EventHotKeyID()
            let status = GetEventParameter(event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &actual)
            return DarwinBoolean(status == noErr && actual.signature == expected.signature && actual.id == expected.id)
        }, &expected) {
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            guard RemoveEventFromQueue(queue, event) == noErr else { break }
            _ = receive(id: registration.id, down: down)
        }
    }

    private func receive(id: UInt32, down: Bool) -> OSStatus {
        guard let target = entries.first(where: { $0.value.id == id })?.key else { return OSStatus(eventNotHandledErr) }
        if down {
            if held.insert(id).inserted { onPress?(target) }
        } else { held.remove(id) }
        return noErr
    }

    func active(_ target: HotTarget) -> Shortcut? {
        guard let registered = entries[target] else { return nil }
        return registered.key
    }
    var targets: Set<HotTarget> { Set(entries.keys) }

    // Keep the stored choice when disabled. A binding created in the meantime wins.
    func applyCaptureShortcut(_ preferences: Preferences) {
        guard preferences.enabled(.capture), let key = preferences.captureKey,
              !preferences.bindings.contains(where: { $0.shortcut == key }) else {
            _ = replace(.capture, with: nil)
            return
        }
        _ = replace(.capture, with: key)
    }

    // A new registration and the settings write must both succeed before the old key is released.
    func replace(_ target: HotTarget, with key: Shortcut?, commit: () -> Bool = { true }) -> String? {
        replace([(target, key)], commit: commit)
    }

    // Register the whole selection before saving. If any registration or the
    // settings write fails, release only the candidates, keeping old keys live.
    func replace(_ changes: [(HotTarget, Shortcut?)], commit: () -> Bool) -> String? {
        var staged: [HotTarget: Registration] = [:]
        defer { for candidate in staged.values { UnregisterEventHotKey(candidate.handle) } }
        for (target, value) in changes {
            guard let key = value, active(target) != key else { continue }
            if let reason = key.problem { return reason }
            if key.matchesSystemShortcut() {
                diagnostics?.record(.shortcutConflict)
                if key == .commandGrave {
                    return L.text("shortcuts.isInUseCheckThe")
                }
                return L.text("shortcuts.systemShortcutConflictChooseAnother")
            }
            guard handler != nil, !entries.values.contains(where: { $0.key == key }),
                  staged[target] == nil, !staged.values.contains(where: { $0.key == key }) else { return L.text("shortcuts.alreadyAssignedOrUnavailable") }
            serial &+= 1
            var handle: EventHotKeyRef?
            let status = RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: Self.signature, id: serial),
                                             GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &handle)
            guard status == noErr, let handle else {
                diagnostics?.record(.shortcutRegistrationFailed, code: Int(status))
                return key == Shortcut(code: 49, modifiers: UInt32(cmdKey)) ? L.text("shortcuts.shortcutUnavailableCheckSystemSettings") : L.text("shortcuts.unavailableChooseAnotherShortcutYour")
            }
            staged[target] = Registration(key: key, id: serial, handle: handle)
        }
        guard commit() else { return L.text("shortcuts.canTSaveOriginalShortcut") }
        for (target, value) in changes where active(target) != value {
            let previous = entries[target]
            entries[target] = staged.removeValue(forKey: target)
            if let previous { held.remove(previous.id); UnregisterEventHotKey(previous.handle) }
        }
        return nil
    }

    func stop() {
        trackStatusMenu(false)
        for registration in entries.values { UnregisterEventHotKey(registration.handle) }
        entries.removeAll()
        held.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
