import CoreGraphics
import Testing
@testable import JarvisCore

@Suite struct BubbleLayoutTests {
    @Test func shortTextIsOneLineInACapsule() {
        let layout = BubbleLayout(Bubble(text: "Sure, which game?"), widest: 480)
        #expect(layout.lines.map(\.text) == ["Sure, which game?"])
        #expect(abs(layout.size.height - layout.corner * 2) < 1)
        #expect(layout.size.width > layout.lines[0].width)
    }

    @Test func longTextWrapsAtWordsAndKeepsTheLineBreaksItHas() {
        let layout = BubbleLayout(Bubble(text: "1 hr 58 min\nMapped Bannerghatta Road to the airport over the ring road"), widest: 480)
        #expect(layout.lines[0].text == "1 hr 58 min")
        #expect(layout.lines.count > 2)
        #expect(layout.lines.allSatisfy { $0.width <= 480 && !$0.text.hasSuffix(" ") })
        #expect(layout.lines.dropFirst().map(\.text).joined(separator: " ") == "Mapped Bannerghatta Road to the airport over the ring road")
    }

    @Test func sizesGrowFromSmallToHuge() {
        let heights = [Bubble.Size.small, .normal, .big, .huge].map { BubbleLayout(Bubble(text: "Tie!", size: $0), widest: 900).size.height }
        #expect(heights == heights.sorted())
        #expect(Set(heights).count == 4)
    }
}

@Suite struct HandwritingTests {
    private static let frame = 1.0 / 60

    private func sheets(_ texts: [String], emoji: Bool = false) -> [Handwriting.Placed] {
        texts.enumerated().map { index, text in
            Handwriting.Placed(layout: BubbleLayout(Bubble(text: text, isEmoji: emoji), widest: 480), origin: CGPoint(x: 100, y: 100 + 200 * Double(index)))
        }
    }

    /// Seconds until `isDone`, or nil when that takes more than ten.
    private func time(_ writing: inout Handwriting, until isDone: (Handwriting) -> Bool) -> Double? {
        for step in 1...600 {
            writing.advance(by: Self.frame)
            if isDone(writing) { return Double(step) * Self.frame }
        }
        return nil
    }

    @Test func aShortWordIsWrittenInAboutHalfASecond() throws {
        var writing = Handwriting()
        writing.show(sheets(["Tie!"]), isComplete: true)
        let seconds = try #require(time(&writing) { $0.isWritten(0) })
        #expect((0.2...0.7).contains(seconds))
    }

    @Test func thePenFliesOnFromWhereThePreviousReplyLeftIt() throws {
        let old = CGPoint(x: 900, y: 700)
        var writing = Handwriting(pen: .init(center: old, ink: 12, tip: 0))
        writing.show(sheets(["Tie!"]), isComplete: true)
        writing.advance(by: Self.frame)
        let pen = try #require(writing.pen)
        #expect(pen.center.x < old.x && pen.center.x > 150, "it jumped to \(pen.center)")
        #expect(time(&writing) { $0.isWritten(0) } != nil)
    }

    @Test func threeLinesTakeLittleMoreThanASecond() throws {
        var writing = Handwriting()
        writing.show(sheets(["1 hr 58 min · 82.5 km\nvia NH48 · tolls\nMapped Bannerghatta Rd to BLR"]), isComplete: true)
        let seconds = try #require(time(&writing) { $0.isWritten(0) })
        #expect((0.8...1.8).contains(seconds))
    }

    @Test func textOnlyAppearsWhereThePenHasBeen() throws {
        var writing = Handwriting()
        writing.show(sheets(["Rock beats scissors\nyou win"]), isComplete: true)
        var last = [0.0, 0.0]
        while !writing.isWritten(0) {
            writing.advance(by: Self.frame)
            let shown = [writing.reveal(sheet: 0, line: 0), writing.reveal(sheet: 0, line: 1)]
            #expect(shown[0] >= last[0] - 0.5 && shown[1] >= last[1] - 0.5)  // never goes back
            if shown[1] > 0 { #expect(shown[0] >= writing.sheets[0].layout.lines[0].width) }  // one line after the other
            last = shown
        }
        #expect(last == writing.sheets[0].layout.lines.map(\.width))
    }

    @Test func thePenStaysInsideTheSkinWhileWriting() throws {
        var writing = Handwriting()
        writing.show(sheets(["Please complete the human check"]), isComplete: true)
        while !writing.isWritten(0) {
            writing.advance(by: Self.frame)
            guard let pen = writing.pen, let skin = writing.skin(of: 0), writing.reveal(sheet: 0, line: 0) < writing.sheets[0].layout.lines[0].width else { continue }
            #expect(skin.contains(pen.center))
        }
    }

    @Test func theNextBubbleStartsWhenThePenHasLeftTheFirst() throws {
        var writing = Handwriting()
        writing.show(sheets(["One", "Two"]), isComplete: true)
        let first = try #require(time(&writing) { $0.isWritten(0) })
        #expect(writing.skin(of: 1) == nil)
        let second = try #require(time(&writing) { $0.isWritten(1) })
        #expect(first > 0 && second > 0)
    }

    @Test func thePenWaitsForTheRestOfAnUnfinishedReply() {
        var writing = Handwriting()
        writing.show(sheets(["Looking for"]), isComplete: false)
        #expect(time(&writing) { $0.isWritten(0) } == nil)
        #expect(writing.pen != nil)
        writing.show(sheets(["Looking for trains"]), isComplete: true)
        #expect(time(&writing) { $0.isWritten(0) } != nil)
    }

    @Test func thePenRestsBesideTheBubbleAndThenGoesAway() throws {
        var writing = Handwriting()
        writing.show(sheets(["Done"]), isComplete: true)
        _ = time(&writing) { $0.isWritten(0) }
        let pen = try #require(writing.pen), skin = try #require(writing.skin(of: 0))
        #expect(pen.center.x - pen.ink > skin.boundingBoxOfPath.maxX)
        let seconds = try #require(time(&writing) { $0.pen == nil })
        #expect((1...2.5).contains(seconds))
        let moves = writing.advance(by: Self.frame)
        #expect(!moves)
    }

    @Test func anEmojiIsThereAtOnceAndHasNoBubble() throws {
        var writing = Handwriting()
        writing.show(sheets(["✋"], emoji: true), isComplete: true)
        writing.advance(by: Self.frame)
        #expect(writing.skin(of: 0) == nil)
        #expect(writing.reveal(sheet: 0, line: 0) == writing.sheets[0].layout.lines[0].width)
    }
}
