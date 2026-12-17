import AppKit
import Foundation
import JarvisCore
import Synchronization
import Testing
@testable import JarvisMac

/// Stands in for everything the user sees, and answers questions the way a test wants.
final class QuietStage: Stage {
    let questions = Mutex<[String]>([])
    let answer: Bool
    init(answer: Bool = false) { self.answer = answer }
    func draw(_ shape: Drawing.Shape, around area: CGRect) async {}
    func makeWay(at place: CGPoint) async {}
    var holdsKeyboard: Bool { false }
    func showPage(title: String, html: String) async -> String? { nil }
    func ask(_ question: String) async -> Bool {
        questions.withLock { $0.append(question) }
        return answer
    }
}

/// The fixture app and what it has reported.
final class FixtureApp: Sendable {
    private let process = Process()
    private let lines = Mutex<[String]>([])
    /// What the user was looking at before the first test.
    private static let before = NSWorkspace.shared.frontmostApplication
    let pid: pid_t

    init() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        _ = Self.before
        process.executableURL = root.appending(path: ".build/debug/Fixture")
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        pid = process.processIdentifier
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            self?.lines.withLock { $0 += text.split(separator: "\n").map(String.init) }
        }
    }

    deinit {
        process.terminate()
        if let before = Self.before { Windows.bringForward(nil, of: before) }
    }

    var events: [String] { lines.withLock { $0 } }

    func waits(for event: String, seconds: Double = 2) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if events.contains(event) { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    var window: WindowInfo? { Windows.onScreen().first { $0.pid == pid } }
}

/// Uses the real mouse and keyboard on a window of our own, so it only runs when asked to.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["JARVIS_SCREEN_TESTS"] != nil))
struct HandsTests {
    private func hands(_ stage: QuietStage, scope: MacHands.Scope = .screen, said: [String] = []) -> MacHands {
        let memory = Memory(file: FileManager.default.temporaryDirectory.appending(path: "jarvis-\(UUID().uuidString).json"))
        let index = AppIndex.scan()
        return MacHands(scope: scope, stage: stage, camera: Camera(), memory: memory, apps: { index }, recentSpeech: { said }, startHelper: { _ in })
    }

    private func launch() async throws -> (FixtureApp, WindowInfo) {
        let app = try FixtureApp()
        try #require(try await app.waits(for: "ready", seconds: 5))
        // The user may be in a full-screen app, which lives in a space of its own. Going from one to the other takes a moment, and sometimes a second try.
        let running = try #require(NSRunningApplication(processIdentifier: app.pid)), mostTries = 4
        for _ in 0..<mostTries {
            Windows.bringForward(nil, of: running)
            try await Task.sleep(for: .milliseconds(1200))
            if app.window != nil { break }
        }
        return (app, try #require(app.window, "the fixture is not on the screen"))
    }

    /// A point inside the fixture window, in screenshot pixels. `y` counts from the bottom of the content, as the fixture lays it out.
    private func spot(_ x: Double, _ y: Double, in window: WindowInfo, _ hands: MacHands) async throws -> CGPoint {
        _ = try await hands.screenshot()
        let map = try await hands.currentView().map
        let place = CGPoint(x: window.frame.minX + x, y: window.frame.maxY - y)
        // Never click into somebody else's window.
        if case .screen = await hands.scope { try #require(Windows.at(place)?.pid == window.pid, "another window covers the fixture") }
        return map.toImage(place)
    }

    /// The modifier keys that macOS believes somebody is holding down.
    private var heldKeys: CGEventFlags { CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate]) }

