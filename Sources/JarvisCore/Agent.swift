import Foundation

public struct HandsError: LocalizedError, Sendable, CustomStringConvertible {
    public let description: String
    public var errorDescription: String? { description }
    public init(_ description: String) { self.description = description }
}

/// What is on the screen when a request starts.
public struct ScreenState: Sendable {
    public let context: String
    public let screenshot: Data
    public init(context: String, screenshot: Data) {
        self.context = context
        self.screenshot = screenshot
    }
}

public enum ToolOutput: Sendable {
    case text(String)
    /// JPEG data.
    case image(Data)
}

/// The part of the Mac an agent can see and touch: the whole screen, or a single window in the background.
public protocol Hands: Sendable {
    func observe() async throws -> ScreenState
    func screenshot() async throws -> Data
    func perform(_ action: Action) async throws -> ToolOutput
}

/// For answering in a call: Claude gets only the words, never the screen, and nobody in the call can make the Mac do anything.
public struct NoHands: Hands {
    public init() {}
    public func observe() async throws -> ScreenState { ScreenState(context: "", screenshot: Data()) }
    public func screenshot() async throws -> Data { throw HandsError("Nothing can be seen here.") }
    public func perform(_ action: Action) async throws -> ToolOutput { throw HandsError("Nothing can be done here.") }
}

