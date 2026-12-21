import Carbon.HIToolbox

/// Global shortcuts through Carbon's RegisterEventHotKey, which (unlike NSEvent global monitors) needs no
/// Accessibility permission. All bindings use ⌃⌥⌘ so they stay clear of the brightness keys that
/// MonitorControl and macOS already use.
@MainActor
final class HotKeys {
    static let shared = HotKeys()

    enum Key {
        case up, down

        var code: UInt32 {
            switch self {
            case .up: UInt32(kVK_UpArrow)
            case .down: UInt32(kVK_DownArrow)
            }
        }

        var symbol: String {
            switch self {
            case .up: "↑"
            case .down: "↓"
            }
        }
    }

    struct Binding {
        let key: Key
        let action: @MainActor () -> Void
    }

    static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    static let modifierSymbols = "⌃⌥⌘"
    private static let signature: OSType = 0x4F45_4343   // 'OECC'

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var handler: EventHandlerRef?

    /// Registers the bindings. Returns a message when one couldn't be registered (usually: another app owns it).
    func register(_ bindings: [Binding]) -> String? {
        installHandlerIfNeeded()
        var taken: [String] = []
        for (index, binding) in bindings.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(binding.key.code, Self.modifiers, EventHotKeyID(signature: Self.signature, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[id] = binding.action
            } else {
                taken.append(Self.modifierSymbols + binding.key.symbol)
            }
        }
        return taken.isEmpty ? nil : "\(taken.joined(separator: ", ")) is already used by another app."
    }

    func unregisterAll() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        actions.removeAll()
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, &handler)
    }
}

/// Carbon delivers hot-key events on the main thread.
private func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let id = hotKeyID.id
    MainActor.assumeIsolated { HotKeys.shared.fire(id) }
    return noErr
}
