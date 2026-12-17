import CoreGraphics
import Foundation
import Testing
@testable import JarvisCore

@Suite struct BubbleTextTests {
    /// A short answer goes soon after it is read, a paragraph stays longer, and nothing stays for good.
    @Test func aBubbleStaysAsLongAsItTakesToRead() {
        let short = BubbleText.stay(BubbleText.parse("Ayush Kumar built me and owns me."))
        let question = BubbleText.stay(BubbleText.parse("No pop-up is open now. Do you want a box drawn around the login panel?"))
        let paragraph = BubbleText.stay(BubbleText.parse(String(repeating: "A long answer that takes a while to read. ", count: 20)))
        #expect(short > .seconds(2) && short < .seconds(4))
        #expect(question > short && question < .seconds(8))
        #expect(paragraph == .seconds(20))
        #expect(BubbleText.stay(BubbleText.parse("[huge] 3")) < .seconds(2))
    }

    @Test func plainTextBecomesOneBubble() {
        #expect(BubbleText.parse("Sure, which game?") == [Bubble(text: "Sure, which game?")])
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func linesMayEndInAnyWay(ending: String) {
        #expect(BubbleText.parse(["One", "two", "", "Three", "[10,20] Four"].joined(separator: ending)).map(\.text) == ["One\ntwo", "Three", "Four"])
    }

    @Test func onlyOrdinaryDigitsAreAPosition() {
        #expect(BubbleText.parse("[٣,٤] hi") == [Bubble(text: "[٣,٤] hi")])
    }

    @Test func aPositionAndSizeCanLeadABubble() {
        #expect(BubbleText.parse("[640,400] 30°C\nFair") == [Bubble(text: "30°C\nFair", at: CGPoint(x: 640, y: 400))])
        #expect(BubbleText.parse("[640, 400 huge] READY!") == [Bubble(text: "READY!", at: CGPoint(x: 640, y: 400), size: .huge)])
        #expect(BubbleText.parse("[big] Tie!") == [Bubble(text: "Tie!", size: .big)])
        #expect(BubbleText.parse("[12,30 small] needs sign-in") == [Bubble(text: "needs sign-in", at: CGPoint(x: 12, y: 30), size: .small)])
    }

    @Test func blankLinesSeparateBubbles() {
        let bubbles = BubbleText.parse("[10,20] 1 hr 58 min\n\n[500,20] Bengaluru · 30°C")
        #expect(bubbles.map(\.text) == ["1 hr 58 min", "Bengaluru · 30°C"])
        #expect(bubbles[1].at == CGPoint(x: 500, y: 20))
    }

    @Test func aPositionOnALineOfItsOwnAlsoStartsABubble() {
        let bubbles = BubbleText.parse("[10,20] 1 hr 58 min\nvia NH 44\n[500, 20 small] 2 hr")
        #expect(bubbles.map(\.text) == ["1 hr 58 min\nvia NH 44", "2 hr"])
        #expect(bubbles.last?.at == CGPoint(x: 500, y: 20))
        #expect(BubbleText.parse("[10,20] 1 hr 58 min\n[500,").map(\.text) == ["1 hr 58 min"], "the rest of the position is still arriving")
        for text in ["x lies in [0, 5]", "Sources:\n[1] Wikipedia\n[2] NDTV"] { #expect(BubbleText.parse(text).map(\.text) == [text]) }
    }

    @Test func emojiAloneIsDrawnLargeWithoutABubble() {
        #expect(BubbleText.parse("✊") == [Bubble(text: "✊", isEmoji: true)])
        #expect(BubbleText.parse("🖐🏽") == [Bubble(text: "🖐🏽", isEmoji: true)])
        #expect(BubbleText.parse("[3,4] ✌️\n\nTie!").map(\.isEmoji) == [true, false])
        #expect(BubbleText.parse("3")[0].isEmoji == false)
        #expect(BubbleText.parse("Nice 👍")[0].isEmoji == false)
    }

    @Test func aHalfStreamedDirectiveIsNotShownAsText() {
        #expect(BubbleText.parse("[64").isEmpty)
        #expect(BubbleText.parse("Done\n\n[640,40").map(\.text) == ["Done"])
        #expect(BubbleText.parse("[640,400]").isEmpty)
    }

    @Test func ordinaryBracketsStayInTheText() {
        for text in ["[sic] fine", "[ ] todo", "[] x"] { #expect(BubbleText.parse(text).map(\.text) == [text]) }
    }

    @Test func aPositionThatCannotBeOnAScreenIsNone() {
        #expect(BubbleText.parse("[99999999999999999999, 5] hi").map(\.at) == [nil])
        #expect(BubbleText.parse("[1, 2 normal] hi") == [Bubble(text: "hi", at: CGPoint(x: 1, y: 2))])
    }

    @Test func aVeryLongReplyDoesNotHoldEverythingUp() {
        var bubbles: [Bubble] = []
        let spent = ContinuousClock().measure { bubbles = BubbleText.parse(String(repeating: "a\n\n", count: 7000)) }
        #expect(spent < .milliseconds(200))
        #expect(bubbles.count < 50)
    }

    @Test func markdownMarksAreRemoved() {
        #expect(BubbleText.parse("**Done** with `Notes`").map(\.text) == ["Done with Notes"])
    }
}

@Suite struct ShapeTests {
    private let square = CGRect(x: 0, y: 0, width: 100, height: 100)

    @Test func theFlowerHasSixPetalsAndFillsItsFrame() {
        let path = Shapes.flower(in: square)
        #expect(square.insetBy(dx: -2, dy: -2).contains(path.boundingBoxOfPath))
        #expect(path.boundingBoxOfPath.width > 90)
        let centre = CGPoint(x: 50, y: 50)
        func reaches(_ angle: Double, _ radius: Double) -> Bool {
            path.contains(CGPoint(x: centre.x + cos(angle) * radius, y: centre.y + sin(angle) * radius))
        }
        // Follow the outline just inside the petal tips: it is inside six times and outside six times.
        let inside = (0..<360).map { reaches(Double($0) * .pi / 180, 46) }
        let petals = zip(inside, inside.dropFirst() + inside.prefix(1)).count { !$0 && $1 }
        #expect(petals == 6)
    }

    @Test func theCursorPointsToItsTopLeftCorner() {
        let path = Shapes.cursor(in: square)
        #expect(path.contains(CGPoint(x: 15, y: 15)))
        #expect(!path.contains(CGPoint(x: 90, y: 90)))
        #expect(square.insetBy(dx: -1, dy: -1).contains(path.boundingBoxOfPath))
    }

    @Test func thePenPullsANeckOutOfTheBubbleAndThenLetsGo() {
        let body = CGRect(x: 0, y: 0, width: 200, height: 60)
        func joined(_ x: Double) -> Bool {
            let pen = CGPoint(x: x, y: 30)
            let neck = Shapes.neck(from: body, to: pen, radius: 15)
            return neck?.contains(CGPoint(x: (200 + x - 15) / 2, y: 30)) ?? false
        }
        #expect(joined(221))
        #expect(!joined(300))
        #expect(Shapes.neck(from: body, to: CGPoint(x: 100, y: 30), radius: 15) == nil)
    }

    @Test func theSkinOfABubbleWrapsTheTextAndThePen() {
        let text = CGRect(x: 0, y: 0, width: 100, height: 60)
        let pen = CGRect(x: 110, y: 15, width: 30, height: 30)
        let path = Shapes.hull(of: Shapes.outline(of: text, corner: 30) + Shapes.outline(of: pen, corner: 15))
        #expect(path.contains(CGPoint(x: 50, y: 5)))
        #expect(path.contains(CGPoint(x: 135, y: 30)))
        #expect(path.contains(CGPoint(x: 104, y: 45)))  // the gap between them is filled
        #expect(!path.contains(CGPoint(x: 1, y: 1)))  // corners stay round
        #expect(path.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 140, height: 60))
    }

    @Test(arguments: Drawing.Shape.allCases)
    func handDrawnMarksSurroundTheirTargetAndStayTheSame(shape: Drawing.Shape) {
        let target = CGRect(x: 300, y: 200, width: 240, height: 90)
        let path = Shapes.handDrawn(shape, around: target)
        #expect(path == Shapes.handDrawn(shape, around: target))
        #expect(path.boundingBoxOfPath.intersects(target.insetBy(dx: -20, dy: -20)))
        if shape == .box || shape == .circle { #expect(path.boundingBoxOfPath.insetBy(dx: -2, dy: -2).contains(target)) }
    }
}
