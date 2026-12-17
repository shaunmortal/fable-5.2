import AppKit
import JarvisCore
import JarvisMac

/// What the user chose in Settings. Views bind to the same keys with `@AppStorage`.
enum Preferences {
    enum Key {
        static let shortcut = "shortcut", instructions = "instructions", modelSpeed = "modelSpeed"
        static let keepFocus = "keepFocus", language = "language", hideFromSharing = "hideFromSharing"
    }

    /// Whether the keyboard stays with Jarvis's text field while Jarvis works in other apps.
    enum KeepFocus: String, CaseIterable { case automatic, always, never }

    private static func choice<Choice: RawRepresentable>(_ key: String, _ standard: Choice) -> Choice where Choice.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap { Choice(rawValue: $0) } ?? standard
    }

    static var shortcut: Shortcut { choice(Key.shortcut, .controlSpace) }
    /// Haiku answered first in the live test: Play was pressed 1.85-1.94 s after the voice stopped, in two requests instead of four,
    /// against 1.95-2.31 s for Opus in fast mode, at about a hundredth of the price.
    static var brain: Brain { choice(Key.modelSpeed, Brain.light) }
    static var keepFocus: KeepFocus { choice(Key.keepFocus, .automatic) }
    /// Whether others see Jarvis: on by default, every window of Jarvis stays out of screen sharing, recordings and screenshots.
    static var hidesFromSharing: Bool { UserDefaults.standard.object(forKey: Key.hideFromSharing) as? Bool ?? true }
    static var sharing: NSWindow.SharingType { hidesFromSharing ? .none : .readOnly }
    static var instructions: String { UserDefaults.standard.string(forKey: Key.instructions) ?? "" }
    static var language: SpokenLanguage {
        let id = UserDefaults.standard.string(forKey: Key.language)
        return SpokenLanguage.all.first { $0.id == id } ?? .standard
    }

    /// One small file in Application Support, readable only by the user.
    static let memoryFile = URL.applicationSupportDirectory.appending(path: "Jarvis/memory.json")
    /// Requests Jarvis learnt to do without Claude.
    static let habitsFile = URL.applicationSupportDirectory.appending(path: "Jarvis/habits.json")
}
