import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Hashable, Sendable {
    let code: UInt32
    let modifiers: UInt32

    static let suggested = Shortcut(code: 49, modifiers: UInt32(optionKey | shiftKey))
    static let space = Shortcut(code: 49, modifiers: UInt32(optionKey))
    static let alternate = Shortcut(code: 49, modifiers: UInt32(controlKey | optionKey))
    static let names: [UInt32: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V", 11:"B", 12:"Q", 13:"W", 14:"E",
        15:"R", 16:"Y", 17:"T", 18:"1", 19:"2", 20:"3", 21:"4", 22:"6", 23:"5", 25:"9", 26:"7", 28:"8", 29:"0",
        31:"O", 32:"U", 34:"I", 35:"P", 37:"L", 38:"J", 40:"K", 45:"N", 46:"M", 49:"空格",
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
              modifiers & ~(cmdKey | controlKey | optionKey | shiftKey) == 0 else { return "请用 ⌃、⌥ 或 ⌘ 搭配字母、数字或空格。" }
        if code == 49 && modifiers == controlKey {
            return "请避开输入法切换键。"
        }
        if modifiers == cmdKey && code != 49 || modifiers == optionKey && Int(name) != nil ||
            modifiers == shiftKey | cmdKey && ["3", "4", "5", "6", "Z", "Q"].contains(name) {
            return "请避开常用编辑、编号或系统操作键。"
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

enum HotTarget: Hashable { case launcher, item(String) }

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
    private var entries: [HotTarget: Registration] = [:]
    private var held = Set<UInt32>()
    var onPress: ((HotTarget) -> Void)?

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
                return "该组合与系统快捷键冲突。请换键或在系统设置 › 键盘 › 键盘快捷键中检查。"
            }
            guard handler != nil, !entries.values.contains(where: { $0.key == key }),
                  staged[target] == nil, !staged.values.contains(where: { $0.key == key }) else { return "该组合已绑定其他入口或当前不可用。" }
            serial &+= 1
            var handle: EventHotKeyRef?
            let status = RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: Self.signature, id: serial),
                                             GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &handle)
            guard status == noErr, let handle else {
                return key.display == "⌘空格" ? "组合不可用。请检查系统设置 › 键盘 › 键盘快捷键 › 聚焦。" : "组合不可用，请换一个。原入口保持不变。"
            }
            staged[target] = Registration(key: key, id: serial, handle: handle)
        }
        guard commit() else { return "未能保存，已保留原快捷键。" }
        for (target, value) in changes where active(target) != value {
            let previous = entries[target]
            entries[target] = staged.removeValue(forKey: target)
            if let previous { held.remove(previous.id); UnregisterEventHotKey(previous.handle) }
        }
        return nil
    }

    func stop() {
        for registration in entries.values { UnregisterEventHotKey(registration.handle) }
        entries.removeAll()
        held.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
