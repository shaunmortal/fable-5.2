import CoreGraphics
import Foundation

/// One speech bubble on the screen.
public struct Bubble: Sendable, Equatable {
    public enum Size: String, Sendable { case small, normal, big, huge }

    public var text: String
    /// In screenshot pixels. Without it the bubble goes to a free spot.
    public var at: CGPoint?
    public var size: Size
    /// Emoji on their own are drawn large, without a bubble.
    public var isEmoji: Bool

    public init(text: String, at: CGPoint? = nil, size: Size = .normal, isEmoji: Bool = false) {
        self.text = text
        self.at = at
        self.size = size
        self.isEmoji = isEmoji
    }
}

/// Turns the text of a reply into bubbles. Works on half-finished text too, because replies are shown while they stream.
public enum BubbleText {
    private static let mostEmoji = 3
    /// What is left of a longer reply goes into the last one.
    private static let mostBubbles = 24

    private static let arrival = 0.3, firstLook = 0.8, readingSpeed = 18.0  // seconds, seconds, characters per second
    private static let longestStay = 20.0  // seconds

    /// How long finished bubbles stay: the pen writes them, then there is time to read them. A short line goes soon, a paragraph stays.
    public static func stay(_ bubbles: [Bubble]) -> Duration {
        let characters = bubbles.map { Double($0.text.count) }
        let writing = characters.reduce(0) { $0 + arrival + min($1 / Handwriting.charactersPerSecond, Handwriting.longestWriting) }
        let reading = firstLook + characters.reduce(0, +) / readingSpeed
        return .seconds(min(longestStay, writing + reading))
    }

    public static func parse(_ reply: String) -> [Bubble] {
        // A blank line starts another bubble. So does a line that begins with a position, or with the first part of one that is still arriving.
        let start = /\n\s*\n|\n(?=\[\s*[0-9]{1,5}\s*,\s*[0-9]{1,5}\s*(?:small|normal|big|huge)?\s*\]|\[[0-9\s,a-z]*$)/
        let lines = reply.replacing("\r\n", with: "\n").replacing("\r", with: "\n")  // "\r\n" is a single character
        return lines.split(separator: start, maxSplits: mostBubbles - 1).compactMap { bubble(String($0)) }
    }

    private static func bubble(_ paragraph: String) -> Bubble? {
        var text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        var bubble = Bubble(text: "")
        if let match = text.prefixMatch(of: /\[\s*(?:([0-9]{1,5})\s*,\s*([0-9]{1,5})\s*(small|normal|big|huge)?|(small|normal|big|huge))\s*\]/) {
            if let x = match.1.flatMap({ Double($0) }), let y = match.2.flatMap({ Double($0) }) { bubble.at = CGPoint(x: x, y: y) }
            bubble.size = (match.3 ?? match.4).flatMap { Bubble.Size(rawValue: String($0)) } ?? .normal
            text = String(text[match.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if text.wholeMatch(of: /\[[0-9\s,a-z]*/) != nil {
            return nil  // a position that is still arriving
        }
        bubble.text = plain(text)
        bubble.isEmoji = isEmoji(bubble.text)
        return bubble.text.isEmpty ? nil : bubble
    }

    private static func plain(_ text: String) -> String {
        text.replacing("**", with: "").replacing("`", with: "").replacing(/(?m)^#+\s+/, with: "")
    }

    private static func isEmoji(_ text: String) -> Bool {
        (1...mostEmoji).contains(text.count) && text.allSatisfy { character in
            guard let first = character.unicodeScalars.first, first.properties.isEmoji, !first.isASCII else { return false }
            return first.properties.isEmojiPresentation || character.unicodeScalars.count > 1
        }
    }
}
