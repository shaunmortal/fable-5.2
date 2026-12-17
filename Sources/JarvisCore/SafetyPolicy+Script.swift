import Foundation

extension SafetyPolicy {
    /// Apps a script may talk to. A list of what is allowed cannot be bypassed by an app nobody thought of.
    private static let scriptableApps = browsers.union([
        "music", "spotify", "tv", "podcasts", "notes", "reminders", "calendar", "mail", "messages", "finder", "pages",
        "numbers", "keynote", "preview", "textedit", "quicktime player", "photos", "photo booth", "contacts", "vlc",
        "com.apple.music", "com.spotify.client", "com.apple.notes", "com.apple.reminders",
        "com.apple.ical", "com.apple.mail", "com.apple.mobilesms", "com.apple.finder", "com.apple.textedit", "com.apple.photos",
    ])
    /// Ways for a script to run commands, other code or the keyboard, to read and write files, and to ask for passwords.
    private static let forbidden = [
        "do shell", "shell script", "run script", "load script", "store script", "do script", "do javascript", "execute javascript", "in javascript",
        "javascript", "administrator", "use framework", "use script", "current application", "system attribute", "system events", "keystroke", "key code",
        "osascript", "posix file", "eppc", "call method", "open", "launch", "run", "write", "read", "eof", "mount volume", "display dialog", "password", "reading list",
        "machine",
    ]
    private static let consequences: [(words: [String], concern: Concern)] = [
        (["send", "bounce", "new attendee", "rule", "rules"], .sending), (["delete", "deleted status", "empty", "erase", "remove", "trash", "replacing", "saving no"], .deleting),
        (["restart", "shut down", "log out", "logout"], .accounts), (["save", "saving in", "export", "duplicate", "move", "set name"], .filing),
    ]

    public func script(_ source: String) -> Verdict {
        guard let script = AppleScriptText(source) else { return .refuse("The script has a comment, a name in bars or an unfinished string, or is very long. Write it without those.") }
        // The worst of them is looked for in the quoted text, too, in case AppleScript sees a quote where this does not.
        let mayRunCommands = source.lowercased().contains("shell") && AppleScriptText.squeezed(source).contains("do shell")
        if mayRunCommands || Self.forbidden.contains(where: script.says) {
            return .refuse("Scripts may not run commands, other scripts or keystrokes, show dialogs, or touch what is in files. Use the mouse, keyboard or open tool instead.")
        }
        if let stranger = script.applications.first(where: { $0.map { !Self.scriptableApps.contains($0) } ?? true }) {
            return .refuse("Scripts may not control \(stranger ?? "an app that is not named directly"). Use the mouse and keyboard instead.")
        }
        if script.mentionsAddress, script.strings.contains(where: Self.isForbiddenAddress) {
            return .refuse("Scripts may only open web addresses that start with https.")
        }
        let questions = verdicts(on: script).compactMap { if case .confirm(let question) = $0 { question } else { nil } }
        return questions.isEmpty ? .allow : .confirm(questions.joined(separator: "\n"))
    }

    private func verdicts(on script: AppleScriptText) -> [Verdict] {
        let done = Self.consequences.compactMap { words, concern in
            words.first(where: script.says).map { confirm(concern, doing: "run a script that will \($0)") }
        }
        let opensPages = script.mentionsAddress || script.applications.contains { $0.map(Self.browsers.contains) == true }
        let visited = opensPages ? script.strings.compactMap(WebAddress.typed).map { visit($0) } : []
        let overwriting = script.overwritesNote ? [confirm(.deleting, doing: "run a script that will replace what is in a note")] : []
        return done + overwriting + visited + (script.buildsAddress ? [confirm(.carrying, doing: "open an address that a script puts together")] : [])
            + (script.namesHiddenPlace || script.buildsPath ? [confirm(.hidden, doing: "run the script")] : [])
    }

    /// Anything else with a colon after its first word does something on this Mac instead of showing a page: "javascript:", "ssh:", "facetime:".
    private static func isForbiddenAddress(_ text: String) -> Bool {
        // "Note: x" is a title, and "localhost:3000" a page.
        let scheme = WebAddress.inOneLine(text).prefixMatch(of: /[^A-Za-z]*([A-Za-z][A-Za-z0-9+.\-]*):(?!\s|\d+(?:[\/?#]|$))/)?.1.lowercased()
        return isScript(text) || scheme.map { !["http", "https"].contains($0) } ?? false
    }
}
