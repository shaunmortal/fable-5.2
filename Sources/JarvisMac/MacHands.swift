import AppKit
import JarvisCore
import Synchronization

/// What the hands need from the part of Jarvis the user sees.
public protocol Stage: Sendable {
    func draw(_ shape: Drawing.Shape, around area: CGRect) async
    /// Lets a click at this point through, should one of Jarvis's own buttons be in the way.
    func makeWay(at place: CGPoint) async
    /// Asks the user for permission.
    func ask(_ question: String) async -> Bool
    /// True while the user is typing to Jarvis, so that Claude's keys must not go to where the keyboard is.
    var holdsKeyboard: Bool { get async }
    /// Runs a page Claude made in a window of its own, beside its code. Returns what the page printed while it started, or nil when it
    /// cannot be shown safely.
    func showPage(title: String, html: String) async -> String?
}

/// Carries out Claude's actions on the Mac: on the whole screen, or inside one window behind the user's back.
public actor MacHands: Hands {
    public enum Scope: Sendable { case screen, window(WindowInfo) }

    /// What the last full screenshot showed. Claude's coordinates are pixels in it.
    struct View {
        let map: ScreenMap
        let display: Display?
        let window: WindowInfo?
    }

    static let freshness: Duration = .seconds(1)

    let scope: Scope
    let stage: any Stage
    let camera: Camera
    let memory: Memory
    let apps: @Sendable () async -> AppIndex
    /// What the user said lately; having asked for something counts as permission.
    let recentSpeech: @Sendable () async -> [String]
    let startHelper: @Sendable (BackgroundJob) async throws -> Void

    private var view: View? { didSet { shownMap.withLock { $0 = view?.map } } }
    /// Where Claude's pointer is, in screen points.
    var cursor: CGPoint?
    /// When something was last pressed, typed or clicked. The focus may take a moment to follow.
    var lastInput = ContinuousClock.now
    private var prepared: (observation: Task<(ScreenState, View), any Error>, at: ContinuousClock.Instant)?
    private let shownMap = Mutex<ScreenMap?>(nil)

    /// Turns Claude's coordinates into screen points, for placing what it writes. Never waits for an action that is under way.
    public nonisolated var map: ScreenMap? { shownMap.withLock { $0 } }

    public init(scope: Scope = .screen, stage: any Stage, camera: Camera, memory: Memory, apps: @escaping @Sendable () async -> AppIndex,
                recentSpeech: @escaping @Sendable () async -> [String], startHelper: @escaping @Sendable (BackgroundJob) async throws -> Void) {
        self.scope = scope
        self.stage = stage
        self.camera = camera
        self.memory = memory
        self.apps = apps
        self.recentSpeech = recentSpeech
        self.startHelper = startHelper
    }

    var input: Input {
        if case .window(let window) = scope { Input(route: .app(window.pid)) } else { Input() }
    }

    // MARK: - Seeing

    /// Looks at the screen ahead of time, while the last words are still being written down.
    public func prepare() {
        prepared?.observation.cancel()
        prepared = (Task { try await look() }, .now)
    }

    public func observe() async throws -> ScreenState {
        let ready = prepared
        prepared = nil  // taken, so that the next `prepare` does not cancel it
        let isFresh = ready.map { ContinuousClock.now - $0.at < Self.freshness } == true
        if !isFresh { ready?.observation.cancel() }
        let (state, seen) = if isFresh, let ready { try await ready.observation.value } else { try await look() }
        view = seen  // only now: until Claude gets this picture, its coordinates belong to the one before
        return state
    }

    private func look() async throws -> (ScreenState, View) {
        try await Windows.settled()  // what still moves is not where the picture shows it
        let displays = await Windows.displays()
        let windows = Windows.onScreen()
        let view = try visible(displays, windows)
        async let picture = picture(of: view)
        let notes = ScreenNotes(view: view, displays: displays, windows: windows, front: Windows.frontApp(), pointer: Input.pointer)
        return (ScreenState(context: notes.text, screenshot: try await picture), view)
    }

    public func screenshot() async throws -> Data {
        let seen = try visible(await Windows.displays(), Windows.onScreen())
        let picture = try await picture(of: seen)
        view = seen
        return picture
    }

    private func visible(_ displays: [Display], _ windows: [WindowInfo]) throws -> View {
        if case .window(let known) = scope {
            guard let window = windows.first(where: { $0.number == known.number }) else { throw HandsError("The window is closed or minimized.") }
            wake(window.pid)
            return View(map: ScreenMap(display: window.frame), display: nil, window: window)
        }
        // The picture follows the user to whichever display they are working on.
        let pid = Windows.frontApp()?.processIdentifier
        pid.map(wake)
        let spot = windows.first { $0.pid == pid }?.frame.middle ?? Input.pointer
        guard let display = displays.first(where: { $0.frame.contains(spot) }) ?? displays.first else { throw HandsError("There is no display.") }
        return View(map: ScreenMap(display: display.frame), display: display, window: nil)
    }

    /// Browsers need a moment before they can say what is at a point. Asked now, they are ready when Claude's first click comes.
    private func wake(_ pid: pid_t) { Task.detached { Element.application(pid).wakeWebContent() } }

    private func picture(of view: View, region: CGRect? = nil, size: CGSize? = nil) async throws -> Data {
        if let display = view.display { return try await camera.picture(of: display, size: size ?? view.map.image, region: region) }
        guard let window = view.window else { throw HandsError("There is nothing to look at.") }
        return try await camera.picture(ofWindow: window.number, size: view.map.image)
    }

    func currentView() async throws -> View {
        if let view { return view }
        let seen = try visible(await Windows.displays(), Windows.onScreen())
        view = seen
        return seen
    }

    private func zoom(_ region: CGRect) async throws -> Data {
        let view = try await currentView()
        guard view.display != nil else { throw HandsError("Zoom is not available for a single window. Use read instead.") }
        return try await picture(of: view, region: try view.map.toScreen(region), size: view.map.zoomSize(for: region))
    }

    // MARK: - Acting

    public func perform(_ action: Action) async throws -> ToolOutput {
        prepared?.observation.cancel()
        prepared = nil
        if action.needsAccessibility { try Element.requirePermission() }
        defer { lastInput = .now }
        switch action {
        case .screenshot: return .image(try await screenshot())
        case .zoom(let region): return .image(try await zoom(region))
        case .click, .drag, .move, .mouseDown, .mouseUp, .cursorPosition, .scroll: return .text(try await performMouse(action))
        case .type, .key, .holdKey: return .text(try await performKeys(action))
        case .wait(let seconds): try await Task.sleep(for: .seconds(seconds))
        case .draw(let drawing): await stage.draw(drawing.shape, around: try await currentView().map.toScreen(drawing.region))
        case .open, .window, .press, .menu, .read, .script: return .text(try await performInApps(action))
        case .remember(let fact):
            try await require(await policy().remember(fact))
            try memory.remember(fact)
        case .background(let job): try await startHelper(job)
        case .page(let title, let html):
            guard let printed = await stage.showPage(title: title, html: html) else { throw HandsError("The page could not be shown.") }
            let output = printed.isEmpty ? "It printed nothing and showed no error." : "What it printed while it started, errors included:\n\(printed)"
            return .text("It runs in a window of Jarvis, beside its code, which only the user sees. \(output)")
        case .task, .say: break  // the agent handles these itself
        }
        return .text("OK")
    }

    /// Stops here unless the action is harmless or the user agrees to it.
    func require(_ verdict: Verdict) async throws {
        switch verdict {
        case .allow: return
        case .refuse(let reason): throw HandsError(reason)
        case .confirm(let question):
            guard await stage.ask(question) else { throw HandsError("The user did not allow this.") }
        }
    }

    /// The same for what can change by itself, like a page: judged again after every question, so that the last look comes right before the action.
    func requireLasting(_ judge: () async throws -> Verdict) async throws {
        var agreed: Verdict?
        while true {
            let verdict = try await judge()
            if verdict == .allow || verdict == agreed { return }
            try await require(verdict)
            agreed = verdict
        }
    }

    func policy() async -> SafetyPolicy { SafetyPolicy(recentSpeech: await recentSpeech()) }
}

