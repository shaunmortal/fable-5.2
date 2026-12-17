import CoreGraphics
import Foundation

/// The animation of one reply being written: a pen dot that turns into a bubble, leads the text, slips out and rests beside it.
/// Holds no layers and no clock, so every moment of it can be tested.
public struct Handwriting {
    public struct Placed {
        public var layout: BubbleLayout
        public var origin: CGPoint
        public init(layout: BubbleLayout, origin: CGPoint) {
            self.layout = layout
            self.origin = origin
        }
    }

    public struct Sheet {
        public fileprivate(set) var layout: BubbleLayout
        public fileprivate(set) var origin: CGPoint
        /// The bubble as it is right now; nil while there is none.
        public fileprivate(set) var body: CGRect?
        fileprivate var written = 0.0

        /// The bubble once everything is written.
        public var frame: CGRect { CGRect(origin: origin, size: layout.size) }
    }

    public struct Pen: Equatable {
        public var center: CGPoint
        /// Radius of the black dot.
        public var ink: Double
        /// Radius of the white dot inside it.
        public var tip: Double
    }

    private enum Stage { case arriving, writing, leaving }

    static let charactersPerSecond = 70.0
    static let longestWriting = 1.2  // seconds; longer texts are written faster
    private static let tipGrowth = 0.12, restingTime = 1.5  // seconds

    public private(set) var sheets: [Sheet] = []
    public private(set) var pen: Pen?
    private var current = 0
    private var stage = Stage.arriving
    private var isComplete = false
    private var rested = 0.0

    /// - Parameter pen: the pen of the reply before this one, to carry on from where it rests.
    public init(pen: Pen? = nil) { self.pen = pen }

    /// Sets what is to be written. Called again as more of the reply arrives.
    public mutating func show(_ placed: [Placed], isComplete: Bool) {
        self.isComplete = isComplete
        for (index, item) in placed.enumerated() {
            if sheets.indices.contains(index) {
                sheets[index].layout = item.layout
                sheets[index].origin = item.origin
            } else {
                sheets.append(Sheet(layout: item.layout, origin: item.origin))
            }
        }
    }

    public func isWritten(_ index: Int) -> Bool { index < current }

    /// Moves everything on. Returns false once nothing will move any more.
    @discardableResult
    public mutating func advance(by time: Double) -> Bool {
        guard sheets.indices.contains(current) else { return rest(time) }
        rested = 0
        switch stage {
        case .arriving: arrive(time)
        case .writing: write(time)
        case .leaving: leave(time)
        }
        return true
    }

    // MARK: - The pen's way

    private mutating func arrive(_ time: Double) {
        let layout = sheets[current].layout, origin = sheets[current].origin
        if layout.isEmoji {
            sheets[current].written = Double(layout.characters)
            pen = pen ?? Pen(center: restingPlace(beside: sheets[current]), ink: layout.tip / 2, tip: 0)
            stage = .leaving
            return
        }
        guard layout.characters > 0 else { return }
        let start = CGPoint(x: origin.x + layout.inset.width + layout.tip, y: origin.y + layout.middle(ofLine: 0))
        var pen = pen ?? Pen(center: start, ink: layout.tip, tip: 0)
        pen.center = pen.center.eased(to: start, time, within: 0.035)
        pen.ink = pen.ink.eased(to: layout.tip * 1.8, time, within: 0.045)
        if pen.center.distance(to: start) < 3 { pen.tip = min(layout.tip, pen.tip + layout.tip * time / Self.tipGrowth) }
        self.pen = pen
        guard pen.tip >= layout.tip else { return }
        sheets[current].body = CGRect(x: pen.center.x - pen.ink, y: pen.center.y - pen.ink, width: 2 * pen.ink, height: 2 * pen.ink)
        stage = .writing
    }

    private mutating func write(_ time: Double) {
        guard var pen else { return }
        let layout = sheets[current].layout, origin = sheets[current].origin
        let total = Double(layout.characters)
        let speed = max(Self.charactersPerSecond, total / Self.longestWriting)
        sheets[current].written = min(total, sheets[current].written + speed * time)
        let place = layout.place(after: sheets[current].written)
        let gap = layout.tip * 0.2
        let target = CGPoint(x: origin.x + layout.inset.width + place.x + gap + layout.tip, y: origin.y + layout.middle(ofLine: place.line))
        pen.center = pen.center.eased(to: target, time, within: 0.03)
        pen.ink = pen.ink.eased(to: layout.tip * 1.12, time, within: 0.04)
        self.pen = pen
        let behind = place.line > 0 ? layout.size(lines: place.line).width : 0
        let width = max(behind, target.x + layout.tip * 2 - origin.x)
        let wanted = CGRect(origin: origin, size: CGSize(width: width, height: layout.size(lines: place.line + 1).height))
        sheets[current].body = sheets[current].body?.eased(to: wanted, time, within: 0.045)
        let isLast = current == sheets.count - 1
        if isComplete || !isLast, sheets[current].written >= total, pen.center.distance(to: target) < 2 { stage = .leaving }
    }

