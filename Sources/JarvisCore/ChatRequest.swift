import Foundation

/// The same conversation that Claude gets, as a chat completion for an open model on Cerebras.
struct ChatRequest {
    /// Prices are in dollars per million tokens. The answer's longest length is taken from the allowance per minute before it starts.
    struct Model: Equatable {
        let name: String, priceIn: Double, priceOut: Double, longestAnswer: Int

        /// Finds the right place to click, but opened some app when asked for a game.
        static let quick = Model(name: "inkling-2-small", priceIn: 0.19, priceOut: 1.50, longestAnswer: 1_500)
        /// Makes pages and games well, but clicks beside small things.
        static let maker = Model(name: "qwen-3.8-27b", priceIn: 0.99, priceOut: 1.49, longestAnswer: 8_000)

        func cost(tokensIn: Double, tokensOut: Double) -> Double { (tokensIn * priceIn + tokensOut * priceOut) / 1_000_000 }
    }

    private static let mostImages = 2  // what a trial account may send at once
    private static let mostTokensOfAnImage = 4_096
    /// Inkling often only names the work and then waits, which costs a whole round trip.
    private static let leftOut: Set = ["task"]

    let body: Data
    let model: Model
    /// More than the request can cost: text has fewer tokens than half its bytes.
    let highestCost: Double

    init(_ messages: [JSON], system: String, tools: JSON) {
        let images = messages.reduce(0) { $0 + Self.images(in: $1) }
        var skipped = max(0, images - Self.mostImages)
        let chat = [["role": "system", "content": .string(system)]] + messages.flatMap { Self.chat($0, skipping: &skipped) }
        model = Self.asksForSomethingMade(messages) ? .maker : .quick
        var fields: [String: JSON] = ["model": .string(model.name), "messages": .array(chat), "stream": true, "reasoning_effort": "none",
                                      "stream_options": ["include_usage": true], "max_completion_tokens": .number(Double(model.longestAnswer))]
        let functions = Self.functions(tools)
        if !functions.isEmpty { fields["tools"] = .array(functions) }
        body = JSON.object(fields).encoded()
        let sent = chat.flatMap { $0["content"]?.array ?? [] }.compactMap { $0["image_url"]?["url"]?.string?.utf8.count }
        highestCost = model.cost(tokensIn: Double((body.count - sent.reduce(0, +)) / 2 + sent.count * Self.mostTokensOfAnImage), tokensOut: Double(model.longestAnswer))
    }

    // ponytail: a list of words. When it misses one, the answer is cut off and Claude makes the thing instead.
    /// Looks at what was said last, so that a whole job stays with one model.
    private static func asksForSomethingMade(_ messages: [JSON]) -> Bool {
        let said = messages.reversed().lazy.filter { $0["role"] == "user" }.map { text(of: $0["content"]?.array ?? []) }.first { $0.contains(" says: ") }
        let words = said?.components(separatedBy: "</screen>").last ?? ""
        return words.contains(/\b(make|build|create|design|game|quiz|calculator|timer|chart|website|essay|story|bana\w*|khel\w*)\b/.ignoresCase())
    }

    // MARK: - Messages

    private static func images(in message: JSON) -> Int {
        (message["content"]?.array ?? []).reduce(0) { count, block in
            count + (block["type"] == "image" ? 1 : block["content"]?.array?.count { $0["type"] == "image" } ?? 0)
        }
    }

    private static func chat(_ message: JSON, skipping skipped: inout Int) -> [JSON] {
        let blocks = message["content"]?.array ?? []
        if message["role"] == "assistant" { return [answer(blocks)] }
        var results: [JSON] = [], parts: [JSON] = []  // all results have to follow the calls directly, so pictures and words come after them
        for block in blocks {
            let isResult = block["type"] == "tool_result"
            let inner = isResult ? block["content"]?.array ?? [["type": "text", "text": block["content"] ?? ""]] : [block]
            if isResult {
                let words = text(of: inner)
                results.append(["role": "tool", "tool_call_id": block["tool_use_id"] ?? "", "content": .string(words.isEmpty ? "The new screenshot follows." : words)])
            }
            for part in inner {
                if part["type"] == "image", let source = part["source"] {
                    parts.append(skipped > 0 ? ["type": "text", "text": "[an older screenshot]"] : picture(source))
                    skipped = max(0, skipped - 1)
                } else if !isResult, let text = part["text"] {
                    parts.append(["type": "text", "text": text])
                }
            }
        }
        return results + (parts.isEmpty ? [] : [["role": "user", "content": .array(parts)]])
    }

