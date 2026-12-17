import Foundation

/// Turns the lines of a streamed chat completion into the events Claude would have sent.
struct ChatReply {
    /// The answer broke off or makes no sense. Asked again, the same request goes to Claude.
    struct Broken: Error {}

    private struct Call {
        var id = "", name = "", arguments = ""
    }

    /// Words wait until the reply is complete, so that a reply that is cut off has not been half given yet.
    let holdsWords: Bool
    private(set) var usage: (tokensIn: Double, tokensOut: Double)?
    private var calls: [Int: Call] = [:]
    private var held = ""
    private var isTalking = false, hasActed = false
    private var reason: String?
    private(set) var isDone = false

    init(holdsWords: Bool) { self.holdsWords = holdsWords }

    mutating func read(_ line: String) throws -> [StreamEvent] {
        guard line.hasPrefix("data:") else { return [] }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { return end() }
        guard let event = try? JSON.parse(Data(data.utf8)), event["error"] == nil else { throw Broken() }
        if let tokensIn = event["usage"]?["prompt_tokens"]?.double, let tokensOut = event["usage"]?["completion_tokens"]?.double { usage = (tokensIn, tokensOut) }
        guard let choice = event["choices"]?[0] else { return [] }
        var events = say(choice["delta"]?["content"]?.string ?? "")
        for piece in choice["delta"]?["tool_calls"]?.array ?? [] { events += add(piece) }
        guard let reason = choice["finish_reason"]?.string else { return events }
        self.reason = reason
        if reason == "length", !calls.isEmpty { throw Broken() }  // the last call is not whole
        return events + finishCalls(before: .max)
    }

    private mutating func say(_ words: String) -> [StreamEvent] {
        guard !words.isEmpty else { return [] }
        if holdsWords {
            held += words
            return []
        }
        defer { isTalking = true }
        return (isTalking ? [] : [.blockStarted(["type": "text", "text": ""])]) + [.delta(["type": "text_delta", "text": .string(words)])]
    }

    private mutating func add(_ piece: JSON) -> [StreamEvent] {
        let index = piece["index"]?.int ?? 0
        let events = finishCalls(before: index)
        var call = calls[index] ?? Call()
        if let id = piece["id"]?.string { call.id = id }
        if let name = piece["function"]?["name"]?.string { call.name = name }
        call.arguments += piece["function"]?["arguments"]?.string ?? ""
        calls[index] = call
        return events
    }

    /// A call goes out as soon as the next one starts, and is carried out while the rest is still arriving.
    private mutating func finishCalls(before index: Int) -> [StreamEvent] {
        let finished = calls.filter { $0.key < index }.sorted { $0.key < $1.key }.map(\.value)
        guard !finished.isEmpty else { return [] }
        calls = calls.filter { $0.key >= index }
        hasActed = true
        return stopTalking() + finished.flatMap { call -> [StreamEvent] in
            var block: [String: JSON] = ["type": "tool_use", "id": .string(call.id), "name": .string(call.name), "input": [:]]
            if ChatRequest.computerNames.contains(call.name) { block["toolset_name"] = "computer" }
            return [.blockStarted(.object(block)), .delta(["type": "input_json_delta", "partial_json": .string(call.arguments)]), .blockStopped]
        }
    }

    private mutating func stopTalking() -> [StreamEvent] {
        defer { isTalking = false }
        return isTalking ? [.blockStopped] : []
    }

    private mutating func end() -> [StreamEvent] {
        isDone = true
        // Words beside an action are the model thinking aloud; Jarvis shows words only when nothing was done.
        let words: [StreamEvent] = held.isEmpty || hasActed ? []
            : [.blockStarted(["type": "text", "text": ""]), .delta(["type": "text_delta", "text": .string(held)]), .blockStopped]
        return stopTalking() + words + [.stopping(reason: hasActed ? "tool_use" : reason == "length" ? "max_tokens" : "end_turn", usage: nil), .finished]
    }
}
