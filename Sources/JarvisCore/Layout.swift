import CoreGraphics
import Foundation

extension CGRect {
    public var middle: CGPoint { CGPoint(x: midX, y: midY) }
}

/// Where a window can be put.
public enum Placement: String, Sendable, CaseIterable {
    case left, right, top, bottom, maximize, center
    case topLeft = "top_left", topRight = "top_right", bottomLeft = "bottom_left", bottomRight = "bottom_right"
    case leftThird = "left_third", centerThird = "center_third", rightThird = "right_third"
    case leftTwoThirds = "left_two_thirds", rightTwoThirds = "right_two_thirds"

    /// The share of the usable screen area, as x, y, width and height between 0 and 1.
    private var share: (Double, Double, Double, Double) {
        switch self {
        case .left: (0, 0, 1 / 2, 1)
        case .right: (1 / 2, 0, 1 / 2, 1)
        case .top: (0, 0, 1, 1 / 2)
        case .bottom: (0, 1 / 2, 1, 1 / 2)
        case .maximize: (0, 0, 1, 1)
        case .center: (1 / 5, 1 / 10, 3 / 5, 4 / 5)
        case .topLeft: (0, 0, 1 / 2, 1 / 2)
        case .topRight: (1 / 2, 0, 1 / 2, 1 / 2)
        case .bottomLeft: (0, 1 / 2, 1 / 2, 1 / 2)
        case .bottomRight: (1 / 2, 1 / 2, 1 / 2, 1 / 2)
        case .leftThird: (0, 0, 1 / 3, 1)
        case .centerThird: (1 / 3, 0, 1 / 3, 1)
        case .rightThird: (2 / 3, 0, 1 / 3, 1)
        case .leftTwoThirds: (0, 0, 2 / 3, 1)
        case .rightTwoThirds: (1 / 3, 0, 2 / 3, 1)
        }
    }

    public func frame(in area: CGRect) -> CGRect {
        let (x, y, width, height) = share
        return CGRect(x: area.minX + area.width * x, y: area.minY + area.height * y,
                      width: area.width * width, height: area.height * height).integral
    }
}

/// Converts between screenshot pixels (what the model sees) and screen points (what macOS uses).
/// Both have their origin at the top left.
public struct ScreenMap: Sendable, Equatable {
    /// 1280 is what Anthropic recommends for general desktop use: sharp enough to read, small enough to be quick.
    public static let longestEdge = 1280.0

    public let display: CGRect
    public let image: CGSize

    public init(display: CGRect, longestEdge: Double = longestEdge) {
        self.display = display
        image = Self.fit(display.size, longestEdge: longestEdge)
    }

    private static func fit(_ size: CGSize, longestEdge: Double) -> CGSize {
        let scale = min(1, longestEdge / max(size.width, size.height, 1))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    private var scale: CGSize {
        CGSize(width: display.width / image.width, height: display.height / image.height)
    }

    public func toScreen(_ point: CGPoint) throws(ActionError) -> CGPoint {
        guard (0...image.width).contains(point.x), (0...image.height).contains(point.y) else {
            // Not as whole numbers: there is none for what a model may come up with, such as 1e300.
            throw ActionError(String(format: "(%g, %g) is outside the %gx%g screenshot.", point.x, point.y, image.width, image.height))
        }
        return CGPoint(x: display.minX + point.x * scale.width, y: display.minY + point.y * scale.height)
    }

    public func toScreen(_ rect: CGRect) throws(ActionError) -> CGRect {
        let start = try toScreen(rect.origin)
        let end = try toScreen(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    }

    public func toImage(_ point: CGPoint) -> CGPoint {
        CGPoint(x: ((point.x - display.minX) / scale.width).rounded(), y: ((point.y - display.minY) / scale.height).rounded())
    }

    public func toImage(_ rect: CGRect) -> CGRect {
        let start = toImage(rect.origin)
        let end = toImage(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    }

    /// The size of a zoomed picture: the region's shape, as large as a normal screenshot allows.
    public func zoomSize(for region: CGRect) -> CGSize {
        let scale = min(image.width / max(region.width, 1), image.height / max(region.height, 1))
        return CGSize(width: max(1, (region.width * scale).rounded()), height: max(1, (region.height * scale).rounded()))
    }
}