    @Test func mouseAndKeyboardReachTheWindow() async throws {
        let (app, window) = try await launch()
        let stage = QuietStage()
        let hands = hands(stage)
        let home = Input.pointer
        let observation = try await hands.observe()
        print("MEASURED notes:\n\(observation.context)\nMEASURED screenshot \(observation.screenshot.count / 1024) KB")
        #expect(observation.context.contains("Jarvis Fixture"))

        _ = try await hands.perform(.click(Click(at: try await spot(45, 345, in: window, hands))))
        #expect(try await app.waits(for: "pressed Play"))

        try #require(NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid)  // never type into somebody else's window
        _ = try await hands.perform(.click(Click(at: try await spot(150, 302, in: window, hands))))
        _ = try await hands.perform(.type("Namaste दुनिया 👋🏽 it's 5+5"))
        #expect(try await app.waits(for: "text Namaste दुनिया 👋🏽 it's 5+5"), "\(app.events)")
        _ = try await hands.perform(.key(KeyCombo("cmd+a"), times: 1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(heldKeys.isEmpty, "the user's next click would be a Command-click")
        _ = try await hands.perform(.key(KeyCombo("BackSpace"), times: 1))
        #expect(try await app.waits(for: "text "))

        _ = try await hands.perform(.click(Click(count: 2, at: try await spot(100, 100, in: window, hands), holding: .maskShift)))
        #expect(try await app.waits(for: "down 2 shift"), "\(app.events)")
        try await Task.sleep(for: .milliseconds(50))
        #expect(heldKeys.isEmpty, "the user's next click would be a Shift-click")
        _ = try await hands.perform(.click(Click(button: .right, at: try await spot(100, 100, in: window, hands))))
        #expect(try await app.waits(for: "right click"))
        _ = try await hands.perform(.scroll(Scroll(direction: .down, amount: 3, at: try await spot(100, 100, in: window, hands))))
        #expect(try await app.waits(for: "scroll down"))
        _ = try await hands.perform(.drag(from: try await spot(60, 200, in: window, hands), to: try await spot(220, 80, in: window, hands), holding: []))
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.events.contains { $0.hasPrefix("dragged to") }, "\(app.events)")
        #expect(abs(Input.pointer.x - home.x) < 3 && abs(Input.pointer.y - home.y) < 3, "the user's pointer was not put back")
        #expect(stage.questions.withLock { $0.isEmpty })
    }

    @Test func namesMenusAndTextWorkWithoutCoordinates() async throws {
        let (app, _) = try await launch()
        let hands = hands(QuietStage())
        let clock = ContinuousClock()
        let spent = try await clock.measure { _ = try await hands.perform(.press(label: "play", app: "Fixture")) }
        print("MEASURED press by name: \(spent)")
        #expect(try await app.waits(for: "pressed Play"))
        _ = try await hands.perform(.menu(path: ["File", "Export", "Quick Export as PNG"], app: "Fixture"))
        #expect(try await app.waits(for: "exported"))
        await #expect(throws: HandsError.self) { try await hands.perform(.menu(path: ["File", "Export", "Dimmed"], app: "Fixture")) }
        await #expect(throws: HandsError.self) { try await hands.perform(.menu(path: ["Nope"], app: "Fixture")) }
        guard case .text(let text) = try await hands.perform(.read(app: "Fixture", find: nil)) else { Issue.record("no text"); return }
        #expect(text.contains("[button] Delete everything"), "\(text)")
    }

    @Test func dangerousButtonsAndPasswordsAreGuarded() async throws {
        let (app, window) = try await launch()
        let careful = QuietStage(answer: false)
        let guarded = hands(careful)
        await #expect(throws: HandsError.self) { try await guarded.perform(.press(label: "Delete everything", app: "Fixture")) }
        let buy = try await spot(330, 345, in: window, guarded)
        await #expect(throws: HandsError.self) { try await guarded.perform(.click(Click(at: buy))) }
        #expect(careful.questions.withLock { $0.count } == 2)
        _ = try await guarded.perform(.click(Click(at: try await spot(150, 267, in: window, guarded))))
        await #expect(throws: HandsError.self) { try await guarded.perform(.type("hunter2")) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!app.events.contains { $0.hasPrefix("pressed") })

        let asked = hands(QuietStage(answer: false), said: ["delete everything please"])
        _ = try await asked.perform(.press(label: "Delete everything", app: "Fixture"))
        #expect(try await app.waits(for: "pressed Delete everything"))
    }

    @Test func aButtonIsJudgedByTheNameItHasWhenItIsPressed() async throws {
        let (app, window) = try await launch()
        let other = hands(QuietStage())
        let stage = QuietStage(answer: false)
        let hands = hands(stage)
        // Claude aimed at "Play" in its picture; by the time of the click the button says something else.
        let aimed = try await spot(45, 345, in: window, hands)
        _ = try await other.perform(.menu(path: ["File", "Rename Play"], app: "Fixture"))
        await #expect(throws: HandsError.self) { try await hands.perform(.click(Click(at: aimed))) }
        #expect(stage.questions.withLock { $0.map { $0.contains("Pay now") } } == [true])
        await #expect(throws: HandsError.self) { try await hands.perform(.press(label: "Play", app: "Fixture")) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!app.events.contains { $0.hasPrefix("pressed") }, "\(app.events)")
    }

    @Test func anAnswerIsAskedForOnlyOnce() async throws {
        let (app, window) = try await launch()
        let stage = QuietStage(answer: true)
        let hands = hands(stage)
        _ = try await hands.perform(.click(Click(at: try await spot(330, 345, in: window, hands))))
        #expect(try await app.waits(for: "pressed Buy now"))
        #expect(stage.questions.withLock { $0.count } == 1)
    }

    @Test func keysAreJudgedByWhatTheyWouldDo() async throws {
        let (app, window) = try await launch()
        let stage = QuietStage(answer: false)
        let hands = hands(stage)
        _ = try await hands.perform(.click(Click(at: try await spot(150, 302, in: window, hands))))
        try #require(NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid)
        await #expect(throws: HandsError.self, "Return presses the highlighted button") { try await hands.perform(.key(KeyCombo("Return"), times: 1)) }
        #expect(stage.questions.withLock { $0.count } == 1)
        await #expect(throws: HandsError.self, "the Tab leads into the password field") { try await hands.perform(.type("me\thunter2")) }
        #expect(try await app.waits(for: "text me"), "\(app.events)")
        try await Task.sleep(for: .milliseconds(200))
        #expect(!app.events.contains { $0.hasPrefix("pressed") }, "\(app.events)")
    }

    @Test func windowsGoWhereTheyAreTold() async throws {
        let (app, _) = try await launch()
        let hands = hands(QuietStage())
        let usable = try #require(await Windows.displays().first).usable
        for place in [Placement.left, .topRight, .left, .right, .topLeft, .maximize] {
            let clock = ContinuousClock()
            let spent = try await clock.measure { _ = try await hands.perform(.window(WindowRequest(verb: .place, app: "Fixture", place: place))) }
            try await Task.sleep(for: .milliseconds(150))
            let frame = try #require(app.window).frame, wanted = place.frame(in: usable)
            print("MEASURED place \(place): \(spent)")
            #expect(spent < .milliseconds(500), "the next command would have to wait")
            #expect(abs(frame.minX - wanted.minX) < 3 && abs(frame.width - wanted.width) < 3 && abs(frame.height - wanted.height) < 15, "\(place): \(frame) instead of \(wanted)")
        }
        _ = try await hands.perform(.window(WindowRequest(verb: .minimize, app: "Fixture")))
        try await Task.sleep(for: .milliseconds(700))
        #expect(app.window == nil)
        _ = try await hands.perform(.window(WindowRequest(verb: .restore, app: "Fixture")))
        try await Task.sleep(for: .milliseconds(700))
        let there = try #require(app.window).frame

        // "Undo" may come at once. On its way into the Dock a window says yes to everything and goes on.
        let undo = try #require(await Windows.snapshot())
        _ = try await hands.perform(.window(WindowRequest(verb: .minimize, app: "Fixture")))
        try await undo()
        try await Task.sleep(for: .milliseconds(1200))
        #expect(app.window?.frame == there, "not back: \(String(describing: app.window?.frame))")
    }

    /// Many people keep their browser in full screen. A window there has a space of its own, says yes to everything, and neither moves nor minimizes.
    @Test func aFullScreenWindowObeysToo() async throws {
        let (app, _) = try await launch()
        let hands = hands(QuietStage())
        let window = try #require(Element.application(app.pid).focusedWindow), usable = try #require(await Windows.displays().first).usable
        let animation = Duration.milliseconds(1500)
        func perform(_ verb: WindowRequest.Verb, _ place: Placement? = nil) async throws {
            let spent = try await ContinuousClock().measure { _ = try await hands.perform(.window(WindowRequest(verb: verb, app: "Fixture", place: place))) }
            print("MEASURED \(verb) from or to full screen: \(spent)")
            #expect(spent < (verb == .minimize ? .milliseconds(1200) : .milliseconds(600)), "\(verb) took \(spent)")
            try await Task.sleep(for: animation)
        }

        try await perform(.fullscreen)
        #expect(window.flag("AXFullScreen"))
        var undo = try #require(await Windows.snapshot())
        try await perform(.place, .left)
        let frame = try #require(app.window).frame, wanted = Placement.left.frame(in: usable)
        // The Dock, and with it the room for windows, grows and shrinks by some pixels when an app starts or quits.
        #expect(abs(frame.minX - wanted.minX) < 3 && abs(frame.width - wanted.width) < 3 && abs(frame.height - wanted.height) < 15, "\(frame) instead of \(wanted)")
        try await undo()
        try await Task.sleep(for: animation)
        #expect(window.flag("AXFullScreen"), "not back in full screen after it was placed")

        undo = try #require(await Windows.snapshot())
        try await perform(.minimize)
        #expect(window.flag(kAXMinimizedAttribute), "not in the Dock")
        #expect(app.window == nil, "still on the screen")
        try await undo()
        try await Task.sleep(for: animation)
        #expect(window.flag("AXFullScreen") && app.window != nil, "not back in full screen after it was minimized")

        undo = try #require(await Windows.snapshot())
        _ = try await hands.perform(.window(WindowRequest(verb: .minimize, app: "Fixture")))
        try await undo()
        try await Task.sleep(for: animation)
        #expect(window.flag("AXFullScreen") && app.window != nil, "not back in full screen when undone at once")

        try await perform(.close)
        #expect(app.window == nil, "still open")
    }

    /// Claude would aim at things that are still moving.
    @Test func noPictureIsTakenWhileAWindowGoesInOrOutOfFullScreen() async throws {
        let (app, _) = try await launch()
        let hands = hands(QuietStage()), clock = ContinuousClock()
        for verb in [WindowRequest.Verb.fullscreen, .exitFullscreen] {
            _ = try await hands.perform(.window(WindowRequest(verb: verb, app: "Fixture")))
            let moving = clock.now
            _ = try await hands.observe()
            #expect(clock.now - moving > .milliseconds(620), "\(verb): the picture came after \(clock.now - moving)")
            let still = try await clock.measure { _ = try await hands.observe() }
            #expect(still < .milliseconds(600), "\(verb): nothing moves any more, yet it took \(still)")
        }
        _ = try await hands.perform(.window(WindowRequest(verb: .minimize, app: "Fixture")))
        _ = try await hands.observe()
        #expect(app.window == nil, "the picture shows the window on its way into the Dock")
        _ = try await hands.perform(.window(WindowRequest(verb: .restore, app: "Fixture")))
        try await Task.sleep(for: .milliseconds(1000))
        // Out of full screen and into the Dock as two steps: it has to stay there.
        _ = try await hands.perform(.window(WindowRequest(verb: .fullscreen, app: "Fixture")))
        try await Windows.settled()
        _ = try await hands.perform(.window(WindowRequest(verb: .exitFullscreen, app: "Fixture")))
        _ = try await hands.perform(.window(WindowRequest(verb: .minimize, app: "Fixture")))
        try await Task.sleep(for: .milliseconds(1500))
        #expect(app.window == nil, "came back out of the Dock")
    }

    /// A window in full screen has a space of its own, and macOS slides from one space to the other.
    @Test func noPictureIsTakenWhileTheScreenSlides() async throws {
        let (plain, _) = try await launch(), (full, _) = try await launch()
        let hands = hands(QuietStage()), clock = ContinuousClock(), slide = Duration.milliseconds(1500)
        func bringForward(_ app: FixtureApp) throws {
            Windows.bringForward(Element.application(app.pid).focusedWindow, of: try #require(NSRunningApplication(processIdentifier: app.pid)))
        }
        try #require(Element.application(full.pid).focusedWindow).set("AXFullScreen", kCFBooleanTrue)
        try await Task.sleep(for: slide)
        try bringForward(plain)
        try await Task.sleep(for: slide)
        try #require(plain.window != nil && full.window == nil, "the test needs two spaces")

        try bringForward(full)
        let start = clock.now
        while plain.window != nil, clock.now - start < slide { try await Task.sleep(for: .milliseconds(5)) }
        print("MEASURED the slide to another space: \(clock.now - start)")
        try await Task.sleep(for: slide)
        try bringForward(plain)
        _ = try await hands.observe()
        #expect(plain.window != nil && full.window == nil, "the picture shows both spaces")
    }

    @Test func aHelperWorksBehindTheUsersBack() async throws {
        let (app, window) = try await launch()
        let home = Input.pointer
        let other = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        Windows.bringForward(nil, of: other)
        try await Task.sleep(for: .milliseconds(400))
        try #require(NSWorkspace.shared.frontmostApplication?.processIdentifier != app.pid)
        let hands = hands(QuietStage(), scope: .window(window))
        #expect(try await hands.screenshot().count > 1000)
        _ = try await hands.perform(.click(Click(at: try await spot(45, 345, in: window, hands))))
        #expect(try await app.waits(for: "pressed Play"), "\(app.events)")
        _ = try await hands.perform(.click(Click(at: try await spot(150, 302, in: window, hands))))
        _ = try await hands.perform(.type("quietly"))
        #expect(try await app.waits(for: "text quietly"), "\(app.events)")
        #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier != app.pid, "the helper took the front")
        #expect(abs(Input.pointer.x - home.x) < 3 && abs(Input.pointer.y - home.y) < 3)
    }
}
