import Foundation
import Synchronization
import zlib

/// Answers from an open model on Cerebras: measured at about half of Claude's time, but with a small allowance per minute on a trial account.
/// Whenever it cannot answer, the caller asks Claude instead.
public final class CerebrasClient: Sendable {
    public static let defaultURL = URL(string: "https://api.cerebras.ai")!
    /// The allowance per minute fills up steadily: after 12 s there was room again.
    private static let restWhenBusy: Duration = .seconds(12), restWhenBroken: Duration = .seconds(60)

    private let baseURL: URL
    private let budget: Budget
    private let key: @Sendable () async throws -> String?
    private let session: URLSession
    private let restsUntil = Mutex(ContinuousClock.now)

    public init(baseURL: URL = defaultURL, budget: Budget, key: @escaping @Sendable () async throws -> String?) {
        self.baseURL = baseURL
        self.budget = budget
        self.key = key
        let configuration = URLSessionConfiguration.ephemeral  // nothing about the user's screen is cached on disk
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration)
    }

    /// Opens the connection with a question that costs nothing.
    func warmUp() async {
        guard let key = try? await key() else { return }
        _ = try? await session.data(for: request("v1/models", key), delegate: StayHere())
    }

    /// Nil when Claude has to answer: no key, no money left, or the service is busy or out of reach.
    func stream(_ messages: [JSON], _ config: RequestConfig) async -> AsyncThrowingStream<StreamEvent, any Error>? {
        guard restsUntil.withLock({ $0 <= .now }), let key = try? await key() else { return nil }
        let chat = ChatRequest(messages, system: config.system, tools: config.tools), most = chat.highestCost
        guard budget.add(most) else { return nil }
        do {
            let (bytes, response) = try await session.bytes(for: request("v1/chat/completions", key, sending: chat.body), delegate: StayHere())
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 200 else {
                budget.add(-most)  // what is refused costs nothing
                rest(status == 429 ? Self.restWhenBusy : Self.restWhenBroken)
                return nil
            }
            return events(from: bytes, ChatReply(holdsWords: config.tools.array?.isEmpty == false), from: chat.model, counted: most)
        } catch {
            if !Task.isCancelled { rest(Self.restWhenBroken) }
            return nil  // the most stays counted, because the request may have arrived
        }
    }

    private func events(from bytes: URLSession.AsyncBytes, _ reply: ChatReply, from model: ChatRequest.Model, counted most: Double) -> AsyncThrowingStream<StreamEvent, any Error> {
        AsyncThrowingStream { continuation in
            let reader = Task {
                var reply = reply, counted = most
                do {
                    for try await line in bytes.lines {
                        let events = try reply.read(line)
                        if let used = reply.usage {  // before the last event, so that the next request finds the true sum
                            let cost = model.cost(tokensIn: used.tokensIn, tokensOut: used.tokensOut)
                            budget.add(cost - counted)
                            counted = cost
                        }
                        events.forEach { continuation.yield($0) }
                    }
                    guard reply.isDone else { throw ChatReply.Broken() }
                    continuation.finish()
                } catch {
                    if !Task.isCancelled { rest(Self.restWhenBroken) }
                    continuation.finish(throwing: ChatReply.Broken())
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }

    private func rest(_ time: Duration) { restsUntil.withLock { $0 = .now + time } }

    private func request(_ path: String, _ key: String, sending body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        guard let body else { return request }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let packed = baseURL.scheme == "https" ? body.gzipped() : nil  // measured: 0.55 s there and back becomes 0.39 s
        if packed != nil { request.setValue("gzip", forHTTPHeaderField: "content-encoding") }
        request.httpBody = packed ?? body
        return request
    }
}

/// Keeps the key and the picture of the screen from following a redirect to another server.
private final class StayHere: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

extension Data {
    func gzipped() -> Data? {
        let gzipFormat: Int32 = 15 + 16, memory: Int32 = 8
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_BEST_SPEED, Z_DEFLATED, gzipFormat, memory, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        var input = [UInt8](self), output = [UInt8](repeating: 0, count: Int(deflateBound(&stream, uLong(count))))
        let status = input.withUnsafeMutableBufferPointer { from in
            output.withUnsafeMutableBufferPointer { to in
                stream.next_in = from.baseAddress
                stream.avail_in = uInt(from.count)
                stream.next_out = to.baseAddress
                stream.avail_out = uInt(to.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        return status == Z_STREAM_END ? Data(output.prefix(Int(stream.total_out))) : nil
    }
}
