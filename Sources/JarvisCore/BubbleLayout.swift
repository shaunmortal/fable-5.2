import CoreText
import Foundation

/// The lines of a bubble and the room they need. All measures follow from the font size.
public struct BubbleLayout {
    public struct Line {
        public let text: String
        /// Where the pen is after each character, starting with 0 for none.
        let offsets: [Double]
        public var width: Double { offsets.last ?? 0 }
    }

    private static let fontSizes: [Bubble.Size: Double] = [.small: 14, .normal: 30, .big: 44, .huge: 84]
    private static let emojiSize = 170.0
    private static let charactersPerLine = 16.0  // in font sizes, which comes to about 30 letters

    public let fontSize: Double
    public let lines: [Line]
    public let isEmoji: Bool

    /// - Parameter widest: the most room the text may take on this display.
    public init(_ bubble: Bubble, widest: Double) {
        let size = bubble.isEmoji ? Self.emojiSize : Self.fontSizes[bubble.size] ?? 30
        fontSize = size
        isEmoji = bubble.isEmoji
        let room = min(size * Self.charactersPerLine, widest)
        lines = bubble.text.split(separator: "\n").flatMap { Self.wrap(String($0), font: Self.font(size), room: room) }
    }

    public static func font(_ size: Double) -> CTFont {
        CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }

    private static func wrap(_ paragraph: String, font: CTFont, room: Double) -> [Line] {
        let styled = NSAttributedString(string: paragraph, attributes: [.init(kCTFontAttributeName as String): font])
        let typesetter = CTTypesetterCreateWithAttributedString(styled)
        var lines: [Line] = [], start = 0
        while start < styled.length {
            let length = max(1, CTTypesetterSuggestLineBreak(typesetter, start, room))
            let part = styled.attributedSubstring(from: NSRange(location: start, length: length))
            let text = part.string.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { lines.append(Line(text: text, offsets: offsets(in: text, font: font))) }
            start += length
        }
        return lines
    }

    private static func offsets(in text: String, font: CTFont) -> [Double] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
        var index = 0
        return [0] + text.map { character in
            index += character.utf16.count
            return CTLineGetOffsetForStringIndex(line, index, nil)
        }
    }

    // MARK: - Measures

    public var lineHeight: Double { fontSize * (isEmoji ? 1.17 : 1.3) }
    public var inset: CGSize { isEmoji ? .zero : CGSize(width: fontSize * 0.75, height: fontSize * 0.43) }
    public var corner: Double { fontSize * 1.08 }
    /// The white tip that leads the text, and the black dot that rests beside the bubble afterwards.
    var tip: Double { fontSize * 0.43 }

    public var size: CGSize { size(lines: lines.count) }
    func size(lines count: Int) -> CGSize {
        CGSize(width: (lines.prefix(count).map(\.width).max() ?? 0) + 2 * inset.width, height: lineHeight * Double(count) + 2 * inset.height)
    }

    // MARK: - Following the pen

    var characters: Int { lines.reduce(0) { $0 + $1.text.count } }

    /// The line the pen is on after so many characters, and how far along it is.
    func place(after written: Double) -> (line: Int, x: Double) {
        var rest = written
        for (index, line) in lines.enumerated() {
            let count = Double(line.text.count)
            if rest <= count || index == lines.count - 1 {
                let whole = Int(min(rest, count)), part = min(rest, count) - Double(whole)
                let next = line.offsets[min(whole + 1, line.offsets.count - 1)]
                return (index, line.offsets[whole] + (next - line.offsets[whole]) * part)
            }
            rest -= count
        }
        return (0, 0)
    }

    func middle(ofLine index: Int) -> Double { inset.height + lineHeight * (Double(index) + 0.5) }
}