    private static func answer(_ blocks: [JSON]) -> JSON {
        let calls = blocks.filter { $0["type"] == "tool_use" }.map { use -> JSON in
            let arguments = String(decoding: (use["input"] ?? [:]).encoded(), as: UTF8.self)
            return ["id": use["id"] ?? "", "type": "function", "function": ["name": use["name"] ?? "", "arguments": .string(arguments)]]
        }
        let answer: [String: JSON] = ["role": "assistant", "content": .string(text(of: blocks))]
        return .object(calls.isEmpty ? answer : answer.merging(["tool_calls": .array(calls)]) { $1 })
    }

    private static func text(of blocks: [JSON]) -> String {
        blocks.compactMap { $0["type"] == "text" ? $0["text"]?.string : nil }.joined(separator: "\n\n")
    }

    private static func picture(_ source: JSON) -> JSON {
        ["type": "image_url", "image_url": ["url": .string("data:\(source["media_type"]?.string ?? "image/jpeg");base64,\(source["data"]?.string ?? "")")]]
    }

    // MARK: - Tools

    private static func functions(_ tools: JSON) -> [JSON] {
        (tools.array ?? []).flatMap { tool -> [JSON] in
            guard let schema = tool["input_schema"], let name = tool["name"]?.string else { return computer }
            return leftOut.contains(name) ? [] : [function(name, tool["description"]?.string ?? "", schema)]
        }
    }

    private static func function(_ name: String, _ description: String, _ parameters: JSON) -> JSON {
        ["type": "function", "function": ["name": .string(name), "description": .string(description), "parameters": parameters]]
    }

    private static let point: JSON = ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2, "description": "x, y in screenshot pixels"]
    private static let box: JSON = ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4, "description": "x1, y1, x2, y2 in screenshot pixels"]
    private static let words: JSON = ["type": "string"], number: JSON = ["type": "number"]

    /// Claude knows its computer tools by itself; any other model has to be told. `Action` reads them back.
    private static let computerTools: [(name: String, description: String, properties: [String: JSON], required: [String])] = [
        ("screenshot", "Takes a new screenshot.", [:], []),
        ("zoom", "Shows a part of the screen larger.", ["region": box], ["region"]),
        ("left_click", "Clicks at a place.", ["coordinate": point, "text": ["type": "string", "description": "Modifier keys to hold, such as cmd or shift"]], ["coordinate"]),
        ("right_click", "Right-clicks at a place.", ["coordinate": point], ["coordinate"]),
        ("double_click", "Double-clicks at a place.", ["coordinate": point], ["coordinate"]),
        ("triple_click", "Triple-clicks at a place, which selects a paragraph.", ["coordinate": point], ["coordinate"]),
        ("left_click_drag", "Drags from one place to another.", ["start_coordinate": point, "coordinate": point], ["start_coordinate", "coordinate"]),
        ("mouse_move", "Moves the pointer.", ["coordinate": point], ["coordinate"]),
        ("scroll", "Scrolls.", ["coordinate": point, "scroll_direction": ["type": "string", "enum": ["up", "down", "left", "right"]], "scroll_amount": number],
         ["scroll_direction", "scroll_amount"]),
        ("type", "Types text where the cursor is.", ["text": words], ["text"]),
        ("key", "Presses a key or shortcut, such as Return or cmd+s.", ["text": words, "repeat": number], ["text"]),
        ("hold_key", "Holds a key down.", ["text": words, "duration": number], ["text", "duration"]),
        ("wait", "Waits some seconds.", ["duration": number], ["duration"]),
    ]
    static let computerNames = Set(computerTools.map(\.name))
    private static let computer = computerTools.map { tool in
        function(tool.name, tool.description, ["type": "object", "properties": .object(tool.properties), "required": .array(tool.required.map(JSON.string))])
    }
}
