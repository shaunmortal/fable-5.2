import Foundation
import Testing
@testable import JarvisCore

@Suite struct CerebrasTests {
    private static func chat(_ events: [JSON], done: Bool = true) -> MockClaude.Reply {
        .init(chunks: events.map { "data: \(String(decoding: $0.encoded(), as: UTF8.self))\n\n" } + (done ? ["data: [DONE]\n\n"] : []))
    }
    private static func delta(_ delta: JSON, finish: JSON = .null) -> JSON { ["choices": [["index": 0, "delta": delta, "finish_reason": finish]]] }
    private static func call(_ index: Double, _ arguments: String, id: String? = nil, name: String? = nil) -> JSON {
        var function: [String: JSON] = ["arguments": .string(arguments)]
        if let name { function["name"] = .string(name) }
        var call: [String: JSON] = ["index": .number(index), "function": .object(function)]
        if let id { call["id"] = .string(id) }
        return delta(["tool_calls": [.object(call)]])
    }
    private static let used: JSON = ["choices": [], "usage": ["prompt_tokens": 1_000_000, "completion_tokens": 0]]  // 19 cents

    private func budget(_ limit: Double = 4) -> Budget {
        Budget(limit: limit, file: URL.temporaryDirectory.appending(path: "jarvis-tests/\(UUID().uuidString)"))
    }

    private func agent(_ cerebras: MockClaude, _ claude: MockClaude, _ budget: Budget, _ hands: FakeHands, _ recorder: Recorder = .init()) -> Agent {
        Agent(client: ClaudeClient(baseURL: claude.url, retryDelay: .milliseconds(5)) { _ in .apiKey("claude-key") },
              express: CerebrasClient(baseURL: cerebras.url, budget: budget) { "csk-test" },
              config: RequestConfig(system: "s", tools: Toolbox.tools(forBackground: false), brain: .instant), hands: hands) { recorder.add($0) }
    }

    @Test func cerebrasCarriesOutARequestWithoutClaude() async throws {
        let cerebras = try await MockClaude([
            Self.chat([Self.delta(["content": "I will click."]), Self.call(0, "{\"coord", id: "c1", name: "left_click"), Self.call(0, "inate\":[10,20]}"),
                       Self.call(1, "{\"label\":\"Play\"}", id: "c2", name: "press"), Self.delta([:], finish: "tool_calls"), Self.used]),
            Self.chat([Self.delta(["content": "-"]), Self.delta([:], finish: "stop"), Self.used]),
        ])
        let claude = try await MockClaude([]), hands = FakeHands(), money = budget()
        let agent = agent(cerebras, claude, money, hands)
        await agent.hear("play it")
        await agent.settled()
        #expect(hands.actions == [.click(Click(at: CGPoint(x: 10, y: 20))), .press(label: "Play", app: nil)])
        #expect(claude.requests.isEmpty)
        #expect(cerebras.requestHeaders[0].lowercased().contains("authorization: bearer csk-test"))
        #expect(abs(money.spent - 0.38) < 0.0001)
        let second = cerebras.requests[1]["messages"]!.array!
        #expect(second.map { $0["role"]!.string! } == ["system", "user", "assistant", "tool", "tool", "user"])
        #expect(second[2]["tool_calls"]?[0]?["function"]?["arguments"] == "{\"coordinate\":[10,20]}")
        #expect(second[3]["tool_call_id"] == "c1" && second[5]["content"]?[0]?["type"] == "image_url")
    }

    @Test func claudeTakesOverWithTheWholeConversationWhenCerebrasIsBusy() async throws {
        let cerebras = try await MockClaude([
            Self.chat([Self.call(0, "{\"label\":\"Play\"}", id: "c1", name: "press"), Self.delta([:], finish: "tool_calls"), Self.used]),
            .failure(429, "too_many_tokens_error", "wait"),
        ])
        let claude = try await MockClaude([.message("m1", [tool("t1", "press", ["label": "Stop"])]), .message("m2", [text("-")])])
        let hands = FakeHands(), money = budget()
        let agent = agent(cerebras, claude, money, hands)
        await agent.hear("play, then stop")
        await agent.settled()
        #expect(hands.actions == [.press(label: "Play", app: nil), .press(label: "Stop", app: nil)])
        #expect(claude.requests[0]["messages"]?.array?.count == 3 && claude.requests[0]["thread"]?["type"] == "create")
        #expect(claude.requests[1]["thread"]?["previous_message_id"] == "m1")
        #expect(cerebras.requests.count == 2)  // left alone for a while after it said no
        #expect(abs(money.spent - 0.19) < 0.0001)  // a refused request costs nothing
    }

    @Test func anAnswerThatWasCutOffIsAskedAgainOfClaude() async throws {
        let cerebras = try await MockClaude([Self.chat([Self.delta(["content": "Here it is"]), Self.call(0, "{\"title\":\"Ga", id: "c1", name: "page"),
                                                        Self.delta([:], finish: "length"), Self.used])])
        let claude = try await MockClaude([.message("m1", [text("From Claude")])]), recorder = Recorder()
        let agent = agent(cerebras, claude, budget(), FakeHands(), recorder)
        await agent.hear("surprise me")
        await agent.settled()
        #expect(recorder.all.contains(.shown(message: 1, text: "From Claude")) || recorder.all.contains(.shown(message: 2, text: "From Claude")))
        #expect(!recorder.all.contains { if case .failed = $0 { true } else { false } })
    }

