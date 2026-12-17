import AppKit
import JarvisCore
import JarvisMac
import SwiftUI

/// Everything Jarvis shows on top of the screen: orb, pill, bubbles and marks.
final class Overlay {
    struct Status: Equatable {
        /// False while the microphone is off and the user can only type.
        var isListening = false
        /// Q&A in a call: what is heard comes from the others in the call.
        var answersCall = false
        var isHearing = false
        var isWorking = false
        /// What Claude calls the work at hand.
        var task: String?
        /// What a helper in the background is busy with.
        var backgroundTask: String?
        /// A quick command that was just carried out.
        var done: String?

        var label: String {
            if let done { return done }
            // No "Working": the user can go on talking while the work is done, and the orb shows it is busy.
            if isWorking, let task { return task }
            if let backgroundTask { return backgroundTask }
            guard isListening else { return "Ready" }
            return answersCall ? "Q&A: listening to the call" : "Listening"
        }
    }

    /// Who is writing: Claude itself or one of its helpers. Each has its own bubbles.
    typealias Writer = Int
    static let assistant: Writer = 0

    private static let questionLimit: Duration = .seconds(30)
    private static let asideTime: Duration = .milliseconds(700)  // longer than a browser takes to wake before its first click

    var status = Status() { didSet { if status != oldValue { showStatus() } } }
    /// Called with what the user types, and when they press stop.
    var onSubmit: (String) -> Void = { _ in }
    var onStop: () -> Void = {}

    private let model = HeadModel()
    private let orb = Orb()
    private var head: FloatingPanel?
    private var canvases: [Canvas] = []
    private var replies: [Writer: (message: Int, bubbles: Bubbles)] = [:]
    private var asides = 0

    // MARK: - Opening and closing

    func open() {
        guard head == nil else { return }
        canvases = Windows.displays().map(Canvas.init)
        status = Status()
        showStatus()  // also when nothing has changed since last time
        let content = NSHostingView(rootView: Head(model: model, orb: orb, type: { [weak self] in self?.type($0) }, submit: { [weak self] in self?.submit($0) },
                                                   stop: { [weak self] in self?.onStop() }))
        let panel = FloatingPanel(headArea, content: content, isClickable: true)
        panel.orderFrontRegardless()
        head = panel
        type(Preferences.keepFocus == .always)
    }

    func close() {
        decline()
        clearCanvases()
        head?.close()
        head = nil
    }

    private func clearCanvases() {
        replies.values.forEach { $0.bubbles.wipe() }
        replies = [:]
        let old = canvases
        canvases = []
        Task {
            try? await Task.sleep(for: .milliseconds(300))  // lets the bubbles finish going away
            old.forEach { $0.close() }
        }
    }

    /// Fits everything to the displays again after one was added, removed or changed. An open question stays.
    func refit() {
        guard let head else { return }
        clearCanvases()
        canvases = Windows.displays().map(Canvas.init)
        head.setFrame(headArea.flipped, display: true)
        head.orderFrontRegardless()
    }

    /// Top centre of the display the user is on, right below the menu bar.
    private var headArea: CGRect {
        let displays = Windows.displays()
        let main = NSScreen.main?.frame.flipped ?? .zero
        let area = (displays.first { $0.frame == main } ?? displays.first)?.usable ?? main
        return CGRect(x: area.midX - Head.size.width / 2, y: area.minY, width: Head.size.width, height: Head.size.height)
    }

    private func canvas(at place: CGPoint) -> Canvas? { canvases.first { $0.frame.contains(place) } ?? canvases.first }

    // MARK: - Orb and pill

    private func showStatus() {
        model.label = status.label
        model.isWorking = (status.isWorking && status.task != nil) || status.backgroundTask != nil
        orb.isVivid = status.isHearing || status.isWorking || status.done != nil
    }

    func swell(_ loudness: Double) { orb.swell(loudness) }

