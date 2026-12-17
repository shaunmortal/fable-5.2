import Foundation
import Network
@testable import JarvisCore

/// A tiny HTTP server with scripted replies, so the client and the agent loop run over a real socket.
final class MockClaude: @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var chunks: [String]
        var gap: Duration = .zero
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "mock-claude")
    private var replies: [Reply]
    private var seen: [(headers: String, body: JSON)] = []

    init(_ replies: [Reply]) async throws {
        self.replies = replies
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { state in if case .ready = state { ready.resume() } }
            listener.start(queue: queue)
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }
    var requests: [JSON] { queue.sync { seen.map(\.body) } }
    var requestHeaders: [String] { queue.sync { seen.map(\.headers) } }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, _ in
            guard let self else { return }
            let buffer = buffer + (data ?? Data())
            guard let split = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if !done { read(connection, buffer: buffer) }
                return
            }
            let head = String(decoding: buffer[..<split.lowerBound], as: UTF8.self)
            let length = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first
                .flatMap { Int($0.prefix(while: \.isNumber)) } ?? 0
            let body = buffer[split.upperBound...]
            guard body.count >= length else {
                if !done { read(connection, buffer: buffer) }
                return
            }
            seen.append((head, (try? JSON.parse(Data(body))) ?? .null))
            answer(connection, with: replies.isEmpty ? .failure(500, "api_error", "script is over") : replies.removeFirst())
        }
    }

    private func answer(_ connection: NWConnection, with reply: Reply) {
        let extra = reply.headers.map { "\($0): \($1)\r\n" }.joined()
        let head = "HTTP/1.1 \(reply.status) X\r\nContent-Type: text/event-stream\r\nConnection: close\r\n"
            + "Transfer-Encoding: chunked\r\n\(extra)\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        Task {
            for chunk in reply.chunks {
                if reply.gap > .zero { try? await Task.sleep(for: reply.gap) }
                let size = String(chunk.utf8.count, radix: 16)
                connection.send(content: Data("\(size)\r\n\(chunk)\r\n".utf8), completion: .idempotent)
            }
            connection.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

extension MockClaude.Reply {
    static func failure(_ status: Int, _ type: String, _ message: String, code: String? = nil,
                        headers: [String: String] = [:]) -> Self {
        var error: [String: JSON] = ["type": .string(type), "message": .string(message)]
        if let code { error["details"] = ["error_code": .string(code)] }
        let body = JSON.object(["type": "error", "error": .object(error)]).encoded()
        return .init(status: status, headers: headers, chunks: [String(decoding: body, as: UTF8.self)])
    }

    /// A stream that starts well and then reports a problem instead of going on.
    static func broken(after blocks: [JSON], _ type: String) -> Self {
        let error: JSON = ["type": "error", "error": ["type": .string(type), "message": "sorry"]]
        let end = "event: error\ndata: \(String(decoding: error.encoded(), as: UTF8.self))\n\n"
        return .init(chunks: message("broken", blocks, finished: false).chunks + [end])
    }

    /// A complete streamed message made of finished content blocks.
    static func message(_ id: String, _ blocks: [JSON], stop: String? = nil, gap: Duration = .zero,
                        finished: Bool = true) -> Self {
        let usesTool = blocks.contains { $0["type"]?.string == "tool_use" }
        var events: [JSON] = [["type": "message_start", "message": ["id": .string(id), "role": "assistant"]]]
        for (index, block) in blocks.enumerated() {
            events += blockEvents(block, at: index)
        }
        if finished {
            let reason = stop ?? (usesTool ? "tool_use" : "end_turn")
            events.append(["type": "message_delta", "delta": ["stop_reason": .string(reason)], "usage": ["output_tokens": 5]])
            events.append(["type": "message_stop"])
        }
        let chunks = events.map { event in
            "event: \(event["type"]!.string!)\ndata: \(String(decoding: event.encoded(), as: UTF8.self))\n\n"
        }
        return .init(chunks: chunks, gap: gap)
    }

    private static func blockEvents(_ block: JSON, at index: Int) -> [JSON] {
        let position = JSON.number(Double(index))
        func delta(_ value: JSON) -> JSON { ["type": "content_block_delta", "index": position, "delta": value] }
        var start = block.object!
        var deltas: [JSON] = []
        switch block["type"]!.string! {
        case "text":
            start["text"] = ""
            deltas = halves(block["text"]!.string!).map { delta(["type": "text_delta", "text": .string($0)]) }
        case "thinking":
            start["thinking"] = ""
            start["signature"] = ""
            deltas = [delta(["type": "signature_delta", "signature": block["signature"]!])]
        default:
            let raw = block["raw"]?.string ?? String(decoding: block["input"]!.encoded(), as: UTF8.self)
            start["raw"] = nil
            start["input"] = [:]
            deltas = halves(raw).map { delta(["type": "input_json_delta", "partial_json": .string($0)]) }
        }
        return [["type": "content_block_start", "index": position, "content_block": .object(start)]]
            + deltas + [["type": "content_block_stop", "index": position]]
    }

    private static func halves(_ text: String) -> [String] {
        let middle = text.index(text.startIndex, offsetBy: text.count / 2)
        return [String(text[..<middle]), String(text[middle...])]
    }
}

func text(_ value: String) -> JSON { ["type": "text", "text": .string(value)] }

func computer(_ id: String, _ name: String, _ input: JSON = [:]) -> JSON {
    ["type": "tool_use", "id": .string(id), "name": .string(name), "toolset_name": "computer", "input": input]
}

func tool(_ id: String, _ name: String, _ input: JSON) -> JSON {
    ["type": "tool_use", "id": .string(id), "name": .string(name), "input": input]
}
