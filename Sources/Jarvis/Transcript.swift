import Foundation

/// What was said and answered, for the home window. Kept only until Jarvis quits.
struct Transcript {
    enum Speaker { case user, jarvis }

    struct Line: Identifiable {
        let id = UUID()
        let speaker: Speaker
        let text: String
    }

    struct Chat: Identifiable {
        let id = UUID()
        var lines: [Line] = []
        var title: String { lines.first { $0.speaker == .user }?.text ?? "New chat" }
    }

    private static let mostChats = 30

    /// The newest comes first; that is where new lines go.
    private(set) var chats = [Chat()]

    mutating func add(_ text: String, by speaker: Speaker) {
        guard !text.isEmpty else { return }
        chats[0].lines.append(Line(speaker: speaker, text: text))
    }

    /// Takes back the last thing heard, because it was not meant for Jarvis.
    mutating func forgetLastRequest() {
        guard let index = chats[0].lines.lastIndex(where: { $0.speaker == .user }) else { return }
        chats[0].lines.remove(at: index)
    }

    mutating func startNew() {
        guard !chats[0].lines.isEmpty else { return }
        chats = [Chat()] + chats.prefix(Self.mostChats)
    }
}
