import CoreGraphics
import Foundation

/// The outlines Jarvis draws with. Coordinates grow to the right and downwards, as on a screenshot.
public enum Shapes {
    // MARK: - Orb

    public static func flower(in rect: CGRect, petals: Int = 6) -> CGPath {
        let steps = 240
        let depth = 0.2  // how far the valleys between petals reach in
        let valleySoftness = 0.03
        let path = CGMutablePath()
        path.addLines(between: (0..<steps).map { step in
            let angle = Double(step) / Double(steps) * 2 * .pi
            let wave = cos(angle * Double(petals) / 2)
            let bulge = ((wave * wave + valleySoftness) / (1 + valleySoftness)).squareRoot()
            let radius = rect.width / 2 * (1 - depth + depth * bulge)
            return CGPoint(x: rect.midX + cos(angle) * radius, y: rect.midY + sin(angle) * radius)
        })
        path.closeSubpath()
        return path
    }

    // MARK: - Cursor

    /// A rounded arrowhead whose tip is the top left corner of `rect`.
    public static func cursor(in rect: CGRect) -> CGPath {
        let rounding = 0.26
        let corners = [(0.14, 0.14), (0.86, 0.4), (0.56, 0.56), (0.4, 0.86)]
        let outline = CGMutablePath()
        outline.addLines(between: corners.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
        outline.closeSubpath()
        let edge = outline.copy(strokingWithWidth: rounding * rect.width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return outline.union(edge)
    }

    // MARK: - Pen

    /// Points along a rectangle with round corners, for `hull`.
    public static func outline(of rect: CGRect, corner: Double) -> [CGPoint] {
        let steps = 10
        let corner = min(corner, rect.width / 2, rect.height / 2)
        let centers = [CGPoint(x: rect.maxX - corner, y: rect.maxY - corner), CGPoint(x: rect.minX + corner, y: rect.maxY - corner),
                       CGPoint(x: rect.minX + corner, y: rect.minY + corner), CGPoint(x: rect.maxX - corner, y: rect.minY + corner)]
        return centers.enumerated().flatMap { quarter, center in
            (0...steps).map { step in
                let angle = (Double(quarter) + Double(step) / Double(steps)) * .pi / 2
                return CGPoint(x: center.x + cos(angle) * corner, y: center.y + sin(angle) * corner)
            }
        }
    }

    /// The tightest skin around some points, as if a rubber band were put around them.
    public static func hull(of points: [CGPoint]) -> CGPath {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        func half(_ points: some Sequence<CGPoint>) -> [CGPoint] {
            var edge: [CGPoint] = []
            for point in points {
                while edge.count > 1 {
                    let a = edge[edge.count - 2], b = edge[edge.count - 1]
                    guard (b.x - a.x) * (point.y - a.y) <= (b.y - a.y) * (point.x - a.x) else { break }
                    edge.removeLast()
                }
                edge.append(point)
            }
            return edge.dropLast()
        }
        let path = CGMutablePath()
        path.addLines(between: half(sorted) + half(sorted.reversed()))
        path.closeSubpath()
        return path
    }

    /// The liquid link between a bubble and the pen dot leaving through its right side, or nil once it has snapped.
    public static func neck(from body: CGRect, to pen: CGPoint, radius: Double, corner: Double? = nil) -> CGPath? {
        let reach = radius * 1.2
        let gap = pen.x - radius - body.maxX
        guard pen.x > body.maxX, gap < reach else { return nil }
        let tension = 1 - max(0, gap) / reach
        let corner = min(corner ?? body.height / 2, body.height / 2)
        let root = CGPoint(x: body.maxX - corner, y: min(max(pen.y, body.minY + corner), body.maxY - corner))
        let spread = 0.35 + 0.35 * tension  // radians
        let waist = radius * 0.6 * tension
        let middle = (body.maxX + pen.x - radius) / 2
        func onBody(_ side: Double) -> CGPoint { CGPoint(x: root.x + cos(spread) * corner, y: root.y + side * sin(spread) * corner) }
        func onPen(_ side: Double) -> CGPoint { CGPoint(x: pen.x - cos(1.1) * radius, y: pen.y + side * sin(1.1) * radius) }
        let path = CGMutablePath()
        path.move(to: onBody(-1))
        path.addQuadCurve(to: onPen(-1), control: CGPoint(x: middle, y: pen.y - waist))
        path.addLine(to: onPen(1))
        path.addQuadCurve(to: onBody(1), control: CGPoint(x: middle, y: pen.y + waist))
        path.closeSubpath()
        return path
    }

    // MARK: - Marks

    /// A mark that looks drawn by hand: sides bulge and the ends do not quite meet.
    public static func handDrawn(_ shape: Drawing.Shape, around target: CGRect) -> CGPath {
        switch shape {
        case .box: box(around: target.insetBy(dx: -9, dy: -7))
        case .circle: circle(around: target)
        case .underline: underline(below: target)
        case .arrow: arrow(to: target)
        }
    }

    private static func box(around rect: CGRect) -> CGPath {
        let bulge = min(7, min(rect.width, rect.height) * 0.06)
        let corner = min(8, rect.height * 0.15)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + 1, y: rect.minY + 3))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - corner, y: rect.minY - 1), control: CGPoint(x: rect.midX - rect.width * 0.1, y: rect.minY - bulge))
        path.addQuadCurve(to: CGPoint(x: rect.maxX + 1, y: rect.minY + corner), control: CGPoint(x: rect.maxX + 1, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: rect.maxY - corner), control: CGPoint(x: rect.maxX + bulge, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - corner - 1, y: rect.maxY + 1), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + corner, y: rect.maxY), control: CGPoint(x: rect.midX + rect.width * 0.1, y: rect.maxY + bulge))
        path.addQuadCurve(to: CGPoint(x: rect.minX - 1, y: rect.maxY - corner), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX - 3, y: rect.minY - 4), control: CGPoint(x: rect.minX - bulge, y: rect.midY))
        return path
    }

    private static func circle(around target: CGRect) -> CGPath {
        let steps = 72
        let overlap = 0.35  // radians drawn twice
        let start = -2.4  // the upper left
        let width = target.width / 2 * 1.25 + 6, height = target.height / 2 * 1.35 + 6
        let path = CGMutablePath()
        path.addLines(between: (0...steps).map { step in
            let progress = Double(step) / Double(steps)
            let angle = start + progress * (2 * .pi + overlap)
            let drift = 1 + 0.05 * progress
            return CGPoint(x: target.midX + cos(angle) * width * drift, y: target.midY + sin(angle) * height * drift)
        })
        return path
    }

    private static func underline(below target: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: target.minX - 2, y: target.maxY + 5))
        path.addCurve(to: CGPoint(x: target.maxX + 3, y: target.maxY + 3),
                      control1: CGPoint(x: target.minX + target.width * 0.3, y: target.maxY + 1),
                      control2: CGPoint(x: target.minX + target.width * 0.65, y: target.maxY + 8))
        return path
    }

    private static func arrow(to target: CGRect) -> CGPath {
        let length = 90.0
        let side = target.minX > length + 20 ? -1.0 : 1.0  // come from the left unless the screen ends there
        let tip = CGPoint(x: side < 0 ? target.minX - 5 : target.maxX + 5, y: target.midY)
        let tail = CGPoint(x: tip.x + side * length, y: tip.y + length * 0.55)
        let path = CGMutablePath()
        path.move(to: tail)
        path.addQuadCurve(to: tip, control: CGPoint(x: tip.x + side * length * 0.6, y: tip.y + 4))
        path.move(to: CGPoint(x: tip.x + side * 15, y: tip.y - 9))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x + side * 13, y: tip.y + 12))
        return path
    }
}
