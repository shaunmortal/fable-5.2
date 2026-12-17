import Foundation

public enum Credential: Sendable, Equatable {
    case apiKey(String)
    case token(String)

    var header: (name: String, value: String) {
        switch self {
        case .apiKey(let key): ("x-api-key", key)
        case .token(let token): ("authorization", "Bearer \(token)")
        }
    }
}

public struct APIError: Error, Sendable {
    public let status: Int?
    public let type: String?
    public let code: String?
    public let message: String
    public var retryAfter: Double?

    init(status: Int?, body: JSON?, retryAfter: Double? = nil) {
        let error = body?["error"]
        self.status = status
        type = error?["type"]?.string
        code = error?["details"]?["error_code"]?.string
        message = error?["message"]?.string ?? ""
        self.retryAfter = retryAfter
    }

    var isRetryable: Bool {
        guard let status else { return type == "overloaded_error" || type == "api_error" }
        return status == 408 || status == 429 || status >= 500
    }

    /// What the user is told. The raw server text stays out of it.
    public var explanation: String {
        switch status {
        case 401, 403: "The API key was not accepted. Check it in Settings."
        case 429: "Claude's rate limit is reached. Try again in a moment."
        case 400 where message.contains("credit balance"): "The Claude account has no credits left."
        case 413: "That was too much at once. Please say it again."
        case .some(400..<500): "Claude could not accept the request (\(type ?? "error"))."
        default: "Claude is busy right now. Please try again."
        }
    }
}

/// Talks to the Messages API over plain HTTP; there is no official Swift SDK.
public struct ClaudeClient: Sendable {
    public static let defaultURL = URL(string: "https://api.anthropic.com")!
    private static let maxErrorBytes = 64_000

    private let endpoint: URL
    private let session: URLSession
    private let credential: @Sendable (Bool) async throws -> Credential
    let retryDelay: Duration

    /// - Parameter credential: called for every request, and once more with true when the service does not accept the answer.
    public init(baseURL: URL = defaultURL, retryDelay: Duration = .milliseconds(500),
                credential: @escaping @Sendable (_ wasRejected: Bool) async throws -> Credential) {
        endpoint = baseURL.appending(path: "v1/messages")
        self.retryDelay = retryDelay
        self.credential = credential
        let configuration = URLSessionConfiguration.ephemeral  // nothing about the user's screen is cached on disk
        configuration.timeoutIntervalForRequest = 60
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
    }

    /// Sends a request and returns its events as they arrive. Throws before the first event on any HTTP error.
    func stream(_ body: Data, betas: [String]) async throws -> AsyncThrowingStream<StreamEvent, any Error> {
        let bytes = try await answer(to: body, betas: betas)
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    for try await line in bytes.lines {
                        if let event = try StreamEvent(line: line) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }

    /// Sends a request whose answer does not matter.
    func send(_ body: Data) async throws {
        for try await _ in try await answer(to: body, betas: []) {}
    }

    /// Sign-ins expire, so one that is not accepted is looked up again before giving up.
    private func answer(to body: Data, betas: [String]) async throws -> URLSession.AsyncBytes {
        let first = try await credential(false)
        do {
            return try await answer(to: request(body, betas: betas, as: first))
        } catch let error as APIError where error.status == 401 {
            let second = try await credential(true)
            guard second != first else { throw error }  // a wrong key stays wrong
            return try await answer(to: request(body, betas: betas, as: second))
        }
    }

    private func answer(to request: URLRequest) async throws -> URLSession.AsyncBytes {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode != 200 else { return bytes }
        var body = Data()
        for try await byte in bytes.prefix(Self.maxErrorBytes) { body.append(byte) }
        let wait = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
        throw APIError(status: http.statusCode, body: try? JSON.parse(body), retryAfter: wait)
    }

    private func request(_ body: Data, betas: [String], as credential: Credential) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if !betas.isEmpty { request.setValue(betas.joined(separator: ","), forHTTPHeaderField: "anthropic-beta") }
        let (name, value) = credential.header
        request.setValue(value, forHTTPHeaderField: name)
        return request
    }
}