/// Turns what the user says into actions on the Mac, one streamed reply after another.
public actor Agent {
    public enum Event: Sendable, Equatable {
        case working
        case label(String)
        /// All written text of one reply so far. `message` counts replies, so a new number means a new reply. It is kept, never shown.
        case reply(message: Int, text: String, isComplete: Bool)
        /// What Claude chose to put on the screen with `say`.
        case shown(message: Int, text: String)
        /// A request that was carried out by opening what its words name: the same words can do it again without Claude.
        case learned(Habit)
        /// Claude decided that the words were not meant for it.
        case ignored
        case failed(String)
        case idle
    }

    private struct Turn {
        var results: [JSON]
        var stopReason: String?
    }

    private struct Words {
        let said: String
        let alreadyDone: String?

        func line(_ opening: String) -> String {
            "\(opening): \"\(said)\"" + (alreadyDone.map { "\n(The Mac already did this part: \($0))" } ?? "")
        }
    }

    private struct Exchange {
        let said: String
        var replied = ""
    }

    /// Stops a task that goes round in circles before it costs real money.
    static let maxSteps = 60
    private static let maxImages = 40
    private static let maxAttempts = 4
    private static let maxRecap = 6
    private static let staleAfter: Duration = .seconds(300)  // the prompt cache and the thread are gone by then
    private static let haltedText = "Not executed: an earlier computer action in this turn failed."
    private static let interruptedText = "Not executed: the user interrupted."

    private let client: ClaudeClient
    /// Asked before Claude, when there is one.
    private let express: CerebrasClient?
    private let hands: any Hands
    private let emit: @Sendable (Event) -> Void
    private var config: RequestConfig
    /// Who the words come from, as Claude is told.
    private let speaker: String

    private var conversation = Conversation()
    private var inbox: [Words] = []
    /// What the Mac did by itself since the last message, so that "undo that" makes sense to Claude.
    private var notes: [String] = []
    /// Tool results the model has not seen yet. They must open the next message.
    private var owed: [JSON] = []
    private var recap: [Exchange] = []
    private var lastActive = ContinuousClock.now
    private var replyCount = 0
    /// This turn's words and its steps, while they could still be kept as a habit.
    private var habit: Habit?
    private var running: Task<Void, Never>?

    public init(client: ClaudeClient, express: CerebrasClient? = nil, config: RequestConfig, hands: any Hands, speaker: String = "The user",
                emit: @escaping @Sendable (Event) -> Void) {
        self.client = client
        self.express = express
        self.config = config
        self.hands = hands
        self.speaker = speaker
        self.emit = emit
    }

    /// Loads the prompt into the service's cache and opens the connection, so the first request is not the slow one.
    public func warmUp() async throws {
        async let opened: Void? = express?.warmUp()
        try await client.send(config.warmUpBody())
        await opened
    }

    /// - Parameter alreadyDone: the part of the request the Mac carried out by itself as a head start.
    public func hear(_ words: String, alreadyDone: String? = nil) {
        inbox.append(Words(said: words, alreadyDone: alreadyDone))
        if running == nil { start() }
    }

    /// Tells Claude, with the next request, about something the Mac did without it. A helper may have read it on a page, so it cannot end its part of the message.
    public func note(_ event: String) { notes = (notes + [event.filter { !"<>".contains($0) }]).suffix(Self.maxRecap) }

    /// Stops the current action and reply at once, and forgets what was waiting. What was already done stays done.
    public func interrupt() {
        inbox = []
        running?.cancel()
    }

    public func settled() async {
        while let running { await running.value }
    }

    // MARK: - The loop

    private func start() { running = Task { await run() } }

    private func run() async {
        emit(.working)
        do {
            try await work()
        } catch {
            if !Task.isCancelled { emit(.failed(Self.explain(error))) }
        }
        lastActive = .now
        running = nil
        // "Wait, open Safari" can arrive while the interrupted work is still letting go.
        if inbox.isEmpty { emit(.idle) } else { start() }
    }

    private func work() async throws {
        startFreshIfStale()
        var content = try await opening(first: true), isNew = true
        for step in 1...Self.maxSteps {
            let turn = try await exchange(content, isNew: isNew)
            if turn.stopReason == "refusal" {
                forget()
                throw HandsError("Claude declined that request.")
            }
            owed = turn.results
            if owed.isEmpty, inbox.isEmpty {
                if let habit, !habit.uses.isEmpty { emit(.learned(habit)) }
                return
            }
            if step == Self.maxSteps { break }  // before taking words out of the inbox that nobody would hear
            let more = owed.isEmpty ? [] : takeInbox()
            if !more.isEmpty { habit = nil }  // the request changed on the way
            isNew = owed.isEmpty
            content = owed.isEmpty ? try await opening(first: false) : owed + more.map { Self.text($0.line("\(speaker) now says")) }
        }
        throw HandsError("This is taking too many steps, so I stopped. Say \"continue\" to go on.")
    }

    /// A message for a new request: what the user said, what is on screen, and any results still owed.
    private func opening(first isFirst: Bool) async throws -> [JSON] {
        let first = takeInbox()  // taken before anything can fail, so that a failure is not tried again for ever
        habit = nil
        let seen = try await hands.observe()
        try Task.checkCancellation()
        let words = first + takeInbox()
        if isFirst, words.count == 1, words[0].alreadyDone == nil { habit = Habit(words: words[0].said) }
        let done = notes.isEmpty ? nil : "<done_by_the_mac>\n\(notes.joined(separator: "\n"))\n</done_by_the_mac>"
        let screen = seen.context.isEmpty ? nil : "<screen>\n\(seen.context)\n</screen>"
        let lines = [recapText(), done, screen] + words.map { $0.line("\(speaker) says") }
        recap = (recap + words.map { Exchange(said: $0.said) }).suffix(Self.maxRecap)
        notes = []
        return owed + [Self.text(lines.compactMap { $0 }.joined(separator: "\n\n"))] + (seen.screenshot.isEmpty ? [] : [Self.image(seen.screenshot)])
    }

    private func takeInbox() -> [Words] {
        defer { inbox = [] }
        return inbox
    }

    // MARK: - One request and its actions

    /// `isNew`: the message brings a request, not only the results of the last reply.
    private func exchange(_ content: [JSON], isNew: Bool, attempt: Int = 1) async throws -> Turn {
        let message = JSON.object(["role": "user", "content": .array(content)]).encoded()
        let events: AsyncThrowingStream<StreamEvent, any Error>
        do {
            events = try await open(message)
        } catch {
            owed = Self.undelivered(content)
            throw error
        }
        replyCount += 1
        let number = replyCount
        var assembler = MessageAssembler()
        let (calls, feed) = AsyncStream<ToolUse>.makeStream()
        // Actions run while the rest of the reply is still arriving.
        async let performed = execute(calls)
        var problem: (any Error)?
        do {
            for try await event in events {
                switch assembler.apply(event) {
                case .text(let text): show(text, as: number, isComplete: false)
                case .tool(let use): feed.yield(use)
                case nil: break
                }
            }
        } catch {
            problem = error
        }
        feed.finish()
        if !assembler.isComplete { problem = problem ?? URLError(.networkConnectionLost) }
        if let problem, assembler.message == nil, !Task.isCancelled, let delay = delay(after: problem, attempt: attempt) {
            try await Task.sleep(for: delay)  // nothing has happened yet, so it can simply be asked again
            return try await exchange(content, isNew: isNew, attempt: attempt + 1)
        }
        show(assembler.text, as: number, isComplete: true)
        if isNew, assembler.toolUses.isEmpty {  // later on, a dash only means "done"
            // Nothing was done: either the words were not for Jarvis, or this is the answer and meant to be read.
            if Self.isSilence(assembler.text) { emit(.ignored) } else if !assembler.text.isEmpty { emit(.shown(message: number, text: assembler.text)) }
        }
        let outcome = await performed
        return try await settle(assembler, outcome, message: message, content: content, problem: problem)
    }

    private struct Outcome {
        var results: [String: JSON] = [:]
        var last: Action?
        var endsWithImage = false
        var failed = false
    }

    private func execute(_ calls: AsyncStream<ToolUse>) async -> Outcome {
        var outcome = Outcome()
        for await call in calls {
            guard !outcome.failed else {
                outcome.results[call.id] = call.result(.string(Self.haltedText), isError: true)
                continue
            }
            do {
                let action = try Action(call)
                let output = try await perform(action)
                if habit?.record(action, call) == false { habit = nil }
                outcome.results[call.id] = call.result(Self.content(output))
                if case .image = output { outcome.endsWithImage = true } else { outcome.endsWithImage = false }
                if action.changesScreen { outcome.last = action }
            } catch {
                habit = nil
                if Task.isCancelled { break }
                outcome.results[call.id] = call.result(.string(Self.explain(error)), isError: true)
                outcome.failed = true
            }
        }
        return outcome
    }

    private func perform(_ action: Action) async throws -> ToolOutput {
        switch action {
        case .task(let label): emit(.label(label))
        case .say(let text): say(text)
        case .remember(let fact):
            _ = try await hands.perform(action)
            say("Remembered: \(fact)")  // it is read again in every conversation, so the user has to know
        default: return try await hands.perform(action)
        }
        return .text("OK")
    }

    private func say(_ text: String) {
        replyCount += 1
        guard !text.isEmpty else { return }
        emit(.shown(message: replyCount, text: text))
    }

    /// Records the reply and turns the outcome into the results for the next message.
    private func settle(_ assembler: MessageAssembler, _ outcome: Outcome, message: Data, content: [JSON],
                        problem: (any Error)?) async throws -> Turn {
        let uses = assembler.toolUses
        let results = uses.map { outcome.results[$0.id] ?? $0.result(.string(Self.interruptedText), isError: true) }
        let images = content.filter { $0["type"] == "image" || $0["content"]?.array?.contains { $0["type"] == "image" } == true }
        let canContinue = assembler.isComplete && !assembler.usedFallback
        if let reply = assembler.message {
            conversation.commit(user: message, assistant: reply, id: canContinue ? assembler.id : nil, images: images.count)
            remember(assembler.text)
            owed = results  // from here on the conversation only goes on with them, whatever happens next
        } else if assembler.isComplete {
            conversation.commit(user: message, assistant: nil, id: nil, images: images.count)
            owed = []
        } else {
            owed = Self.undelivered(content)
        }
        try Task.checkCancellation()
        if let problem, assembler.message == nil { throw problem }
        return Turn(results: try await attachScreen(to: results, after: outcome), stopReason: assembler.stopReason)
    }

    /// What has to be sent again when a message got no answer. New words alone are not kept: the user is told and will repeat them.
    private static func undelivered(_ content: [JSON]) -> [JSON] {
        content.contains { $0["type"] == "tool_result" } ? content.filter { $0["type"] != "image" } : []
    }

    /// Adds a fresh picture when the model would otherwise have to ask for one, which saves a round trip.
    private func attachScreen(to results: [JSON], after outcome: Outcome) async throws -> [JSON] {
        guard let last = outcome.last, !outcome.endsWithImage, var final = results.last?.object else { return results }
        let picture: JSON
        do {
            try await Task.sleep(for: last.settlingTime)
            picture = Self.image(try await hands.screenshot())
        } catch {
            try Task.checkCancellation()
            return results  // Claude can ask for a picture itself and is then told what is wrong
        }
        // A failed result may only hold text, so there the picture follows it instead.
        guard final["is_error"] == nil else { return results + [picture] }
        final["content"] = .array((final["content"]?.array ?? []) + [picture])
        return results.dropLast() + [.object(final)]
    }

    // MARK: - Sending

    private func open(_ message: Data) async throws -> AsyncThrowingStream<StreamEvent, any Error> {
        // Its replies have no id, so they end Claude's thread and Claude gets the whole conversation when its turn comes.
        if let express, let events = await express.stream(try conversation.everything(with: message), config) { return events }
        var attempt = 0
        while true {
            let request = conversation.request(config, sending: message)
            do {
                return try await client.stream(request.body, betas: request.betas)
            } catch {
                if let error = error as? APIError {
                    if conversation.recover(from: error.code) { continue }
                    if error.status == 429 && config.fast {
                        config.fast = false  // fast mode has its own, smaller limit; the rest of the session runs at normal speed
                        continue
                    }
                }
                attempt += 1
                guard let delay = delay(after: error, attempt: attempt) else { throw error }
                try await Task.sleep(for: delay)
            }
        }
    }

    /// How long to wait before trying again, or nil when that would be no use.
    private func delay(after error: any Error, attempt: Int) -> Duration? {
        guard attempt < Self.maxAttempts else { return nil }
        let longestWait = 20.0
        let standard = client.retryDelay * (1 << (attempt - 1))
        switch error {
        case is ChatReply.Broken: return .zero  // another service is asked now
        case let error as APIError where error.isRetryable: return error.retryAfter.map { .seconds(min(max($0, 0), longestWait)) } ?? standard
        case let error as URLError where error.code != .cancelled && error.code != .notConnectedToInternet: return standard
        default: return nil
        }
    }

    // MARK: - Memory of the conversation

    private func startFreshIfStale() {
        guard !conversation.isEmpty else { return }
        if ContinuousClock.now - lastActive > Self.staleAfter || conversation.imageCount > Self.maxImages { forget() }
    }

    /// Starts an empty conversation. The recap carries over what was said.
    private func forget() {
        conversation = Conversation()
        owed = []
    }

    private func recapText() -> String? {
        guard conversation.isEmpty, !recap.isEmpty else { return nil }
        let lines = recap.map { "User: \($0.said)" + ($0.replied.isEmpty ? "" : "\nYou: \($0.replied)") }
        return "<earlier>\n\(lines.joined(separator: "\n"))\n</earlier>"
    }

    private func remember(_ reply: String) {
        guard !reply.isEmpty, !recap.isEmpty else { return }
        recap[recap.count - 1].replied = reply
    }

    private func show(_ text: String, as number: Int, isComplete: Bool) {
        guard !text.isEmpty, !Self.isSilence(text) else { return }
        emit(.reply(message: number, text: text, isComplete: isComplete))
    }

    /// A lone dash is how the model says "that was not for me".
    private static func isSilence(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines) == "-" }

    // MARK: - Pieces

    private static func text(_ value: String) -> JSON { ["type": "text", "text": .string(value)] }

    private static func image(_ jpeg: Data) -> JSON {
        ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(jpeg.base64EncodedString())]]
    }

    private static func content(_ output: ToolOutput) -> JSON {
        switch output {
        case .text(let value): [text(value)]
        case .image(let jpeg): [image(jpeg)]
        }
    }

    private static func explain(_ error: any Error) -> String {
        switch error {
        case let error as APIError: error.explanation
        case is URLError: "I can't reach Claude. Check the internet connection."
        default: String(describing: error)
        }
    }
}