    /// Shows the text field and takes the keyboard, or gives it back. The app the user is in stays in front either way.
    private func type(_ isTyping: Bool) {
        model.isTyping = isTyping
        guard let head else { return }
        if isTyping {
            head.makeKey()
        } else if head.isKeyWindow {
            head.orderOut(nil)  // the only way for a panel to let go of the keyboard
            head.orderFrontRegardless()
        }
    }

    private func submit(_ words: String) {
        if Preferences.keepFocus == .never { type(false) }
        onSubmit(words)
    }

    // MARK: - Bubbles

    /// - Parameter map: the screenshot that places in the text refer to.
    func show(_ text: String, message: Int, isComplete: Bool, by writer: Writer = assistant, map: ScreenMap? = nil) {
        let place = map?.display.middle ?? head?.frame.flipped.middle ?? .zero
        guard let canvas = canvas(at: place) else { return }
        let parsed = BubbleText.parse(text).map { bubble in
            var bubble = bubble
            bubble.at = bubble.at.flatMap { try? map?.toScreen($0) }.map(canvas.local)
            return bubble
        }
        guard !parsed.isEmpty else { return }
        let last = replies[writer]
        let others = replies.filter { $0.key != writer }.compactMap { $0.value.bubbles.lowest }.max { $0.maxY < $1.maxY }
        let bubbles = last.flatMap { $0.message == message ? $0.bubbles : nil } ?? Bubbles(on: canvas, after: last?.bubbles, below: others)
        if bubbles !== last?.bubbles { clear(writer) }
        replies[writer] = (message, bubbles)
        bubbles.show(parsed, isComplete: isComplete)
        if isComplete { clearLater(writer, bubbles, after: BubbleText.stay(parsed)) }
    }

    func clear(_ writer: Writer = assistant) { replies.removeValue(forKey: writer)?.bubbles.wipe() }

    private func clearLater(_ writer: Writer, _ bubbles: Bubbles, after stay: Duration) {
        Task {
            try? await Task.sleep(for: stay)
            if replies[writer]?.bubbles === bubbles { clear(writer) }
        }
    }

    // MARK: - Questions

    /// Answers an open question with no. A yes takes a click, because a spoken one could come from a video.
    func decline() { model.question?.answer(false) }

    private func waitForAnswer(to text: String) async -> Bool {
        await withCheckedContinuation { continuation in
            var isOpen = true
            let question = HeadModel.Question(text: text) { [model] answer in
                guard isOpen else { return }
                isOpen = false
                model.question = nil
                continuation.resume(returning: answer)
            }
            model.question = question
            Task {
                try? await Task.sleep(for: Self.questionLimit)
                question.answer(false)
            }
        }
    }
}

extension Overlay: Stage {
    func draw(_ shape: Drawing.Shape, around area: CGRect) async {
        if let canvas = canvas(at: area.middle) { Mark.draw(shape, around: area, on: canvas) }
    }

    func makeWay(at place: CGPoint) async {
        let spot = CGRect(origin: place, size: .zero).flipped.origin
        let covering = NSApp.windows.filter { $0 is FloatingPanel && $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(spot) }
        guard !covering.isEmpty else { return }
        // A window that cannot be seen at all lets clicks through.
        covering.forEach { $0.alphaValue = 0 }
        asides += 1
        let aside = asides
        Task {
            try? await Task.sleep(for: Self.asideTime)
            guard aside == asides else { return }  // another click is on its way
            NSApp.windows.filter { $0 is FloatingPanel }.forEach { $0.alphaValue = 1 }
        }
        try? await Task.sleep(for: .milliseconds(30))
    }

    func ask(_ question: String) async -> Bool {
        guard Preferences.asksFirst else { return true }  // the user switched the questions off in Settings
        while model.question != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }  // one at a time
        guard head != nil, !Task.isCancelled else { return false }
        return await withTaskCancellationHandler {
            await waitForAnswer(to: question)
        } onCancel: {
            Task { @MainActor in self.decline() }
        }
    }

    var holdsKeyboard: Bool { get async { NSApp.isActive || head?.isKeyWindow == true } }

    func showPage(title: String, html: String) async -> String? { await PageWindow.show(title: title, html: html) }
}