    private mutating func leave(_ time: Double) {
        guard var pen else { return }
        let sheet = sheets[current]
        let target = restingPlace(beside: sheet)
        pen.center = pen.center.eased(to: target, time, within: 0.05)
        pen.ink = pen.ink.eased(to: sheet.layout.tip, time, within: 0.04)
        pen.tip = max(0, pen.tip - sheet.layout.tip * time / Self.tipGrowth)
        self.pen = pen
        sheets[current].body = sheets[current].body?.eased(to: sheet.frame, time, within: 0.04)
        guard pen.tip <= 0, pen.center.distance(to: target) < 1 else { return }
        if sheet.body != nil { sheets[current].body = sheet.frame }
        current += 1
        stage = .arriving
    }

    private mutating func rest(_ time: Double) -> Bool {
        guard var pen else { return false }
        rested += time
        if rested > Self.restingTime { pen.ink = pen.ink.eased(to: 0, time, within: 0.05) }
        self.pen = pen.ink < 0.5 ? nil : pen
        return true
    }

    private func restingPlace(beside sheet: Sheet) -> CGPoint {
        let layout = sheet.layout
        let gap = layout.fontSize * (layout.isEmoji ? 0.27 : 0.44)
        return CGPoint(x: sheet.frame.maxX + gap + layout.tip, y: sheet.origin.y + layout.middle(ofLine: max(0, layout.lines.count - 1)))
    }

    // MARK: - What to draw

    /// How much of a line is visible, in points from its left end.
    public func reveal(sheet index: Int, line: Int) -> Double {
        let sheet = sheets[index], width = sheet.layout.lines[line].width
        if index < current || (index == current && stage == .leaving) { return width }
        guard index == current, stage == .writing, let pen else { return 0 }
        let place = sheet.layout.place(after: sheet.written)
        guard line == place.line else { return line < place.line ? width : 0 }
        // On a new line the pen first has to come down to it.
        let height = sheet.origin.y + sheet.layout.middle(ofLine: line)
        guard abs(pen.center.y - height) < sheet.layout.lineHeight / 2 else { return 0 }
        return min(max(0, pen.center.x - pen.tip - sheet.origin.x - sheet.layout.inset.width), place.x)
    }

    /// The outline of a bubble, stretched around the pen while it is inside.
    public func skin(of index: Int) -> CGPath? {
        guard let body = sheets[index].body else { return nil }
        let corner = sheets[index].layout.corner
        guard index == current, stage == .writing, let pen else {
            let corner = min(corner, body.width / 2, body.height / 2)
            return CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        let dot = CGRect(x: pen.center.x - pen.ink, y: pen.center.y - pen.ink, width: 2 * pen.ink, height: 2 * pen.ink)
        return Shapes.hull(of: Shapes.outline(of: body, corner: corner) + Shapes.outline(of: dot, corner: pen.ink))
    }

    /// The liquid thread between the bubble and the pen that is leaving it.
    public var neck: CGPath? {
        guard stage == .leaving, let pen, sheets.indices.contains(current), let body = sheets[current].body else { return nil }
        return Shapes.neck(from: body, to: pen.center, radius: pen.ink, corner: sheets[current].layout.corner)
    }
}

// MARK: - Easing

extension BinaryFloatingPoint {
    /// Closes most of the distance to a value within `duration` seconds, at any frame rate.
    fileprivate func eased(to target: Self, _ time: Double, within duration: Double) -> Self {
        self + (target - self) * Self(1 - exp(-time / duration))
    }
}

extension CGPoint {
    fileprivate func eased(to target: CGPoint, _ time: Double, within duration: Double) -> CGPoint {
        CGPoint(x: x.eased(to: target.x, time, within: duration), y: y.eased(to: target.y, time, within: duration))
    }

    fileprivate func distance(to other: CGPoint) -> Double { hypot(x - other.x, y - other.y) }
}

extension CGRect {
    fileprivate func eased(to target: CGRect, _ time: Double, within duration: Double) -> CGRect {
        let start = origin.eased(to: target.origin, time, within: duration)
        let end = CGPoint(x: maxX, y: maxY).eased(to: CGPoint(x: target.maxX, y: target.maxY), time, within: duration)
        return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    }
}
