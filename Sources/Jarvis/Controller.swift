import AppKit
import AVFoundation
import JarvisCore
import JarvisMac
import Observation
import os

/// Connects what the user says with what happens. Simple commands run on the Mac at once, the rest goes to Claude.
@Observable final class Controller {
    /// Everything that lives from opening Jarvis until it is stopped.
    private struct Session {
        let ears: Ears
        let agent: Agent
        let hands: MacHands
        var tasks: [Task<Void, Never>] = []
        var helpers: [Overlay.Writer: Agent] = [:]
        /// Set from the moment the microphone is asked for.
        var listening: Task<Void, Never>?
    }

    private static let log = Logger(subsystem: "Jarvis", category: "speed")
    /// What the user said counts as permission for this long, or for as long as the work on it takes.
    private static let speechMemory: Duration = .seconds(90), speechCount = 3
    private static let undoMemory: Duration = .seconds(120)
    private static let doneTime: Duration = .milliseconds(1200)
    private static let cacheLife: Duration = .seconds(270), keepWarmFor: Duration = .seconds(1800)
    /// After this long without a word to Claude the connection may have been closed, and opening it again takes several round trips.
    private static let connectionRest: Duration = .seconds(15)
    /// What opens pages stays awake at least this long.
    private static let wakefulness: Duration = .seconds(20)

    private(set) var isOpen = false
    /// Q&A in a call: Jarvis hears the others through the Mac's speakers instead of the user, and only writes answers for the user.
    private(set) var answersCall = false
    private(set) var transcript = Transcript()
    var isShortcutTaken = false
    @ObservationIgnored var onShortcutChange: () -> Void = {}

    @ObservationIgnored let credentials = Credentials()
    @ObservationIgnored let memory = Memory(file: Preferences.memoryFile)
    @ObservationIgnored let habits = Habits(file: Preferences.habitsFile)
    @ObservationIgnored private let camera = Camera()
    @ObservationIgnored private let overlay = Overlay()
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var index = AppIndex.scan()
    /// What the user said to Jarvis lately.
    @ObservationIgnored private var recent: [(words: String, at: ContinuousClock.Instant)] = []
    @ObservationIgnored private var lastStop = ContinuousClock.now
    /// The sentence that is being spoken, as far as it is known.
    @ObservationIgnored private var hearing = ""
    @ObservationIgnored private var lastContact = ContinuousClock.now - .seconds(3600)
    /// A habit being repeated.
    @ObservationIgnored private var replaying: Task<Void, Never>?
    @ObservationIgnored private var lastWork: ContinuousClock.Instant?
    @ObservationIgnored private var lastWakeUp: ContinuousClock.Instant?
    /// Switches the last session's microphone off. The next one waits for it, because two at a time get in each other's way.
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// Takes back the last window change the Mac made by itself.
    /// Puts back what the last quick command did to a window, and when that command was given.
    @ObservationIgnored private var undo: (run: @Sendable () async throws -> Void, since: ContinuousClock.Instant)?
    /// The last quick command about a window, maybe still at work.
    @ObservationIgnored private var arranging: Task<Void, Never>?
    @ObservationIgnored private var notices = 0

    init() {
        overlay.onSubmit = { [weak self] in self?.take($0) }
        overlay.onStop = { [weak self] in self?.close() }
        Task.detached {
            Ears.prepareMicrophone()
            await Ears.warmUp(Preferences.language)
        }
    }

    // MARK: - Opening and closing

    func toggle() {
        if session?.listening != nil { close() } else { open(listeningTo: .microphone) }
    }

    /// Starts or ends Q&A in a call. Whatever Jarvis was doing stops.
    func toggleCallAnswers() {
        let answering = !answersCall
        close()
        guard answering else { return }
        answersCall = true
        open(listeningTo: .speakers)
    }

    /// - Parameter source: nil to only take what the user types, without the microphone.
    func open(listeningTo source: SoundSource?) {
        if session == nil { start() }
        guard let source, let ears = session?.ears, session?.listening == nil else { return }
        session?.listening = Task { await listen(with: ears, to: source) }
    }

