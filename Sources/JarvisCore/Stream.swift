import Foundation

/// One event of a streamed reply.
public enum StreamEvent: Sendable, Equatable {
    case started(id: String)
    case blockStarted(JSON)
    case delta(JSON)
    case blockStopped
    case stopping(reason: String?, usage: JSON?)
    case finished

    /// Reads one server-sent line. Returns nil for lines that carry nothing.
    public init?(line: String) throws {
        guard line.hasPrefix("data:") else { return nil }
        let event = try JSON.parse(Data(line.dropFirst(5).utf8))
        switch event["type"]?.string {
        case "message_start": self = .started(id: event["message"]?["id"]?.string ?? "")
        case "content_block_start": self = .blockStarted(event["content_block"] ?? .null)
        case "content_block_delta": self = .delta(event["delta"] ?? .null)
        case "content_block_stop": self = .blockStopped
        case "message_delta": self = .stopping(reason: event["delta"]?["stop_reason"]?.string, usage: event["usage"])
        case "message_stop": self = .finished
        case "error": throw APIError(status: nil, body: event)
        default: return nil
        }
    }
}

/// A tool call made by the model.
public struct ToolUse: Sendable, Equatable {
    public let id: String
    public let name: String
    public let toolset: String?
    public let input: JSON

    public init(id: String, name: String, toolset: String? = nil, input: JSON) {
        self.id = id
        self.name = name
        self.toolset = toolset
        self.input = input
    }

    init?(block: JSON) {
        guard block["type"] == "tool_use", let id = block["id"]?.string, let name = block["name"]?.string else { return nil }
        self.init(id: id, name: name, toolset: block["toolset_name"]?.string, input: block["input"] ?? [:])
    }

    func result(_ content: JSON, isError: Bool = false) -> JSON {
        var fields: [String: JSON] = ["type": "tool_result", "tool_use_id": .string(id), "content": content]
        if let toolset { fields["toolset_name"] = .string(toolset) }
        if isError { fields["is_error"] = true }
        return .object(fields)
    }
}

/// Puts a streamed reply back together, block by block.
public struct MessageAssembler: Sendable {
    public enum Change: Sendable, Equatable {
        /// All visible text of the reply so far.
        case text(String)
        case tool(ToolUse)
    }

    public private(set) var id: String?
    public private(set) var stopReason: String?
    public private(set) var isComplete = false
    /// The service answered with another model, so it did not store this reply on the thread.
    public private(set) var usedFallback = false

    private var blocks: [JSON] = []
    private var open: JSON?
    private var buffer = ""

    public init() {}

    public var toolUses: [ToolUse] { blocks.compactMap(ToolUse.init(block:)) }

    public var text: String {
        let finished = blocks.compactMap { $0["type"] == "text" ? $0["text"]?.string : nil }
        let current = open?["type"] == "text" ? [buffer] : []
        return (finished + current).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The reply as it must be sent back, or nil when nothing finished.
    public var message: JSON? {
        // A reply cut short may end in bare thinking, which the API does not accept as a whole turn.
        guard blocks.contains(where: { $0["type"] != "thinking" && $0["type"] != "redacted_thinking" }) else { return nil }
        return ["role": "assistant", "content": .array(blocks)]
    }

    public mutating func apply(_ event: StreamEvent) -> Change? {
        switch event {
        case .started(let id): self.id = id
        case .blockStarted(let block):
            open = block
            buffer = ""
        case .delta(let delta): return append(delta)
        case .blockStopped: return closeBlock()
        case .stopping(let reason, let usage):
            stopReason = reason
            usedFallback = usage?["iterations"]?.array?.contains { $0["type"] == "fallback_message" } ?? false
        case .finished: isComplete = true
        }
        return nil
    }

    private mutating func append(_ delta: JSON) -> Change? {
        switch delta["type"]?.string {
        case "text_delta":
            buffer += delta["text"]?.string ?? ""
            return .text(text)
        case "input_json_delta": buffer += delta["partial_json"]?.string ?? ""
        case "thinking_delta": extend("thinking", with: delta)
        case "signature_delta": extend("signature", with: delta)
        default: break
        }
        return nil
    }

    private mutating func extend(_ field: String, with delta: JSON) {
        guard case .object(var fields)? = open else { return }
        fields[field] = .string((fields[field]?.string ?? "") + (delta[field]?.string ?? ""))
        open = .object(fields)
    }

    private mutating func closeBlock() -> Change? {
        defer {
            open = nil
            buffer = ""
        }
        guard case .object(var fields)? = open else { return nil }
        switch fields["type"]?.string {
        case "text":
            guard !buffer.isEmpty else { return nil }  // the API rejects empty text blocks
            fields["text"] = .string(buffer)
        case "tool_use": fields["input"] = Self.input(from: buffer)
        default: break
        }
        let block = JSON.object(fields)
        blocks.append(block)
        return ToolUse(block: block).map(Change.tool)
    }

    private static func input(from raw: String) -> JSON {
        if raw.isEmpty { return [:] }
        if let value = try? JSON.parse(Data(raw.utf8)), value.object != nil { return value }
        return ["INVALID_JSON": .string(raw)]
    }
}
