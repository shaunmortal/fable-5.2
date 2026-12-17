import Testing
@testable import JarvisCore

@Suite struct ListenerTests {
    private static let frame = 0.01
    private static let quiet = -75.0, talking = -30.0

    /// Plays sound into a listener and answers its flush requests the way the recogniser does: a little later.
    private struct Room {
        var listener = Listener { ["open youtube", "stop"].contains($0.lowercased()) }
        var log: [(event: Listener.Event, at: Double)] = []
        var time = 0.0
        /// What the recogniser still owes: the final text, and when it will come.
        var finals: [(text: String, after: Double)] = []
        var partial = ""

        mutating func sound(_ level: Double, _ seconds: Double) {
            for _ in 0..<Int((seconds / ListenerTests.frame).rounded()) {
                time += ListenerTests.frame
                take(listener.hear(level: level, for: ListenerTests.frame))
                if let next = finals.first, next.after <= time {
                    finals.removeFirst()
                    take(listener.final(next.text))
                    take(listener.flushed())
                }
            }
        }

        mutating func recognise(_ text: String) {
            partial = text
            take(listener.partial(text))
        }

        mutating func take(_ events: [Listener.Event]) {
            for event in events {
                log.append((event, time))
                if event == .flush {
                    finals.append((partial, time + 0.08))
                    partial = ""
                }
            }
        }

        var heard: [String] { log.compactMap { if case .heard(let text) = $0.event { text } else { nil } } }
        func time(of event: Listener.Event) -> Double? { log.first { $0.event == event }?.at }
    }

    @Test func aSentenceIsHandedOverAThirdOfASecondAfterItEnds() throws {
        var room = Room()
        room.sound(Self.quiet, 1)
        room.sound(Self.talking, 0.5)
        room.recognise("show me the weather")
        room.sound(Self.talking, 0.5)
        room.sound(Self.quiet, 2)
        #expect(room.heard == ["show me the weather"])
        let delay = try #require(room.time(of: .heard("show me the weather"))) - 2.0
        #expect(delay < 0.34, "took \(delay)")
    }

    @Test func aCompleteCommandIsHandedOverEvenSooner() throws {
        var room = Room()
        room.sound(Self.quiet, 1)
        room.sound(Self.talking, 0.8)
        room.recognise("open YouTube")
        room.sound(Self.talking, 0.2)
        room.sound(Self.quiet, 2)
        let delay = try #require(room.time(of: .heard("open YouTube"))) - 2.0
        #expect(delay < 0.24, "took \(delay)")
    }

    @Test func anUnfinishedSentenceWaitsForTheRest() {
        var room = Room()
        room.sound(Self.talking, 1)
        room.recognise("open Chrome and")
        room.sound(Self.quiet, 0.6)
        #expect(room.heard.isEmpty)
        room.sound(Self.talking, 1)
        room.recognise("show the weather")
        room.sound(Self.quiet, 1)
        #expect(room.heard == ["open Chrome and show the weather"])
    }

    @Test func anUnfinishedSentenceIsNotHeldForever() {
        var room = Room()
        room.sound(Self.talking, 1)
        room.recognise("open Chrome and")
        room.sound(Self.quiet, 2)
        #expect(room.heard == ["open Chrome and"])
    }

    @Test func stopIsNoticedWhileTheUserIsStillSpeaking() throws {
        var room = Room()
        room.sound(Self.talking, 0.4)
        room.recognise("wait")
        room.recognise("wait, the other")
        #expect(room.log.filter { $0.event == .interrupted }.count == 1)
        room.sound(Self.quiet, 1)
        #expect(room.heard == ["wait, the other"])
    }

    @Test func soundWithoutWordsIsDropped() {
        var room = Room()
        room.sound(Self.talking, 1)
        room.sound(Self.quiet, 2)
        room.sound(Self.talking, 1)
        room.recognise("hmm")
        room.sound(Self.quiet, 2)
        #expect(room.heard.isEmpty)
    }

    @Test func constantNoiseDoesNotHoldBackAFinishedSentence() {
        var room = Room()
        room.sound(Self.talking, 1)
        room.recognise("what time is it")
        room.sound(Self.talking - 4, 2)
        #expect(room.heard == ["what time is it"])
    }

    @Test func aLateFinalTextStillArrives() {
        var listener = Listener { _ in false }
        for _ in 0..<50 { _ = listener.hear(level: Self.talking, for: Self.frame) }
        var events: [Listener.Event] = []
        for _ in 0..<60 { events += listener.hear(level: Self.quiet, for: Self.frame) }
        events += listener.flushed()
        #expect(!events.contains { if case .heard = $0 { true } else { false } })
        #expect(listener.final("yes") == [.heard("yes")])
    }

    @Test func aRecogniserThatNeverAnswersDoesNotLoseTheWords() {
        var listener = Listener { _ in false }
        for _ in 0..<50 { _ = listener.hear(level: Self.talking, for: Self.frame) }
        _ = listener.partial("close the window")
        var events: [Listener.Event] = []
        for _ in 0..<200 { events += listener.hear(level: Self.quiet, for: Self.frame) }
        #expect(events.contains(.heard("close the window")))
    }

    /// The recogniser took too long, so the sentence was handed over without its final text. That text then arrives after all.
    @Test func aFinalTextThatComesTooLateIsNotASecondRequest() {
        var listener = Listener { _ in false }
        var events: [Listener.Event] = []
        func sound(_ level: Double, _ steps: Int) { for _ in 0..<steps { events += listener.hear(level: level, for: Self.frame) } }
        sound(Self.talking, 50)
        events += listener.partial("play some music")
        sound(Self.quiet, 80)
        events += listener.partial("play some music.")
        events += listener.final("Play some music.") + listener.flushed()
        sound(Self.quiet, 300)
        sound(Self.talking, 50)
        events += listener.partial("louder")
        sound(Self.quiet, 25)
        events += listener.final("Louder.") + listener.flushed()
        sound(Self.quiet, 300)
        #expect(events.compactMap { if case .heard(let text) = $0 { text } else { nil } } == ["play some music", "Louder."])
    }

    @Test func aFinalTextThatNeverComesDoesNotCostTheNextSentence() {
        var listener = Listener { _ in false }
        var events: [Listener.Event] = []
        func sound(_ level: Double, _ steps: Int) { for _ in 0..<steps { events += listener.hear(level: level, for: Self.frame) } }
        sound(Self.talking, 50)
        events += listener.partial("play some music")
        sound(Self.quiet, 100)
        sound(Self.talking, 50)
        events += listener.partial("louder")
        sound(Self.quiet, 25)
        events += listener.final("Louder.") + listener.flushed()
        #expect(events.compactMap { if case .heard(let text) = $0 { text } else { nil } } == ["play some music", "Louder."])
    }

    @Test func piecesFinishedEarlyAreJoinedWithTheRest() {
        var listener = Listener { _ in false }
        for _ in 0..<50 { _ = listener.hear(level: Self.talking, for: Self.frame) }
        #expect(listener.final("First sentence.").isEmpty)
        _ = listener.partial("second one")
        for _ in 0..<40 { _ = listener.hear(level: Self.quiet, for: Self.frame) }
        #expect(listener.final("Second one.") + listener.flushed() == [.heard("First sentence. Second one.")])
    }
}
