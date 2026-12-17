import Foundation

/// Decides when the user has finished a sentence, from loudness and the recogniser's half-finished text.
/// Time is counted in sound, not with clocks, so the same sound always gives the same answer.
public struct Listener: Sendable {
    public enum Event: Sendable, Equatable {
        case began
        /// The words so far, while the user is still speaking.
        case hearing(String)
        /// "Wait", "ruko" and the like, noticed before the sentence is over.
        case interrupted
        /// Ask the recogniser for its final text now. Left alone it would take two seconds.
        case flush
        case heard(String)
    }

    private static let longestFlush = 0.5
    /// How long to wait for the rest of "open Chrome and".
    private static let unfinishedPatience = 0.9
    /// Words that stop changing for this long are a finished sentence, however loud the room is.
    private static let steadyWords = 0.8

    private let isCommand: @Sendable (String) -> Bool
    private var endpointer = Endpointer()
    private var finished: [String] = []
    private var partial = ""
    private var sinceWords = 0.0
    private var sinceFlush = 0.0
    /// The user seems to be done. Set back when they speak on.
    private var isOver = false
    private var isFlushing = false
    /// The sentence was handed over before the recogniser was done with it. Its final text is still to come and says nothing new.
    private var isFinalOverdue = false
    private var didInterrupt = false

    /// - Parameter isCommand: true when the words already are a complete command that needs no more waiting.
    public init(isCommand: @escaping @Sendable (String) -> Bool) { self.isCommand = isCommand }

    private var words: String {
        (finished + [partial]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The loudness (dB, full scale) of the next stretch of sound.
    public mutating func hear(level: Double, for duration: Double) -> [Event] {
        sinceWords += duration
        sinceFlush += duration
        switch endpointer.hear(level: level, for: duration) {
        case .began:
            isOver = false
            return [.began]
        case .ended: return flush()
        case nil: break
        }
        if words.isEmpty { return [] }
        if isOver { return sinceFlush > (isFlushing ? Self.longestFlush : Self.unfinishedPatience) ? finish() : [] }
        return sinceWords > Self.steadyWords ? flush() : []
    }

    /// The recogniser's current guess for the words since its last final text.
    public mutating func partial(_ text: String) -> [Event] {
        guard text != partial else { return [] }
        partial = text
        sinceWords = 0
        if !isFlushing { isOver = false }
        endpointer.patience = isCommand(words) ? Endpointer.shortPatience : Endpointer.patience
        return text.isEmpty ? [] : interruption() + [.hearing(words)]
    }

    /// Text the recogniser will not change any more.
    public mutating func final(_ text: String) -> [Event] {
        partial = ""
        if isFinalOverdue {
            isFinalOverdue = false
            return []
        }
        finished.append(text)
        sinceWords = 0
        return interruption() + (isOver && !isFlushing ? settle() : [])
    }

    /// The recogniser has handed over everything it was asked for.
    public mutating func flushed() -> [Event] {
        isFlushing = false
        return isOver && partial.isEmpty && !words.isEmpty ? settle() : []
    }

    private mutating func interruption() -> [Event] {
        guard !didInterrupt, SpokenWords.interrupts(words) else { return [] }
        didInterrupt = true
        return [.interrupted]
    }

    private mutating func flush() -> [Event] {
        sinceFlush = 0
        isOver = true
        isFlushing = true
        isFinalOverdue = false
        return [.flush]
    }

    /// Hands the sentence over, unless more of it is clearly coming.
    private mutating func settle() -> [Event] {
        SpokenWords.isUnfinished(words) && sinceFlush < Self.unfinishedPatience ? [] : finish()
    }

    private mutating func finish() -> [Event] {
        let sentence = words
        isFinalOverdue = isFlushing && !partial.isEmpty
        finished = []
        partial = ""
        isOver = false
        isFlushing = false
        didInterrupt = false
        endpointer.patience = Endpointer.patience
        return sentence.isEmpty || SpokenWords.isNoise(sentence) ? [] : [.heard(sentence)]
    }
}
