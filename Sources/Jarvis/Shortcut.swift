import AppKit
import Carbon.HIToolbox

/// The key combinations that can open Jarvis.
enum Shortcut: String, CaseIterable {
    case controlSpace, optionSpace, commandShiftSpace, controlOptionSpace, controlJ

    var name: String {
        switch self {
        case .controlSpace: "^Space"
        case .optionSpace: "⌥Space"
        case .commandShiftSpace: "⇧⌘Space"
        case .controlOptionSpace: "^⌥Space"
        case .controlJ: "^J"
        }
    }

    fileprivate var keyCode: Int { self == .controlJ ? kVK_ANSI_J : kVK_Space }

    fileprivate var modifiers: Int {
        switch self {
        case .controlSpace, .controlJ: controlKey
        case .optionSpace: optionKey
        case .commandShiftSpace: cmdKey | shiftKey
        case .controlOptionSpace: controlKey | optionKey
        }
    }

    /// True when macOS itself uses this combination, for example to switch the keyboard language.
    fileprivate var belongsToSystem: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            key[kHISymbolicHotKeyEnabled] as? Bool == true && key[kHISymbolicHotKeyCode] as? Int == keyCode
                && key[kHISymbolicHotKeyModifiers] as? Int == modifiers
        }
    }
}

/// Listens for the shortcut in every app.
final class Hotkey {
    private static let signature: OSType = 0x4A52_5653  // "JRVS"

    private let action: () -> Void
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?

    init(action: @escaping () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            MainActor.assumeIsolated { Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue().action() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Replaces the shortcut. Returns false when something else already uses it.
    func use(_ shortcut: Shortcut) -> Bool {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        guard !shortcut.belongsToSystem else { return false }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        return RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers), id, GetApplicationEventTarget(), 0, &registration) == noErr
    }
}
