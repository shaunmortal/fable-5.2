import Foundation

/// Facts about the user that outlive a conversation, kept in one small file only they can read.
public struct Memory: Sendable {
    public static let limit = 100
    private static let longestFact = 300

    private let file: URL

    public init(file: URL) { self.file = file }

    /// Empty also when the file is damaged: Jarvis then works without them.
    public var facts: [String] { (try? read()) ?? [] }

    private func read() throws -> [String] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }  // nothing to remember yet
        guard let facts = try JSON.parse(Data(contentsOf: file)).array else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file.path]) }
        return facts.compactMap(\.string)
    }

    /// A fact the way it is kept. It becomes part of the prompt, where angle brackets mark the sections, so it has none, not even wide ones.
    static func line(_ fact: String) -> String {
        let plain = SpokenWords.visible(fact.precomposedStringWithCompatibilityMapping).split(whereSeparator: \.isNewline).joined(separator: " ")
        // Counted in scalars, because a single character can be made of any number of them.
        return String(String.UnicodeScalarView(plain.unicodeScalars.filter { $0 != "<" && $0 != ">" }.prefix(longestFact))).trimmingCharacters(in: .whitespaces)
    }

    public func remember(_ fact: String) throws {
        let line = Self.line(fact)
        guard !line.isEmpty else { return }
        try write((read().filter { $0 != line } + [line]).suffix(Self.limit))
    }

    public func reset() throws { try write([]) }

    private func write(_ facts: [String]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSON.array(facts.map(JSON.string)).encoded().write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
