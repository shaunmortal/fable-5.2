import AppKit
import JarvisCore
import JarvisMac

/// What the user chose in Settings. Views bind to the same keys with `@AppStorage`.
enum Preferences {
    enum Key {
        static let shortcut = "shortcut", instructions = "instructions", modelSpeed = "modelSpeed"
        static let keepFocus = "keepFocus", language = "language", hideFromSharing = "hideFromSharing", askFirst = "askFirst"
    }

    /// Whether the keyboard stays with Jarvis's text field while Jarvis works in other apps.
    enum KeepFocus: String, CaseIterable { case automatic, always, never }

    private static func choice<Choice: RawRepresentable>(_ key: String, _ standard: Choice) -> Choice where Choice.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap { Choice(rawValue: $0) } ?? standard
    }

    static var shortcut: Shortcut { choice(Key.shortcut, .controlSpace) }
    /// Cerebras started the right action after 0.5-0.8 s in scripts/live/express.sh, where Haiku had needed 1.2-1.6 s in bench.py.
    /// Without a Cerebras key this is the same as Haiku.
    static var brain: Brain { choice(Key.modelSpeed, Brain.instant) }
    static var keepFocus: KeepFocus { choice(Key.keepFocus, .automatic) }
    /// Whether others see Jarvis: on by default, every window of Jarvis stays out of screen sharing, recordings and screenshots.
    static var hidesFromSharing: Bool { UserDefaults.standard.object(forKey: Key.hideFromSharing) as? Bool ?? true }
    static var sharing: NSWindow.SharingType { hidesFromSharing ? .none : .readOnly }
    /// Whether Jarvis asks with a click before it sends, posts, deletes, pays or runs a command. On unless the user turned it off.
    static var asksFirst: Bool { UserDefaults.standard.object(forKey: Key.askFirst) as? Bool ?? true }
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