    @Test(arguments: ["data: {\"choices\": [{\"delta\": {\"content\": \"He\"}}]}\n\n", "data: <html>bad gateway</html>\n\ndata: [DONE]\n\n", "data: {\"error\": {}}\n\n"])
    func aBrokenAnswerIsAskedOfClaudeAtOnce(_ chunk: String) async throws {
        let cerebras = try await MockClaude([.init(chunks: [chunk])]), claude = try await MockClaude([.message("m1", [text("From Claude")])]), recorder = Recorder()
        let agent = Agent(client: ClaudeClient(baseURL: claude.url, retryDelay: .seconds(30)) { _ in .apiKey("claude-key") },
                          express: CerebrasClient(baseURL: cerebras.url, budget: budget()) { "csk-test" },
                          config: RequestConfig(system: "s", tools: Toolbox.tools(forBackground: false), brain: .instant), hands: FakeHands()) { recorder.add($0) }
        let start = ContinuousClock.now
        await agent.hear("hello")
        await agent.settled()
        #expect(ContinuousClock.now - start < .seconds(10))
        #expect(cerebras.requests.count == 1 && claude.requests.count == 1)
        #expect(!recorder.all.contains { if case .failed = $0 { true } else { false } })
    }

    @Test func theKeyDoesNotFollowARedirect() async throws {
        let elsewhere = try await MockClaude([]), claude = try await MockClaude([.message("m1", [text("Hi")])])
        let cerebras = try await MockClaude([.init(status: 307, headers: ["Location": elsewhere.url.absoluteString + "/v1/chat/completions"], chunks: [])])
        let agent = agent(cerebras, claude, budget(), FakeHands())
        await agent.hear("hello")
        await agent.settled()
        #expect(elsewhere.requests.isEmpty && claude.requests.count == 1)
    }

    @Test func nothingGoesToCerebrasOnceTheMoneyIsUsedUp() async throws {
        let cerebras = try await MockClaude([]), claude = try await MockClaude([.message("m1", [text("Hi")])]), money = budget(0.0001)
        let agent = agent(cerebras, claude, money, FakeHands())
        await agent.hear("hello")
        await agent.settled()
        #expect(cerebras.requests.isEmpty && claude.requests.count == 1 && money.spent == 0)
    }

    @Test func theBudgetHoldsAndADamagedFileStopsSpending() throws {
        let money = budget(1)
        #expect(money.add(0.9) && !money.add(0.2) && money.add(-0.5) && money.add(0.5))
        #expect(abs(Budget(limit: 1, file: money.file).spent - 0.9) < 0.0001)
        for damage in ["broken", "-1000", "nan", "-inf", ""] {
            try Data(damage.utf8).write(to: money.file)
            #expect(!money.add(0.01) && money.spent == 1)
        }
    }

    @Test func onlyTheNewestPicturesAreSentAndClaudesOwnToolsAreExplained() throws {
        func picture(_ data: String) -> JSON { ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(data)]] }
        let messages: [JSON] = [["role": "user", "content": [text("The user says: \"hi\""), picture("AA")]],
                                ["role": "assistant", "content": [["type": "thinking", "thinking": "private", "signature": "x"], computer("a", "screenshot")]],
                                ["role": "user", "content": [ToolUse(id: "a", name: "screenshot", input: [:]).result([picture("BB"), picture("CC")])]]]
        let request = ChatRequest(messages, system: "s", tools: Toolbox.tools(forBackground: false))
        let body = try JSON.parse(request.body), whole = String(decoding: request.body, as: UTF8.self)
        #expect(!whole.contains("base64,AA") && whole.contains("base64,BB") && whole.contains("base64,CC") && !whole.contains("private"))
        #expect(request.highestCost > 0.004 && request.highestCost < 0.01)
        let names = Set(body["tools"]!.array!.compactMap { $0["function"]?["name"]?.string })
        #expect(names.isSuperset(of: ["left_click", "type", "key", "scroll", "open", "page"]) && !names.contains("task"))
    }

    @Test(arguments: [("make me a quiz", true), ("ek game banao", true), ("Play button dabao", false), ("what time is it", false)])
    func thingsToMakeGoToTheModelThatMakesThemWell(_ words: String, _ isMade: Bool) {
        let message: JSON = ["role": "user", "content": [text("<screen>\nChess game\n</screen>\n\nThe user says: \"\(words)\"")]]
        let next: JSON = ["role": "user", "content": [ToolUse(id: "a", name: "open", input: [:]).result([text("OK, make sure it is there")])]]
        for messages in [[message], [message, ["role": "assistant", "content": []], next]] {
            #expect(ChatRequest(messages, system: "s", tools: []).model == (isMade ? .maker : .quick))
        }
    }

    @Test func packedRequestsCanBeUnpacked() throws {
        let data = Data(String(repeating: "Jarvis ", count: 5_000).utf8), packed = try #require(data.gzipped())
        #expect(packed.count < data.count / 10 && packed.prefix(2) == Data([0x1f, 0x8b]))
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".gz")
        try packed.write(to: file)
        let unpack = Process(), pipe = Pipe()
        unpack.executableURL = URL(filePath: "/usr/bin/gzip"); unpack.arguments = ["-dc", file.path()]; unpack.standardOutput = pipe
        try unpack.run()
        #expect(try pipe.fileHandleForReading.readToEnd() == data)
    }
}
