import AppKit
import Carbon.HIToolbox
import CoreAudio
import JarvisCore

/// Presses real keys and mouse buttons.
public struct Input: Sendable {
    /// Where keys go. `.app` reaches an app in the background without taking the keyboard away from the user.
    /// macOS does not deliver mouse events that way, so those always go to the screen.
    public enum Route: Sendable, Equatable { case screen, app(pid_t) }

    private static let clickGap: Duration = .milliseconds(12)
    private static let keyGap: Duration = .milliseconds(6)
    private static let dragSteps = 24
    private static let charactersPerEvent = 16

    private let route: Route

    public init(route: Route = .screen) { self.route = route }

    /// Our own event source, so keys the user is holding down do not mix with ours.
    private func source() -> CGEventSource? {
        let source = CGEventSource(stateID: .privateState)
        source?.localEventsSuppressionInterval = 0  // the user's own mouse keeps working during and after our events
        return source
    }

    private func post(_ event: CGEvent) {
        switch route {
        case .screen: event.post(tap: .cghidEventTap)
        case .app(let pid): event.postToPid(pid)
        }
    }

    // MARK: - Mouse

    public static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func mouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left, count: Int = 1, flags: CGEventFlags = []) throws {
        guard let event = CGEvent(mouseEventSource: source(), mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            throw HandsError("macOS refused the mouse event.")
        }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    private static func types(_ button: Click.Button) -> (CGMouseButton, down: CGEventType, up: CGEventType) {
        switch button {
        case .left: (.left, .leftMouseDown, .leftMouseUp)
        case .right: (.right, .rightMouseDown, .rightMouseUp)
        case .middle: (.center, .otherMouseDown, .otherMouseUp)
        }
    }

    /// Clicks and then puts the user's pointer back where it was.
    public func click(_ click: Click, at point: CGPoint) async throws {
        try await returningPointer(holding: click.holding) {
            let (button, down, up) = Self.types(click.button)
            try mouse(.mouseMoved, at: point)
            try await Task.sleep(for: Self.clickGap)
            for count in 1...click.count {
                try mouse(down, at: point, button: button, count: count, flags: click.holding)
                try? await Task.sleep(for: Self.clickGap)  // always let go again, even when interrupted
                try mouse(up, at: point, button: button, count: count, flags: click.holding)
                try await Task.sleep(for: Self.clickGap)
            }
        }
    }

    public func drag(from start: CGPoint, to end: CGPoint, holding flags: CGEventFlags) async throws {
        try await returningPointer(holding: flags) {
            try mouse(.mouseMoved, at: start)
            try await Task.sleep(for: Self.clickGap)
            var last = start
            try mouse(.leftMouseDown, at: start, flags: flags)
            defer { try? mouse(.leftMouseUp, at: last, flags: flags) }  // always let go again, even when interrupted
            for step in 1...Self.dragSteps where !Task.isCancelled {
                let part = Double(step) / Double(Self.dragSteps)
                last = CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
                try mouse(.leftMouseDragged, at: last, flags: flags)
                try? await Task.sleep(for: Self.clickGap)
            }
            try Task.checkCancellation()
        }
    }

    public func move(to point: CGPoint) throws { try mouse(.mouseMoved, at: point) }
    public func press(at point: CGPoint) throws { try mouse(.leftMouseDown, at: point) }
    public func release(at point: CGPoint) throws { try mouse(.leftMouseUp, at: point) }

    public func scroll(_ scroll: Scroll, at point: CGPoint) async throws {
        try await returningPointer(holding: scroll.holding) {
            let notch = 40  // points
            let (x, y) = switch scroll.direction {
            case .up: (0, notch)
            case .down: (0, -notch)
            case .left: (notch, 0)
            case .right: (-notch, 0)
            }
            try mouse(.mouseMoved, at: point)
            for _ in 0..<scroll.amount {
                guard let event = CGEvent(scrollWheelEvent2Source: source(), units: .pixel, wheelCount: 2, wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)
                else { throw HandsError("macOS refused the scroll event.") }
                event.location = point
                event.flags = scroll.holding
                event.post(tap: .cghidEventTap)
                try await Task.sleep(for: Self.keyGap)
            }
        }
    }

    private func returningPointer(holding flags: CGEventFlags, _ work: () async throws -> Void) async throws {
        let home = Self.pointer
        defer {
            CGWarpMouseCursorPosition(home)
            letGo(of: flags)
        }
        try await work()
    }

    // MARK: - Keyboard

    /// Tells macOS that the modifier keys are up again, as real ones do. Otherwise it takes the user's next click for, say, a Command-click.
    private func letGo(of flags: CGEventFlags) {
        let command: CGKeyCode = 55  // any modifier key will do, because the event says what is still held: nothing
        guard !flags.isEmpty, let event = CGEvent(keyboardEventSource: source(), virtualKey: command, keyDown: false) else { return }
        event.flags = []
        event.post(tap: .cghidEventTap)
    }

    public func key(_ combo: KeyCombo, times: Int = 1) async throws {
        for _ in 0..<times {
            try keyEvent(combo, down: true)
            try? await Task.sleep(for: Self.keyGap)
            try keyEvent(combo, down: false)
            try await Task.sleep(for: Self.keyGap)
        }
    }

    public func hold(_ combo: KeyCombo, for duration: Duration) async throws {
        try keyEvent(combo, down: true)
        try? await Task.sleep(for: duration)
        try keyEvent(combo, down: false)
        try Task.checkCancellation()
    }

    private func keyEvent(_ combo: KeyCombo, down: Bool) throws {
        guard let event = CGEvent(keyboardEventSource: source(), virtualKey: combo.code, keyDown: down) else { throw HandsError("macOS refused the key.") }
        event.flags = combo.flags
        post(event)
        if !down, route == .screen { letGo(of: combo.flags) }  // keys for one app only do not reach the rest of the Mac
    }

    /// Types text as it is, in any script, whatever the keyboard layout. Line breaks and tabs are keys of their own.
    public func type(_ text: Substring) async throws {
        var rest = text
        while !rest.isEmpty {
            // Whole characters only: half an emoji is not a character.
            var units: [UniChar] = []
            while let next = rest.first, units.isEmpty || units.count + next.utf16.count <= Self.charactersPerEvent {
                units += next.utf16
                rest.removeFirst()
            }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source(), virtualKey: 0, keyDown: down) else { throw HandsError("macOS refused the text.") }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event)
            }
            try await Task.sleep(for: Self.keyGap)
        }
    }

    /// True while some app is asking for a password; keys typed now could end up in it.
    public static var isPasswordEntryActive: Bool { IsSecureEventInputEnabled() }

    // MARK: - Media keys

    @MainActor public static func media(_ key: QuickCommand.MediaKey) throws {
        switch key {
        case .louder: press(NX_KEYTYPE_SOUND_UP)
        case .quieter: press(NX_KEYTYPE_SOUND_DOWN)
        case .playPause: press(NX_KEYTYPE_PLAY)
        case .mute: try setMuted(true)
        case .unmute: try setMuted(false)
        }
    }

    /// The mute key only switches back and forth, so this goes to the sound output itself.
    private static func setMuted(_ isMuted: Bool) throws {
        var value: UInt32 = isMuted ? 1 : 0
        var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        let output = AudioObjectID.standard(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectSetPropertyData(output, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr else {
            throw HandsError("This sound output cannot be muted.")
        }
    }

    @MainActor private static func press(_ code: Int32) {
        for state in [0xA, 0xB] {  // down, up
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state) << 8), timestamp: 0, windowNumber: 0,
                               context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS), data1: Int(code) << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
