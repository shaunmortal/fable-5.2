import Foundation
import JarvisCore
import Security

/// Finds the user's Claude sign-in: the key typed into Settings, then ANTHROPIC_API_KEY, also in a .env file beside the app, then `ant auth login`.
public actor Credentials {
    private static let service = "Jarvis", account = "anthropic-api-key"
    private static let antLocations = ["/opt/homebrew/bin/ant", "/usr/local/bin/ant", NSHomeDirectory() + "/go/bin/ant"]
    private static let tokenLifetime: Duration = .seconds(300), retryInterval: Duration = .seconds(5)

    /// The last answer, also when there was none: looking again may start a program.
    private var known: (answer: Result<Credential, any Error>, until: ContinuousClock.Instant)?

    public init() {}

    /// - Parameter wasRejected: true when the service did not accept the last answer, for example because a token has expired.
    public func current(wasRejected: Bool = false) async throws -> Credential {
        if !wasRejected, let known, ContinuousClock.now < known.until { return try known.answer.get() }
        do {
            let found = try await find()
            known = (.success(found), .now + Self.tokenLifetime)
            return found
        } catch {
            if !Task.isCancelled { known = (.failure(error), .now + Self.retryInterval) }
            throw error
        }
    }

    private func find() async throws -> Credential {
        if let key = try Self.savedKey() { return .apiKey(key) }
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"], !key.isEmpty { return .apiKey(key) }
        if let text = try? String(contentsOf: Self.envFile, encoding: .utf8), let key = try Self.key(inEnvFile: text) { return .apiKey(key) }
        if let token = try await Self.antToken() { return .token(token) }
        throw HandsError("Jarvis is not signed in to Claude yet. Run \"ant auth login\" in Terminal, or add an API key in Settings.")
    }

    // MARK: - Keychain

    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account] }

    static func savedKey() throws -> String? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw HandsError("The Keychain did not hand over the API key (\(status)).") }
        return String(decoding: data, as: UTF8.self)
    }

    public static var hasSavedKey: Bool { (try? savedKey()) != nil }

    private static func isKey(_ text: String) -> Bool { text.wholeMatch(of: /sk-ant-[A-Za-z0-9_\-]{20,}/) != nil }

    public func save(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isKey(key) else { throw HandsError("This is not a Claude API key. Keys start with sk-ant-.") }
        try remove()
        let item = Self.query.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw HandsError("The Keychain did not save the key (\(status)).") }
    }

    public func remove() throws {
        let status = SecItemDelete(Self.query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HandsError("The Keychain did not remove the key (\(status)).") }
        known = nil
    }

    // MARK: - .env

    private static var envFile: URL { Bundle.main.bundleURL.deletingLastPathComponent().appending(path: ".env") }

    static func value(of name: String, inEnvFile text: String) -> String? {
        let line = /^[ \t]*(?:export[ \t]+)?([A-Z_]+)[ \t]*=[ \t]*["']?([^\s"'#]+)/.anchorsMatchLineEndings()
        return text.matches(of: line).first { $0.1 == name }.map { String($0.2) }
    }

    /// The key for Cerebras, from CEREBRAS_API_KEY or the .env file. Nil when there is none, and then Claude answers everything.
    public static func cerebrasKey() -> String? {
        let name = "CEREBRAS_API_KEY"
        let key = ProcessInfo.processInfo.environment[name] ?? (try? String(contentsOf: envFile, encoding: .utf8)).flatMap { value(of: name, inEnvFile: $0) }
        return key.flatMap { $0.wholeMatch(of: /csk-[A-Za-z0-9_\-]{20,}/) == nil ? nil : $0 }
    }

    /// Nil when the file names no key. A wrong one is an error: falling back would quietly bill another account than the one meant.
    static func key(inEnvFile text: String) throws -> String? {
        guard let key = value(of: "ANTHROPIC_API_KEY", inEnvFile: text) else { return nil }
        guard isKey(key) else { throw HandsError("The ANTHROPIC_API_KEY in the .env file is not a Claude API key. Keys start with sk-ant-.") }
        return key
    }

    // MARK: - ant

    /// Asks Anthropic's command line tool for a short-lived token. Apache Ant has the same name but does not know this command.
    private static func antToken() async throws -> String? {
        guard let tool = antLocations.first(where: FileManager.default.isExecutableFile) else { return nil }
        let (token, isSuccess) = try await Command.run(tool, ["auth", "print-credentials", "--access-token"], limit: .seconds(15))
        return isSuccess && !token.isEmpty && !token.contains(where: \.isWhitespace) ? token : nil
    }
}
