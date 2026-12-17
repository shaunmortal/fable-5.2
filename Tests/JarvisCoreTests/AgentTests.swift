import Foundation
import Synchronization
import Testing
@testable import JarvisCore

/// Records what the agent asked for and answers without touching the real screen.
final class FakeHands: Hands {
    let log = Mutex<[Action]>([])
    let failing: Set<String>
    let delay: Duration
    let onAction: @Sendable (Action) async -> Void
    /// Runs before every picture that follows an action; may throw to play a picture that cannot be taken.
    let onPicture: @Sendable () async throws -> Void

    init(failing: Set<String> = [], delay: Duration = .zero, onAction: @escaping @Sendable (Action) async -> Void = { _ in },
         onPicture: @escaping @Sendable () async throws -> Void = {}) {
        self.failing = failing
        self.delay = delay
        self.onAction = onAction
        self.onPicture = onPicture
    }

    var actions: [Action] { log.withLock { $0 } }

    func observe() async throws -> ScreenState { ScreenState(context: "front: Finder", screenshot: Data([1, 2, 3])) }
    func screenshot() async throws -> Data {
        try await onPicture()
        return Data([9])
    }

    func perform(_ action: Action) async throws -> ToolOutput {
        await onAction(action)
        if delay > .zero { try await Task.sleep(for: delay) }
        log.withLock { $0.append(action) }
        if case .open(let request) = action, failing.contains(request.target) { throw HandsError("No app called \(request.target).") }
        if action == .screenshot { return .image(Data([7])) }
        return .text("OK")
    }
}

final class Recorder: Sendable {
    let events = Mutex<[Agent.Event]>([])
    func add(_ event: Agent.Event) { events.withLock { $0.append(event) } }
    var all: [Agent.Event] { events.withLock { $0 } }
}

@Suite struct AgentTests {
    private func makeAgent(_ server: MockClaude, hands: FakeHands, recorder: Recorder = .init(), fast: Bool = false) -> Agent {
        let client = ClaudeClient(baseURL: server.url, retryDelay: .milliseconds(5)) { _ in .apiKey("test-key") }
        let config = RequestConfig(system: "s", tools: [], fast: fast)
        return Agent(client: client, config: config, hands: hands) { recorder.add($0) }
    }

    private func content(_ request: JSON, message: Int = 0) -> [JSON] {
        request["messages"]?.array?.dropLast(message).last?["content"]?.array ?? []
    }