extension Action {
    /// True for what macOS silently ignores without the Accessibility permission.
    fileprivate var needsAccessibility: Bool {
        switch self {
        case .screenshot, .zoom, .cursorPosition, .wait, .task, .say, .page, .draw, .open, .script, .remember, .background: false
        case .click, .drag, .move, .mouseDown, .mouseUp, .scroll, .type, .key, .holdKey, .window, .press, .menu, .read: true
        }
    }
}

/// The notes that go with a screenshot: what is open and where.
struct ScreenNotes {
    private static let mostWindows = 12
    private static let longestTitle = 80

    let view: MacHands.View
    let displays: [Display]
    let windows: [WindowInfo]
    let front: NSRunningApplication?
    let pointer: CGPoint

    var text: String {
        let size = "\(Int(view.map.image.width))x\(Int(view.map.image.height))"
        if let window = view.window { return "Screenshot: the window\(title(of: window)) of \(Self.clean(window.app)), \(size) pixels" }
        let number = view.display?.number ?? 1
        let others = displays.filter { $0.number != number }.map { "Display \($0.number): \(position(of: $0)) of it" }
        let time = Date.now.formatted(.verbatim("\(weekday: .wide) \(day: .defaultDigits) \(month: .wide) \(year: .defaultDigits), \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                locale: Locale(identifier: "en_US"), timeZone: .current, calendar: .init(identifier: .gregorian)))
        let spot = view.map.toImage(pointer)
        return (["Time: \(time)", "Screenshot: display \(number) of \(displays.count), \(size) pixels"] + others
            + ["App in front: \(Self.clean(front?.localizedName ?? "none"))", "Windows from front to back (x, y, width, height in screenshot pixels):"]
            + windows.prefix(Self.mostWindows).map(line) + ["User's mouse pointer: \(Int(spot.x)), \(Int(spot.y))"]).joined(separator: "\n")
    }

    private func line(_ window: WindowInfo) -> String {
        let app = Self.clean(window.app), title = title(of: window)
        if let display = displays.first(where: { $0.frame.contains(window.frame.middle) }), display.number != view.display?.number {
            return "- \(app)\(title) on display \(display.number)"
        }
        let frame = view.map.toImage(window.frame)
        return "- \(app)\(title) \(Int(frame.minX)), \(Int(frame.minY)), \(Int(frame.width)), \(Int(frame.height))"
    }

    private func title(of window: WindowInfo) -> String { window.title.isEmpty ? "" : " \"\(Self.clean(window.title))\"" }

    /// A web page chooses its window's title. It must not be able to look like another part of the message.
    private static func clean(_ text: String) -> String {
        String(text.prefix(longestTitle).map { $0.isNewline || "<>\"".contains($0) ? " " : $0 })
    }

    private func position(of other: Display) -> String {
        guard let here = view.display?.frame else { return "next to" }
        if other.frame.minX >= here.maxX { return "to the right" }
        if other.frame.maxX <= here.minX { return "to the left" }
        return other.frame.midY < here.midY ? "above" : "below"
    }
}
