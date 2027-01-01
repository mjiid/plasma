import Carbon.HIToolbox

/// The global shortcut that opens the popup (Carbon's hot keys: no Accessibility needed).
@MainActor
final class HotKey {
    private static let signature: OSType = 0x506C_736D  // 'Plsm'
    private static var handler: (() -> Void)?

    private let register: (Shortcut) -> Bool
    private(set) var shortcut: Shortcut?

    init(register: @escaping (Shortcut) -> Bool) { self.register = register }

    convenience init(onPress: @escaping () -> Void) {
        var ref: EventHotKeyRef?
        self.init(register: { s in
            var new: EventHotKeyRef?
            let id = EventHotKeyID(signature: HotKey.signature, id: 1)
            guard RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &new) == noErr else { return false }
            if let ref { UnregisterEventHotKey(ref) }
            ref = new
            return true
        })
        HotKey.handler = onPress
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard id.signature == HotKey.signature else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotKey.handler?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Registers `preferred`, else ⇧⌘V for this session only: the preference is left for next time.
    func start(preferred: Shortcut?) {
        if let preferred, preferred != .standard, register(preferred) { shortcut = preferred }
        else { shortcut = register(.standard) ? .standard : nil }
    }

    /// Swaps the shortcut; keeps the old one if another app has the new one.
    func set(_ s: Shortcut) -> Bool {
        guard s == shortcut || register(s) else { return false }
        shortcut = s
        return true
    }
}