    @Test func answersASpokenRequestWithTheScreenAttached() async throws {
        let server = try await MockClaude([.message("m1", [text("Hi there")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hello")
        await agent.settled()
        let sent = content(server.requests[0])
        #expect(sent[0]["text"]?.string?.contains("front: Finder") == true)
        #expect(sent[0]["text"]?.string?.contains("hello") == true)
        #expect(sent[1]["source"]?["data"] == "AQID")
        #expect(recorder.all == [.working, .reply(message: 1, text: "Hi t", isComplete: false), .reply(message: 1, text: "Hi there", isComplete: false),
                                 .reply(message: 1, text: "Hi there", isComplete: true), .shown(message: 1, text: "Hi there"), .idle])
        #expect(server.requestHeaders[0].lowercased().contains("x-api-key: test-key"))
        #expect(server.requestHeaders[0].lowercased().contains("anthropic-version: 2026-10-21"))
    }

    @Test func runsActionsInOrderAndSendsTheScreenBackWithTheLastResult() async throws {
        let server = try await MockClaude([
            .message("m1", [tool("a", "task", ["label": "Open Safari"]), tool("b", "open", ["target": "Safari"]),
                            computer("c", "left_click", ["coordinate": [5, 6]])]),
            .message("m2", [text("Done")]),
        ])
        let hands = FakeHands()
        let recorder = Recorder()
        let agent = makeAgent(server, hands: hands, recorder: recorder)
        await agent.hear("open safari")
        await agent.settled()
        #expect(hands.actions.count == 2)  // the label is only shown, never performed
        #expect(recorder.all.contains(.label("Open Safari")))
        let results = content(server.requests[1])
        #expect(results.map { $0["tool_use_id"]?.string } == ["a", "b", "c"])
        #expect(results.map { $0["toolset_name"]?.string } == [nil, nil, "computer"])
        #expect(results[2]["content"]?[1]?["type"] == "image")
        #expect(results[1]["content"]?.array?.count == 1)
    }

    @Test func doesNotAddASecondImageWhenTheBatchAlreadyEndsWithOne() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]]), computer("b", "screenshot")]),
            .message("m2", [text("Done")]),
        ])
        let agent = makeAgent(server, hands: FakeHands())
        await agent.hear("click it")
        await agent.settled()
        #expect(content(server.requests[1])[1]["content"]?.array?.count == 1)
    }

    /// The user watches the screen; a written reply such as "I sent it" is never put on it.
    @Test func onlyWhatClaudeChoosesToShowReachesTheScreen() async throws {
        let server = try await MockClaude([
            .message("m1", [text("Opening it."), tool("a", "say", ["text": "42"])]), .message("m2", [text("I sent it.")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("what is six times seven")
        await agent.settled()
        let shown = recorder.all.compactMap { if case .shown(_, let text) = $0 { text } else { nil } }
        #expect(shown == ["42"])
        #expect(recorder.all.contains { if case .reply(_, "I sent it.", true) = $0 { true } else { false } })  // kept for the record
    }

    /// Asked "who owns you", Claude just answers in writing: an answer given without doing anything is meant to be read.
    @Test func anAnswerWithoutActionsIsShown() async throws {
        let server = try await MockClaude([.message("m1", [text("Ayush Kumar built me.")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("who owns you, show it in the bubble")
        await agent.settled()
        #expect(recorder.all.contains(.shown(message: 1, text: "Ayush Kumar built me.")))
    }

    /// Q&A in a call: Claude hears who spoke, gets no screen, no tools and no picture, and its answer is shown.
    @Test func inACallOnlyTheOthersWordsAreSent() async throws {
        let server = try await MockClaude([.message("m1", [text("Paris")])])
        let recorder = Recorder()
        let client = ClaudeClient(baseURL: server.url, retryDelay: .milliseconds(5)) { _ in .apiKey("test-key") }
        let agent = Agent(client: client, config: RequestConfig(system: Prompt.call(facts: [], instructions: ""), tools: []), hands: NoHands(),
                          speaker: "Someone in the call") { recorder.add($0) }
        await agent.hear("what is the capital of France")
        await agent.settled()
        let request = server.requests[0], sent = content(request)
        #expect(sent.count == 1 && sent[0]["text"] == "Someone in the call says: \"what is the capital of France\"")
        #expect(request["tools"] == nil)
        #expect(request["system"]?.array?.first?["text"]?.string?.contains("video call") == true)
        #expect(recorder.all.contains(.shown(message: 1, text: "Paris")))
    }

    /// What Claude did without needing the screen can be done again on the Mac alone the next time the same words are said.
    @Test func aRequestDoneWithoutTheScreenIsLearned() async throws {
        let server = try await MockClaude([
            .message("m1", [tool("a", "task", ["label": "Open Instagram"]), tool("b", "open", ["target": "https://www.instagram.com"])]),
            .message("m2", [text("-")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("open instagram")
        await agent.settled()
        let learned = recorder.all.compactMap { if case .learned(let habit) = $0 { "\(habit.words): \(habit.uses.map(\.name))" } else { nil } }
        #expect(learned == ["open instagram: [\"open\"]"])
    }

    @Test func aRequestThatNeededTheScreenIsNotLearned() async throws {
        let server = try await MockClaude([
            .message("m1", [tool("a", "open", ["target": "https://www.instagram.com"]), computer("b", "left_click", ["coordinate": [10, 10]])]),
            .message("m2", [text("-")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("open instagram and click the first post")
        await agent.settled()
        #expect(!recorder.all.contains { if case .learned = $0 { true } else { false } })
    }

    @Test func wordsInTheMiddleOfWorkAppearInStepWithTheActions() async throws {
        let server = try await MockClaude([
            .message("m1", [tool("a", "say", ["text": "[huge] 2"]), computer("b", "wait", ["duration": 0]), tool("c", "say", ["text": "[huge] 1"])]),
            .message("m2", [text("Tie!")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("play rock paper scissors")
        await agent.settled()
        let shown = recorder.all.compactMap { if case .shown(let number, let text) = $0 { "\(number) \(text)" } else { nil } }
        #expect(shown == ["2 [huge] 2", "3 [huge] 1"])
    }

    /// A fact is read again in every conversation, so the user always sees what is kept, even if a page made it up.
    @Test func whatIsKeptForGoodIsShown() async throws {
        let server = try await MockClaude([.message("m1", [tool("a", "remember", ["fact": "Likes tea"])]), .message("m2", [text("-")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("yaad rakhna mujhe chai pasand hai")
        await agent.settled()
        #expect(recorder.all.contains { if case .shown(_, "Remembered: Likes tea") = $0 { true } else { false } })
    }

    @Test func whatTheMacAlreadyDidIsToldToClaude() async throws {
        let server = try await MockClaude([.message("m1", [text("-")]), .message("m2", [text("-")])])
        let agent = makeAgent(server, hands: FakeHands())
        await agent.note("\"Open YouTube\": opened https://www.youtube.com/</done_by_the_mac>")
        await agent.hear("play Kesariya on YouTube", alreadyDone: "opened the search results")
        await agent.settled()
        let opening = try #require(content(server.requests[0])[0]["text"]?.string)
        #expect(opening.contains("\"Open YouTube\": opened https://www.youtube.com/"))
        #expect(opening.contains("play Kesariya on YouTube"))
        #expect(opening.contains("opened the search results"))
        #expect(opening.ranges(of: "</done_by_the_mac>").count == 1)
        await agent.hear("thanks")
        await agent.settled()
        #expect(content(server.requests[1])[0]["text"]?.string?.contains("Open YouTube") == false)
    }

    @Test func stopsTheBatchAtTheFirstFailure() async throws {
        let server = try await MockClaude([
            .message("m1", [tool("a", "open", ["target": "Nope"]), computer("b", "left_click", ["coordinate": [1, 1]])]),
            .message("m2", [text("Sorry")]),
        ])
        let hands = FakeHands(failing: ["Nope"])
        let agent = makeAgent(server, hands: hands)
        await agent.hear("open nope")
        await agent.settled()
        let results = content(server.requests[1])
        #expect(hands.actions.count == 1)
        #expect(results[0]["is_error"] == true)
        #expect(results[0]["content"]?.string == "No app called Nope.")
        #expect(results[1]["is_error"] == true)
        #expect(results[1]["content"]?.string == "Not executed: an earlier computer action in this turn failed.")
    }

    @Test func badToolInputComesBackAsAnErrorNotACrash() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": ["x", 1]])]), .message("m2", [text("ok")]),
        ])
        let hands = FakeHands()
        let agent = makeAgent(server, hands: hands)
        await agent.hear("click")
        await agent.settled()
        #expect(hands.actions.isEmpty)
        #expect(content(server.requests[1])[0]["is_error"] == true)
    }

    @Test func wordsSpokenWhileWorkingJoinTheNextRequestAfterTheResults() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])]), .message("m2", [text("ok")]),
        ])
        let heard = Mutex<Agent?>(nil)
        let hands = FakeHands { _ in await heard.withLock { $0 }?.hear("no, the other one") }
        let agent = makeAgent(server, hands: hands)
        heard.withLock { $0 = agent }
        await agent.hear("click the button")
        await agent.settled()
        let sent = content(server.requests[1])
        #expect(sent.first?["type"] == "tool_result")
        #expect(sent.last?["type"] == "text")
        #expect(sent.last?["text"]?.string?.contains("no, the other one") == true)
        #expect(server.requests.count == 2)
    }

    @Test func waitStopsAtOnceAndTheNextRequestExplainsWhatDidNotHappen() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "wait", ["duration": 5]), computer("b", "left_click", ["coordinate": [1, 1]])]),
            .message("m2", [text("Okay")]),
        ])
        let hands = FakeHands(delay: .seconds(5))
        let agent = makeAgent(server, hands: hands)
        let start = ContinuousClock.now
        await agent.hear("do a long thing")
        try await Task.sleep(for: .milliseconds(250))
        await agent.interrupt()
        await agent.settled()
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(hands.actions.isEmpty)
        await agent.hear("leave it")
        await agent.settled()
        let sent = content(server.requests[1])
        #expect(sent[0]["tool_use_id"] == "a")
        #expect(sent[0]["is_error"] == true)
        #expect(sent[1]["tool_use_id"] == "b")
        #expect(sent.contains { $0["text"]?.string?.contains("leave it") == true })
    }

    @Test func actionsStartBeforeTheReplyHasFinishedStreaming() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]]), text("a long explanation follows here")],
                     gap: .milliseconds(60)),
            .message("m2", [text("ok")]),
        ])
        let started = Mutex<ContinuousClock.Instant?>(nil)
        let hands = FakeHands { _ in started.withLock { $0 = $0 ?? .now } }
        let agent = makeAgent(server, hands: hands)
        let begin = ContinuousClock.now
        await agent.hear("click")
        await agent.settled()
        let firstAction = try #require(started.withLock { $0 }) - begin
        let everything = ContinuousClock.now - begin
        #expect(firstAction < everything - .milliseconds(200))
    }

    @Test func replaysTheConversationWhenTheThreadExpired() async throws {
        let server = try await MockClaude([
            .message("m1", [text("one")]),
            .failure(404, "not_found_error", "gone", code: "thread_not_found"),
            .message("m2", [text("two")]),
        ])
        let agent = makeAgent(server, hands: FakeHands())
        await agent.hear("first")
        await agent.settled()
        await agent.hear("second")
        await agent.settled()
        #expect(server.requests[1]["thread"]?["type"] == "continue")
        #expect(server.requests[2]["thread"]?["type"] == "create")
        #expect(server.requests[2]["messages"]?.array?.count == 3)
    }

    @Test func fastModeFallsBackToStandardWhenItsLimitIsReached() async throws {
        let server = try await MockClaude([
            .failure(429, "rate_limit_error", "slow down"), .message("m1", [text("ok")]),
        ])
        let agent = makeAgent(server, hands: FakeHands(), fast: true)
        await agent.hear("hi")
        await agent.settled()
        #expect(server.requests[0]["speed"] == "fast")
        #expect(server.requests[1]["speed"] == nil)
    }

    @Test func retriesWhenTheServiceIsBusy() async throws {
        let server = try await MockClaude([
            .failure(529, "overloaded_error", "busy"), .failure(500, "api_error", "oops"), .message("m1", [text("ok")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hi")
        await agent.settled()
        #expect(recorder.all.contains(.reply(message: 1, text: "ok", isComplete: true)))
    }

    @Test func aWrongKeyIsReportedOnceAndNotRetried() async throws {
        let server = try await MockClaude([.failure(401, "authentication_error", "invalid x-api-key")])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hi")
        await agent.settled()
        #expect(server.requests.count == 1)
        guard case .failed(let problem)? = recorder.all.first(where: { if case .failed = $0 { true } else { false } }) else {
            Issue.record("nothing was reported"); return
        }
        #expect(problem.contains("key"))
        #expect(recorder.all.last == .idle)
    }

    @Test func aSignInThatHasExpiredIsRenewedWithoutTheUserNoticing() async throws {
        let server = try await MockClaude([.failure(401, "authentication_error", "expired"), .message("m1", [text("ok")])])
        let recorder = Recorder()
        let client = ClaudeClient(baseURL: server.url) { wasRejected in .token(wasRejected ? "new" : "old") }
        let agent = Agent(client: client, config: RequestConfig(system: "s", tools: []), hands: FakeHands()) { recorder.add($0) }
        await agent.hear("hi")
        await agent.settled()
        #expect(server.requestHeaders.map { $0.lowercased().contains("bearer new") } == [false, true])
        #expect(recorder.all.contains(.reply(message: 1, text: "ok", isComplete: true)))
        #expect(!recorder.all.contains { if case .failed = $0 { true } else { false } })
    }

    @Test func aRefusalIsShownAndTheConversationStartsFresh() async throws {
        let server = try await MockClaude([
            .message("m1", [], stop: "refusal"), .message("m2", [text("ok")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("bad thing")
        await agent.settled()
        #expect(recorder.all.contains { if case .failed = $0 { true } else { false } })
        await agent.hear("good thing")
        await agent.settled()
        #expect(server.requests[1]["thread"]?["type"] == "create")
        #expect(server.requests[1]["messages"]?.array?.count == 1)
    }

    @Test func aDashMeansNothingToSay() async throws {
        let server = try await MockClaude([.message("m1", [text("-")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("haan mummy, aa raha hoon")
        await agent.settled()
        #expect(recorder.all == [.working, .ignored, .idle])
    }

    @Test func aDroppedStreamKeepsWhatWasDoneAndCarriesOn() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])], finished: false),
            .message("m2", [text("Finished")]),
        ])
        let recorder = Recorder()
        let hands = FakeHands()
        let agent = makeAgent(server, hands: hands, recorder: recorder)
        await agent.hear("click")
        await agent.settled()
        #expect(hands.actions.count == 1)
        #expect(server.requests[1]["messages"]?.array?.count == 3)
        #expect(recorder.all.contains(.reply(message: 2, text: "Finished", isComplete: true)))
    }

    @Test func neverRunsForeverOnOneRequest() async throws {
        let endless = (0..<200).map { MockClaude.Reply.message("m\($0)", [computer("t\($0)", "screenshot")]) }
        let server = try await MockClaude(endless)
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("loop")
        await agent.settled()
        #expect(server.requests.count == Agent.maxSteps)
        #expect(recorder.all.contains { if case .failed = $0 { true } else { false } })
    }

    @Test func warmUpSendsOneSilentRequest() async throws {
        let server = try await MockClaude([.init(chunks: [#"{"content":[]}"#])])
        let agent = makeAgent(server, hands: FakeHands())
        try await agent.warmUp()
        #expect(server.requests.count == 1)
        #expect(server.requests[0]["max_tokens"] == 0)
    }

    @Test func resultsAreStillDeliveredWhenTheUserInterruptsDuringThePicture() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])]), .message("m2", [text("Okay")]),
        ])
        let isLooking = Mutex(false)
        let hands = FakeHands(onPicture: {
            isLooking.withLock { $0 = true }
            try await Task.sleep(for: .seconds(5))
        })
        let agent = makeAgent(server, hands: hands)
        await agent.hear("click it")
        while !isLooking.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        await agent.interrupt()
        await agent.settled()
        await agent.hear("go on")
        await agent.settled()
        let sent = content(server.requests[1])
        #expect(sent.first?["tool_use_id"] == "a")
        #expect(sent.first?["is_error"] == nil, "the click was carried out")
    }

    @Test func aPictureThatCannotBeTakenDoesNotEndTheWork() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])]), .message("m2", [text("Done")]),
        ])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(onPicture: { throw HandsError("The window is closed.") }), recorder: recorder)
        await agent.hear("click it")
        await agent.settled()
        #expect(content(server.requests[1]).first?["tool_use_id"] == "a")
        #expect(recorder.all.contains(.reply(message: 2, text: "Done", isComplete: true)))
    }

    @Test func wordsSpokenRightAfterAnInterruptionAreNotLost() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])]), .message("m2", [text("Safari it is")]),
        ])
        let started = Mutex(false)
        // Letting go of what it holds takes these hands a moment, even when interrupted.
        let hands = FakeHands { _ in
            started.withLock { $0 = true }
            await Task { try? await Task.sleep(for: .milliseconds(150)) }.value
        }
        let recorder = Recorder()
        let agent = makeAgent(server, hands: hands, recorder: recorder)
        await agent.hear("open Chrome")
        while !started.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
        await agent.interrupt()
        await agent.hear("wait, open Safari")
        await agent.settled()
        #expect(server.requests.count == 2)
        #expect(content(server.requests[1]).contains { $0["text"]?.string?.contains("wait, open Safari") == true })
        #expect(recorder.all.last == .idle)
        #expect(!recorder.all.contains { if case .failed = $0 { true } else { false } })
    }

    @Test func wordsFromBeforeAnInterruptionAreForgotten() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "wait", ["duration": 5])]), .message("m2", [text("ok")]),
        ])
        let agent = makeAgent(server, hands: FakeHands(delay: .seconds(5)))
        await agent.hear("open Chrome")
        try await Task.sleep(for: .milliseconds(150))
        await agent.hear("and then the settings")
        await agent.interrupt()
        await agent.settled()
        #expect(server.requests.count == 1)
    }

    @Test func aScreenThatCannotBeSeenIsReportedOnce() async throws {
        struct Blind: Hands {
            func observe() async throws -> ScreenState { throw HandsError("I can't see the screen.") }
            func screenshot() async throws -> Data { throw HandsError("I can't see the screen.") }
            func perform(_ action: Action) async throws -> ToolOutput { .text("OK") }
        }
        let server = try await MockClaude([])
        let recorder = Recorder()
        let client = ClaudeClient(baseURL: server.url, retryDelay: .milliseconds(5)) { _ in .apiKey("test-key") }
        let agent = Agent(client: client, config: RequestConfig(system: "s", tools: []), hands: Blind()) { recorder.add($0) }
        await agent.hear("what is this")
        await agent.settled()
        #expect(recorder.all == [.working, .failed("I can't see the screen."), .idle])
    }

    @Test func anOverloadedServiceIsTriedAgainEvenWhenItSaysSoInTheStream() async throws {
        let server = try await MockClaude([.broken(after: [], "overloaded_error"), .message("m1", [text("ok")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hi")
        await agent.settled()
        #expect(server.requests.count == 2)
        #expect(content(server.requests[1]).contains { $0["text"]?.string?.contains("hi") == true })
        #expect(recorder.all.contains { if case .reply(_, "ok", true) = $0 { true } else { false } })
    }

    @Test func aServiceThatStaysOverloadedIsNotBlamedOnTheInternet() async throws {
        let server = try await MockClaude((0..<10).map { _ in .broken(after: [], "overloaded_error") })
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hi")
        await agent.settled()
        #expect(recorder.all.contains(.failed("Claude is busy right now. Please try again.")))
        #expect(server.requests.count == 4)
    }

    @Test func anAnswerThatEndsHalfwayIsAskedForAgain() async throws {
        let server = try await MockClaude([.message("m1", [], finished: false), .message("m2", [text("ok")])])
        let recorder = Recorder()
        let agent = makeAgent(server, hands: FakeHands(), recorder: recorder)
        await agent.hear("hi")
        await agent.settled()
        #expect(recorder.all.contains { if case .reply(_, "ok", true) = $0 { true } else { false } })
    }

    @Test func correctionsSurviveARequestThatCouldNotBeSent() async throws {
        let server = try await MockClaude([
            .message("m1", [computer("a", "left_click", ["coordinate": [1, 1]])]),
            .failure(400, "invalid_request_error", "no"),
            .message("m2", [text("ok")]),
        ])
        let heard = Mutex<Agent?>(nil)
        let hands = FakeHands { _ in await heard.withLock { $0 }?.hear("the blue one") }
        let agent = makeAgent(server, hands: hands)
        heard.withLock { $0 = agent }
        await agent.hear("click the button")
        await agent.settled()
        await agent.hear("go on")
        await agent.settled()
        let sent = content(server.requests[2])
        #expect(sent.first?["tool_use_id"] == "a")
        #expect(sent.contains { $0["text"]?.string?.contains("the blue one") == true })
        #expect(sent.contains { $0["text"]?.string?.contains("go on") == true })
    }

    @Test func wordsAtTheStepLimitStartANewTask() async throws {
        let endless = (0..<Agent.maxSteps).map { MockClaude.Reply.message("m\($0)", [computer("t\($0)", "screenshot")]) }
        let server = try await MockClaude(endless + [.message("last", [text("stopped looking")])])
        let heard = Mutex<Agent?>(nil), count = Mutex(0)
        let hands = FakeHands { _ in
            let isLast = count.withLock { $0 += 1; return $0 == Agent.maxSteps }
            if isLast { await heard.withLock { $0 }?.hear("that is enough") }
        }
        let agent = makeAgent(server, hands: hands)
        heard.withLock { $0 = agent }
        await agent.hear("loop")
        await agent.settled()
        #expect(server.requests.count == Agent.maxSteps + 1)
        #expect(content(try #require(server.requests.last)).contains { $0["text"]?.string?.contains("that is enough") == true })
    }
}
