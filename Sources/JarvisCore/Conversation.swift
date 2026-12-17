import Foundation

/// Which Claude does the work. The raw values are what Settings saved before there was a choice of model.
public enum Brain: String, Sendable, CaseIterable {
    /// Claude Sonnet 5.5 without thinking.
    case quick
    /// Claude Opus 5.5 at low effort.
    case deep = "standard"
    /// Claude Opus 5.5 in fast mode, at twice the price.
    case deepAndFast = "fastest"
    /// Claude Haiku 5.5 at low effort.
    case light
    /// Inkling 2 Small on Cerebras, with Claude Haiku 5.5 whenever that cannot answer.
    case instant = "cerebras"
}

/// Everything about a request that stays the same for a whole conversation.
public struct RequestConfig: Sendable, Equatable {
    public var model: String
    public var effort: String
    public var fast: Bool
    /// How thinking is switched off, only possible up to effort "high": "between_tools" on Claude Sonnet 5.5. Nil leaves thinking to the model.
    public var thinking: String?
    /// Whether the service may retry a refusal on another model. Claude Haiku 5.5 has no such fallback.
    public var fallsBack: Bool
    public var maxTokens: Int
    public var system: String
    public var tools: JSON

    public init(system: String, tools: JSON, model: String = "claude-opus-5-5", effort: String = "low",
                fast: Bool = false, thinking: String? = nil, fallsBack: Bool = true, maxTokens: Int = 16_000) {
        self.model = model
        self.effort = effort
        self.fast = fast
        self.thinking = thinking
        self.fallsBack = fallsBack
        self.maxTokens = maxTokens
        self.system = system
        self.tools = tools
    }

    public init(system: String, tools: JSON, brain: Brain) {
        switch brain {
        case .quick: self.init(system: system, tools: tools, model: "claude-sonnet-5-5", thinking: "between_tools")
        case .deep: self.init(system: system, tools: tools)
        case .deepAndFast: self.init(system: system, tools: tools, fast: true)
        case .light, .instant: self.init(system: system, tools: tools, model: "claude-haiku-5-5", fallsBack: false)
        }
    }

    /// Fields that make up the cached prefix.
    private var prefix: [String: JSON] {
        let system: JSON = [["type": "text", "text": .string(system), "cache_control": ["type": "ephemeral"]]]
        return tools.array?.isEmpty == true ? ["system": system] : ["system": system, "tools": tools]
    }

    private var settings: [String: JSON] {
        var fields: [String: JSON] = ["model": .string(model), "output_config": ["effort": .string(effort)]]
        if fast { fields["speed"] = "fast" }
        if let thinking { fields["thinking"] = ["type": .string(thinking)] }
        return fields
    }

    func fields(includingPrefix: Bool) -> [String: JSON] {
        var common: [String: JSON] = ["max_tokens": .number(Double(maxTokens)), "stream": true, "cache_control": ["type": "ephemeral"]]
        if fallsBack { common["fallbacks"] = "default" }
        let own = settings.merging(common) { $1 }
        return includingPrefix ? own.merging(prefix) { $1 } : own
    }

    /// Fills the prompt cache before the first real request, without producing any output.
    public func warmUpBody() -> Data {
        let extra: [String: JSON] = ["max_tokens": 0, "messages": [["role": "user", "content": "warmup"]]]
        return JSON.object(settings.merging(prefix) { $1 }.merging(extra) { $1 }).encoded()
    }
}

/// The history of one conversation. Messages are stored as bytes and only ever appended, so the cached
/// prefix stays valid and nothing is encoded twice.
///
/// The service also keeps the conversation for a few minutes (a "message thread"), which lets a request carry
/// only what is new. This local copy is the source of truth and is replayed whenever the thread is gone.
public struct Conversation: Sendable {
    private static let threadBeta = "message-threads-2026-08-12"
    private static let fallbackBeta = "server-side-fallback-2026-07-01"

    private var messages: [Data] = []
    private var previousID: String?
    private var threadsWork = true
    private var justReplayed = false
    public private(set) var imageCount = 0

    public init() {}

    public var isEmpty: Bool { messages.isEmpty }

    public func request(_ config: RequestConfig, sending message: Data) -> (body: Data, betas: [String]) {
        let continuing = threadsWork ? previousID : nil
        var fields = config.fields(includingPrefix: continuing == nil)
        if let continuing {
            fields["thread"] = ["type": "continue", "previous_message_id": .string(continuing)]
        } else if threadsWork {
            fields["thread"] = ["type": "create"]
        }
        let outgoing = continuing == nil ? messages + [message] : [message]
        let body = Data(#"{"messages":["#.utf8) + outgoing.joined(separator: [UInt8(ascii: ",")])
            + Data("],".utf8) + JSON.object(fields).encoded().dropFirst()
        let betas = (threadsWork ? [Self.threadBeta] : []) + (config.fallsBack ? [Self.fallbackBeta] : [])
        return (body, betas)
    }

    /// The whole conversation with this message at its end, for a service that keeps none of it.
    func everything(with message: Data) throws -> [JSON] { try (messages + [message]).map(JSON.parse) }

    /// Records a finished exchange. Pass no `id` when the reply was cut short: such a reply cannot be continued.
    public mutating func commit(user: Data, assistant: JSON?, id: String?, images: Int = 0) {
        justReplayed = previousID == nil && !messages.isEmpty
        messages.append(user)
        if let assistant { messages.append(assistant.encoded()) }
        previousID = id
        imageCount += images
    }

    /// Adapts to a thread error. Returns true when the same message should simply be sent again.
    public mutating func recover(from code: String?) -> Bool {
        guard threadsWork else { return false }  // without threads, sending it again would end the same way
        switch code {
        case "thread_not_found", "thread_already_continued", "thread_continue_in_flight", "thread_fingerprint_mismatch":
            if justReplayed || previousID == nil { threadsWork = false }
        case "thread_unsupported_request": threadsWork = false
        default: return false
        }
        previousID = nil
        return true
    }
}