    private func start() {
        isOpen = true
        overlay.open()
        overlay.status.answersCall = answersCall
        let names = index.names
        let (sounds, soundFeed) = AsyncStream<Ears.Event>.makeStream()
        let ears = Ears { QuickCommand($0, apps: names) != nil } report: { soundFeed.yield($0) }
        let (agent, hands, events) = makeAgent(for: nil, answeringCall: answersCall)
        session = Session(ears: ears, agent: agent, hands: hands, tasks: [
            Task { for await event in sounds { handle(event, from: ears) } },
            Task { for await event in events { handle(event, from: Overlay.assistant, hands) } },
            Task { await prepare() },
            Task { await keepWarm(agent) },
        ])
    }

    func close() {
        guard let session else { return }
        self.session = nil
        isOpen = false
        answersCall = false
        lastStop = .now
        recent = []
        (session.tasks + [session.listening].compactMap { $0 }).forEach { $0.cancel() }
        overlay.close()
        Task { for agent in [session.agent] + session.helpers.values { await agent.interrupt() } }
        closing = Task {
            await session.ears.stop()
            guard self.session == nil else { return }  // opened again already, with a microphone of its own
            Task.detached { Ears.prepareMicrophone() }
        }
        Task.detached { Element.restWebContent() }
    }

    private func listen(with ears: Ears, to source: SoundSource) async {
        if case .microphone = source, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            return stopListening(with: ears, "Jarvis may not use the microphone. Allow it under System Settings > Privacy & Security > Microphone, or type to it.")
        }
        if case .speakers = source, !CGPreflightScreenCaptureAccess() {
            return stopListening(with: ears, "To hear the call, Jarvis needs System Settings > Privacy & Security > Screen & System Audio Recording.")
        }
        await closing?.value
        do {
            // Jarvis may have been closed while the user was still deciding about the microphone.
            guard session?.ears === ears else { return }
            try await ears.start(Preferences.language, names: ["YouTube", "Jarvis", "kholo", "karo", "band"] + index.userInstalled, source: source)
            if session?.ears === ears { overlay.status.isListening = true } else { await ears.stop() }
        } catch {
            stopListening(with: ears, error.localizedDescription)
        }
    }

    /// Does nothing when Jarvis was closed or opened again in the meantime.
    private func stopListening(with ears: Ears, _ reason: String) {
        guard session?.ears === ears else { return }
        session?.listening = nil
        overlay.status.isListening = false
        notify(reason)
    }

    /// Does the slow first steps before the user needs them.
    private func prepare() async {
        wakeOpener()
        index = await Task.detached { AppIndex.scan() }.value
        if let display = Windows.displays().first { await camera.warmUp(display) }
    }

    /// Keeps the prompt in the service's cache, which forgets it after five minutes. Costs a fraction of a cent each time.
    private func keepWarm(_ agent: Agent) async {
        let started = ContinuousClock.now
        while !Task.isCancelled {
            if ContinuousClock.now - (recent.last?.at ?? started) < Self.keepWarmFor {
                lastContact = .now
                do { try await agent.warmUp() } catch { Self.log.info("Warming up failed: \(String(describing: type(of: error)))") }
            }
            try? await Task.sleep(for: Self.cacheLife)
        }
    }

    /// Opens the connection to Claude while the user is still talking, so that their request does not wait for it.
    /// It is the cache warm-up, which costs a fraction of a cent.
    private func openLine() {
        guard let agent = session?.agent, !overlay.status.isWorking,
              ContinuousClock.now - lastContact > Self.connectionRest else { return }
        lastContact = .now
        Task { do { try await agent.warmUp() } catch { Self.log.info("Opening the line failed: \(String(describing: type(of: error)))") } }
    }

    func startNewChat() {
        transcript.startNew()
        guard session != nil else { return }
        let wasListening = session?.listening != nil, wasAnswering = answersCall
        close()
        answersCall = wasAnswering
        open(listeningTo: wasListening ? (wasAnswering ? .speakers : .microphone) : nil)
    }

    func displaysChanged() {
        Task { await camera.reset() }
        overlay.refit()
    }

    // MARK: - Agents

    /// - Parameter answeringCall: Q&A in a call. Claude then gets neither the screen nor any tool, only the others' words.
    private func makeAgent(for job: BackgroundJob?, in window: WindowInfo? = nil, answeringCall: Bool = false) -> (Agent, MacHands, AsyncStream<Agent.Event>) {
        let hands = MacHands(scope: window.map(MacHands.Scope.window) ?? .screen, stage: overlay, camera: camera, memory: memory,
                             apps: { [weak self] in await self?.index ?? AppIndex.scan() },
                             recentSpeech: { [weak self] in await self?.recentSpeech ?? [] },
                             startHelper: { [weak self] in try await self?.startHelper($0) })
        let client = ClaudeClient(baseURL: Self.serviceURL) { [credentials] in try await credentials.current(wasRejected: $0) }
        let config = answeringCall
            ? RequestConfig(system: Prompt.call(facts: memory.facts, instructions: Preferences.instructions), tools: [], brain: Preferences.brain)
            : RequestConfig(system: Prompt.system(facts: memory.facts, instructions: Preferences.instructions, job: job),
                            tools: Toolbox.tools(forBackground: job != nil), brain: Preferences.brain)
        let express = Preferences.brain == .instant ? CerebrasClient(budget: Self.cerebrasBudget) { Credentials.cerebrasKey() } : nil
        let (events, feed) = AsyncStream<Agent.Event>.makeStream()
        let agent = answeringCall ? Agent(client: client, express: express, config: config, hands: NoHands(), speaker: "Someone in the call") { feed.yield($0) }
            : Agent(client: client, express: express, config: config, hands: hands) { feed.yield($0) }
        return (agent, hands, events)
    }

    /// The owner allows 4 dollars in all; scripts/live/cerebras.py counts in the same file. After that Claude answers everything.
    private static let cerebrasBudget = Budget(limit: 4, file: .homeDirectory.appending(path: ".config/jarvis/cerebras-spent"))

    private static var serviceURL: URL {
        #if DEBUG
        // Tests run against a server on this Mac.
        if let url = ProcessInfo.processInfo.environment["JARVIS_BASE_URL"].flatMap(URL.init), url.host() == "127.0.0.1" { return url }
        #endif
        return ClaudeClient.defaultURL
    }

    private func startHelper(_ job: BackgroundJob) async throws {
        guard session != nil else { return }
        let window = try Windows.frontWindow(ofApp: job.app)
        let (agent, hands, events) = makeAgent(for: job, in: window)
        let writer = (session?.helpers.keys.max() ?? Overlay.assistant) + 1
        overlay.status.backgroundTask = job.label
        session?.helpers[writer] = agent
        session?.tasks.append(Task {
            var report = ""
            for await event in events {
                handle(event, from: writer, hands)
                if case .reply(_, let text, true) = event { report = text }
                if case .shown(_, let text) = event { report = text }
                if case .failed(let reason) = event { report = reason }
                if event == .idle { break }
            }
            guard session?.helpers[writer] === agent else { return }  // Jarvis was closed, and may be open again with other helpers
            session?.helpers[writer] = nil
            overlay.status.backgroundTask = nil
            await session?.agent.note("The helper has finished \"\(job.label)\" in \(job.app): \(report)")
        })
        await agent.hear(job.goal)
    }

    private func handle(_ event: Agent.Event, from writer: Overlay.Writer, _ hands: MacHands) {
        let isAssistant = writer == Overlay.assistant
        switch event {
        case .working:
            guard isAssistant else { return }
            overlay.status.isWorking = true
            lastContact = .now
        case .label(let name):
            overlay.clear(writer)
            if isAssistant { overlay.status.task = name } else { overlay.status.backgroundTask = name }
        case .reply(let message, let text, let isComplete):
            // Written replies are never put on the screen; the user watches the work itself. In a call they are the answer, shown as it comes.
            if answersCall, isAssistant { overlay.show(text, message: message, isComplete: isComplete, by: writer, map: hands.map) }
            if isComplete { transcript.add(BubbleText.parse(text).map(\.text).joined(separator: "\n"), by: .jarvis) }
        case .shown(let message, let text):
            // A helper's words go to the assistant, which tells the user only what they need to know.
            guard isAssistant else { return }
            overlay.show(text, message: message, isComplete: true, by: writer, map: hands.map)
            transcript.add(BubbleText.parse(text).map(\.text).joined(separator: "\n"), by: .jarvis)
        case .ignored:
            transcript.forgetLastRequest()
            recent = recent.dropLast()  // nobody asked Jarvis for anything with it
        case .learned(let habit):
            guard isAssistant else { return }
            do { try habits.learn(habit) } catch { Self.log.error("Keeping a habit failed: \(String(describing: type(of: error)))") }
        case .failed(let reason): notify(reason)
        case .idle:
            guard isAssistant else { return }
            lastWork = .now
            lastContact = .now
            overlay.status.isWorking = false
            overlay.status.task = nil
        }
    }

    /// Shows a message from Jarvis itself.
    private func notify(_ text: String) {
        notices -= 1
        overlay.show(text, message: notices, isComplete: true)
        transcript.add(text, by: .jarvis)
    }

    // MARK: - Hearing

    private func handle(_ event: Ears.Event, from ears: Ears) {
        switch event {
        case .loudness(let level): overlay.swell(level)
        case .failed(let reason): stopListening(with: ears, reason)
        case .speech(.began):
            overlay.status.isHearing = true
            wakeOpener()
            openLine()
        case .speech(.hearing(let words)): hearing = words
        case .speech(.interrupted): if !answersCall { interrupt() }  // "wait" in a call is not meant for Jarvis
        case .speech(.flush):
            overlay.status.isHearing = false
            // A picture for Claude, unless the Mac can do this by itself and should have its processor for it. The last words may still
            // change; Claude's picture is then taken a moment later.
            if !answersCall, QuickCommand(hearing, apps: index.names) == nil, habits.recall(hearing) == nil {
                Task { [session] in await session?.hands.prepare() }
            }
        case .speech(.heard(let words)):
            hearing = ""
            take(words)
        }
    }

    /// In case this is going to be "open …".
    private func wakeOpener() {
        guard lastWakeUp.map({ ContinuousClock.now - $0 > Self.wakefulness }) ?? true else { return }
        lastWakeUp = .now
        Task.detached { await Opener.warmUp() }
    }

    private var recentSpeech: [String] {
        recent.filter { overlay.status.isWorking || ContinuousClock.now - $0.at < Self.speechMemory }.map(\.words)
    }

    /// Handles one sentence, spoken or typed.
    func take(_ words: String) {
        if session == nil { open(listeningTo: nil) }
        if answersCall {  // the others in a call may not run commands or habits, and their words give no permission for anything
            transcript.add(words, by: .user)
            Task { [session] in await session?.agent.hear(words) }
            return
        }
        let started = ContinuousClock.now
        if SpokenWords.declines(words) { overlay.decline() }
        if SpokenWords.isOnlyStop(words) { return interrupt() }  // spoken, it already stopped the work with its first word; typed, it did not
        let command = QuickCommand(words, apps: index.names)
        transcript.add(words, by: .user)
        // A new request while nothing is being done does not bring old ones back to life.
        let valid = overlay.status.isWorking ? recent : recent.filter { started - $0.at < Self.speechMemory }
        recent = (valid + [(words, started)]).suffix(Self.speechCount)
        if let command {
            // Only windows wait for each other: while one is on its way, neither its place nor the way back is known.
            let isAboutWindows = command.arranges || command == .undo || command == .putBack, before = isAboutWindows ? arranging : nil
            let work = Task {
                // Stopping cancels the last one, and with it all that wait before it.
                await withTaskCancellationHandler { await before?.value } onCancel: { before?.cancel() }
                guard !Task.isCancelled else { return }
                await run(command, words, since: started)
            }
            if isAboutWindows { arranging = work }
        } else if let steps = habits.recall(words) {
            replaying = Task { await repeatHabit(steps, words, since: started) }
        } else {
            Task { [session] in await session?.agent.hear(words) }
        }
    }

    /// Does again what Claude did the last time for the same words, without asking it. If a step fails, Claude takes over from there.
    private func repeatHabit(_ steps: [ToolUse], _ words: String, since started: ContinuousClock.Instant) async {
        guard let session else { return }
        show(done: words)
        var done: [String] = []
        do {
            for step in steps {
                try Task.checkCancellation()  // "wait" stops a repeat as it stops Claude
                _ = try await session.hands.perform(try Action(step))
                done.append("\(step.name) \(String(decoding: step.input.encoded(), as: UTF8.self))")
            }
            Self.log.notice("A learned command took \((ContinuousClock.now - started) / .milliseconds(1), format: .fixed(precision: 0)) ms")
            guard lastStop < started else { return }
            await tell(session.agent, words, "the same steps as the last time: \(done.joined(separator: "; "))")
        } catch {
            guard lastStop < started, !Task.isCancelled else { return }
            try? habits.forget(words)  // the same words need something else now
            let before = done.isEmpty ? "nothing yet" : done.joined(separator: "; ")
            await session.agent.hear(words, alreadyDone: "\(before), because repeating the last way failed: \(error)")
        }
    }

    private func interrupt() {
        lastStop = .now
        arranging?.cancel()
        replaying?.cancel()
        Task { [session] in await session?.agent.interrupt() }
    }

    // MARK: - Quick commands

    private func run(_ command: QuickCommand, _ words: String, since started: ContinuousClock.Instant) async {
        guard let session else { return }
        if command == .sleep { return close() }
        if command == .undo || command == .putBack, await undoLast(words, since: started) { return }
        if command == .putBack { return await session.agent.hear(words) }  // nothing of Jarvis's to put back: for Claude to judge
        show(done: words)
        // Kept when it fails, too: half of it may be done.
        if command.arranges { undo = await Windows.snapshot().map { (run: $0, since: started) } }
        do {
            let note = try await QuickRunner(hands: session.hands, index: index).run(command)
            Self.log.notice("A quick command took \((ContinuousClock.now - started) / .milliseconds(1), format: .fixed(precision: 0)) ms")
            guard lastStop < started else { return }
            if command.finishesRequest { await tell(session.agent, words, note) } else { await session.agent.hear(words, alreadyDone: note) }
        } catch {
            guard lastStop < started else { return }
            await session.agent.hear(words, alreadyDone: "nothing yet, because the quick way failed: \(error)")
        }
    }

    /// Tells Claude what the Mac did without it: at once while it is at work, because what it sees has changed, or else with the next request.
    private func tell(_ agent: Agent, _ words: String, _ done: String) async {
        if overlay.status.isWorking { await agent.hear(words, alreadyDone: done) } else { await agent.note("\"\(words)\": \(done)") }
    }

    /// Returns false when nothing but the app in front can undo it.
    private func undoLast(_ words: String, since started: ContinuousClock.Instant) async -> Bool {
        // Only when nothing of Claude's came after it.
        if let undo, ContinuousClock.now - undo.since < Self.undoMemory, lastWork.map({ $0 < undo.since }) ?? true {
            self.undo = nil
            show(done: words)
            do {
                try await undo.run()
                if let session, lastStop < started { await tell(session.agent, words, "put the windows back") }
            } catch {
                if lastStop < started { notify(error.localizedDescription) }
            }
            return true
        }
        guard overlay.status.isWorking || lastWork.map({ ContinuousClock.now - $0 < Self.undoMemory }) == true else { return false }
        await session?.agent.hear(words)
        return true
    }

    /// Shows a finished command in the pill for a moment.
    private func show(done words: String) {
        let label = words.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        overlay.status.done = label
        Task {
            try? await Task.sleep(for: Self.doneTime)
            if overlay.status.done == label { overlay.status.done = nil }
        }
    }

    /// The Esc key. Stops all work but keeps listening.
    func stopWork() {
        guard let session else { return }
        lastStop = .now
        arranging?.cancel()
        replaying?.cancel()
        Task { for agent in [session.agent] + session.helpers.values { await agent.interrupt() } }
    }
}
