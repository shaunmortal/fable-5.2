import Foundation

/// Requests that Claude carried out by opening apps or sites the words name, such as "open Instagram". When the same words come
/// again, the Mac opens the same things at once, without asking Claude. Kept in one small file only the user can read.
///
/// A repeat skips Claude's judgement of whether the words were meant for Jarvis, and of what is on the screen. So nothing is kept
/// that could do harm unasked, depends on the screen, or goes somewhere the words did not name.
public struct Habits: Sendable {
    public static let limit = 200
    /// Words that do not change what is meant.
    private static let ignored: Set = ["jarvis", "please", "plz", "zara"]

    private let file: URL

    public init(file: URL) { self.file = file }

    /// The words as they are matched: case, punctuation, "please" and "Jarvis" make no difference.
    static func key(_ words: String) -> String {
        words.lowercased().split { $0.isWhitespace || $0.isPunctuation || $0.isSymbol }.map(String.init)
            .filter { !ignored.contains($0) }.joined(separator: " ")
    }

    /// Nil also when the file is damaged, or holds anything but opening: Jarvis then asks Claude.
    public func recall(_ words: String) -> [ToolUse]? {
        let key = Self.key(words)
        guard !key.isEmpty, let entry = ((try? read()) ?? []).last(where: { $0.key == key }) else { return nil }
        let isOnlyOpening = entry.uses.allSatisfy { use in
            switch try? Action(use) {
            case .open, .wait: true
            default: false
            }
        }
        return isOnlyOpening ? entry.uses : nil
    }

    public func learn(_ habit: Habit) throws {
        let key = Self.key(habit.words)
        guard !key.isEmpty, !habit.uses.isEmpty else { return }
        try write((read().filter { $0.key != key } + [(key, habit.uses)]).suffix(Self.limit))
    }

    public func forget(_ words: String) throws {
        let key = Self.key(words)
        try write(read().filter { $0.key != key })
    }

    public func reset() throws { try write([]) }

    // MARK: - The file

    private typealias Entry = (key: String, uses: [ToolUse])

    /// Throws when the file is damaged, so that it is not written over with less.
    private func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let entries = try JSON.parse(Data(contentsOf: file)).array else { throw CocoaError(.fileReadCorruptFile) }
        return entries.compactMap { entry in
            guard let key = entry["words"]?.string, let uses = entry["uses"]?.array else { return nil }
            let steps = uses.enumerated().compactMap { n, use in
                use["name"]?.string.map { ToolUse(id: "habit\(n)", name: $0, toolset: use["toolset"]?.string, input: use["input"] ?? [:]) }
            }
            return steps.count == uses.count ? (key, steps) : nil
        }
    }

    private func write(_ entries: some Collection<Entry>) throws {
        let json = JSON.array(entries.map { entry in
            ["words": .string(entry.key), "uses": .array(entry.uses.map { use in
                var step: [String: JSON] = ["name": .string(use.name), "input": use.input]
                if let toolset = use.toolset { step["toolset"] = .string(toolset) }
                return .object(step)
            })]
        })
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try json.encoded().write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// What one request did, while it could still be kept as a habit.
public struct Habit: Sendable, Equatable {
    /// Words that point at something on the screen or in the past: "open it", "isko kholo", "the next one".
    private static let pointing: Set = [
        "it", "this", "that", "these", "those", "here", "there", "next", "previous", "last", "again", "same", "one", "them",
        "isko", "ise", "isse", "iska", "iski", "usko", "use", "usse", "uska", "uski", "ye", "yeh", "yah", "wo", "woh", "vo", "vah",
        "yaha", "yahan", "waha", "wahan", "agla", "agle", "agli", "pichla", "pichle", "phir", "dobara", "wahi", "yahi",
    ]
    /// Parts of an address that name nothing.
    private static let plain: Set = ["www", "com", "org", "net", "in", "co", "io", "app", "m", "http", "https", "html", "htm"]
    /// Spoken words that ask for opening and name nothing: "open" must not match open.example.com.
    private static let asking: Set = ["open", "kholo", "khol", "kholna", "launch", "start", "chalao", "chala", "show", "dikhao", "the", "app", "site", "website"]
    private static let longestWait = 3.0  // seconds

    public let words: String
    public private(set) var uses: [ToolUse] = []
    /// Waits since the last step: kept only if something is opened after them, since a wait at the end only gave the page time
    /// before Claude looked at it.
    private var waits: [ToolUse] = []
    private var opened: Set<String> = []
    private let spoken: Set<String>

    /// Nil when the words point at something, because the same words can then mean something else next time.
    public init?(words: String) {
        let spoken = Set(Habits.key(words).split(separator: " ").map(String.init))
        guard !spoken.isEmpty, spoken.isDisjoint(with: Self.pointing) else { return nil }
        self.words = words
        self.spoken = spoken
    }

    /// Adds a step that was carried out. Returns false when the request can no longer be kept.
    public mutating func record(_ action: Action, _ use: ToolUse) -> Bool {
        switch action {
        case .task: return true
        // A look before anything was done means the screen decided what to do; afterwards it only checks the result.
        case .screenshot, .cursorPosition: return !uses.isEmpty
        case .wait(let seconds) where seconds <= Self.longestWait:
            waits.append(use)
            return true
        // Opening the same thing again means the first try did not look right.
        case .open(let request) where SafetyPolicy().open(request) == .allow && names(request) && !opened.contains(request.target):
            opened.insert(request.target)
            uses += waits + [use]
            waits = []
            return true
        default: return false
        }
    }

    /// Whether the words name what was opened, so that text on the screen cannot make the same words lead somewhere else.
    private func names(_ request: OpenRequest) -> Bool {
        let target = URL(string: request.target).flatMap(\.host) ?? request.target
        let names = [target, request.app ?? ""].flatMap { $0.lowercased().split { !$0.isLetter && !$0.isNumber } }.map(String.init)
        let said = spoken.subtracting(Self.asking).filter { $0.count >= 3 }
        // Either way round, so "gmail" names mail.google.com.
        return names.contains { name in
            name.count >= 3 && !Self.plain.contains(name) && said.contains { $0.contains(name) || name.contains($0) }
        }
    }
}
