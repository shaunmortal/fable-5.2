import AppKit
import JarvisCore
import SwiftUI

/// The bubbles of one reply, written live on a canvas. `Handwriting` decides what moves where, this draws it.
final class Bubbles {
    private static let margin = 12.0
    /// Where a bubble without a place of its own goes, as a share of the display.
    private static let usualPlace = CGPoint(x: 0.355, y: 0.42)
    private static let closeOffset = CGSize(width: 20, height: -20)

    private struct Node {
        let layer = CALayer()
        let skin = CAShapeLayer()
        var text: [CALayer] = []
        var lines: [String] = []
        var close: FloatingPanel?
        var isClosed = false
    }

    private let canvas: Canvas
    /// Where bubbles without a place of their own begin.
    private let start: CGPoint
    private let neck = CAShapeLayer(), ink = CAShapeLayer(), tip = CAShapeLayer()
    private var writing: Handwriting
    private var nodes: [Node] = []
    private var link: CADisplayLink?
    private var lastFrame = 0.0

    /// - Parameters:
    ///   - last: the bubbles these take the place of, whose pen flies on to the new ones.
    ///   - other: a bubble of another writer, to stay clear of.
    init(on canvas: Canvas, after last: Bubbles? = nil, below other: CGRect? = nil) {
        self.canvas = canvas
        let size = canvas.root.bounds.size
        start = other.map { CGPoint(x: $0.minX, y: $0.maxY + 2 * Self.margin) } ?? CGPoint(x: size.width * Self.usualPlace.x, y: size.height * Self.usualPlace.y)
        writing = Handwriting(pen: last.flatMap { $0.canvas === canvas ? $0.writing.pen : nil })
        CATransaction.instantly {
            for layer in [neck, ink, tip] {
                layer.fillColor = (layer === tip ? NSColor.white : .black).cgColor
                layer.zPosition = 1
                canvas.root.addSublayer(layer)
            }
        }
    }

    /// The lowest bubble that is still there.
    var lowest: CGRect? { nodes.indices.filter { !nodes[$0].isClosed }.map { writing.sheets[$0].frame }.max { $0.maxY < $1.maxY } }

    /// - Parameter bubbles: with places in points on this canvas.
    func show(_ bubbles: [Bubble], isComplete: Bool) {
        let room = canvas.root.bounds.insetBy(dx: Self.margin, dy: Self.margin)
        var placed: [Handwriting.Placed] = []
        for (index, bubble) in bubbles.enumerated() {
            // The last word may still be growing, and a bubble must not write half of it.
            let isWhole = isComplete || index < bubbles.count - 1
            var bubble = bubble
            if !isWhole { bubble.text = bubble.text.lastIndex(where: \.isWhitespace).map { String(bubble.text[..<$0]) } ?? "" }
            let layout = BubbleLayout(bubble, widest: room.width * 0.6)
            placed.append(.init(layout: layout, origin: origin(bubble.at, layout.size, after: placed.last, in: room)))
        }
        writing.show(placed, isComplete: isComplete)
        while nodes.count < placed.count { addNode() }
        for index in placed.indices { layOutText(of: index) }
        drawPen()
        guard link == nil else { return }
        lastFrame = CACurrentMediaTime()
        link = canvas.link(self, #selector(tick))
    }

    private func origin(_ wish: CGPoint?, _ size: CGSize, after last: Handwriting.Placed?, in room: CGRect) -> CGPoint {
        let below = last.map { CGPoint(x: $0.origin.x, y: $0.origin.y + $0.layout.size.height + 2 * Self.margin) }
        let start = wish ?? below ?? start
        return CGPoint(x: max(room.minX, min(start.x, room.maxX - size.width)), y: max(room.minY, min(start.y, room.maxY - size.height)))
    }

    // MARK: - Layers

    private func addNode() {
        let node = Node()
        CATransaction.instantly {
            node.layer.frame = canvas.root.bounds
            node.skin.fillColor = NSColor.black.cgColor
            node.skin.shadowOpacity = 0.16
            node.skin.shadowRadius = 12
            node.skin.shadowOffset = CGSize(width: 0, height: 5)
            node.layer.addSublayer(node.skin)
            canvas.root.addSublayer(node.layer)
        }
        nodes.append(node)
    }

    /// Draws the text of each line once. Afterwards only the width of the window onto it changes.
    private func layOutText(of index: Int) {
        let sheet = writing.sheets[index], layout = sheet.layout
        let lines = layout.lines.map(\.text)
        guard lines != nodes[index].lines else { return }
        CATransaction.instantly {
            nodes[index].text.forEach { $0.removeFromSuperlayer() }
            nodes[index].lines = lines
            nodes[index].text = layout.lines.enumerated().map { number, line in
                let window = CALayer()
                window.masksToBounds = true
                let text = CATextLayer()
                text.contentsScale = canvas.scale
                text.string = NSAttributedString(string: line.text, attributes: [.font: BubbleLayout.font(layout.fontSize) as NSFont, .foregroundColor: NSColor.white])
                let natural = layout.fontSize * 1.193  // the height SF Pro takes by itself, centred in the line
                let room = layout.fontSize * 0.1  // some letters reach a little over their width
                text.frame = CGRect(x: 0, y: (layout.lineHeight - natural) / 2, width: line.width + room, height: natural)
                window.addSublayer(text)
                window.frame = CGRect(x: sheet.origin.x + layout.inset.width, y: sheet.origin.y + layout.inset.height + layout.lineHeight * Double(number),
                                      width: 0, height: layout.lineHeight)
                nodes[index].layer.addSublayer(window)
                return window
            }
        }
        draw(index)
    }

    // MARK: - Moving

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let longestStep = 1.0 / 20  // after a hiccup, carry on instead of jumping
        let moves = writing.advance(by: min(now - lastFrame, longestStep))
        lastFrame = now
        nodes.indices.forEach(draw)
        drawPen()
        if !moves { pause() }
    }

    private func pause() {
        link?.invalidate()
        link = nil
    }

    private func draw(_ index: Int) {
        guard !nodes[index].isClosed else { return }
        let sheet = writing.sheets[index]
        CATransaction.instantly {
            let skin = writing.skin(of: index)
            nodes[index].skin.path = skin
            nodes[index].skin.shadowPath = skin
            for (line, window) in nodes[index].text.enumerated() {
                let shown = writing.reveal(sheet: index, line: line)
                let isWhole = shown >= sheet.layout.lines[line].width
                window.frame.size.width = shown + (isWhole ? sheet.layout.fontSize * 0.1 : 0)
            }
        }
        if writing.isWritten(index), nodes[index].close == nil, !sheet.layout.isEmoji { addCloseButton(to: index) }
    }

    private func drawPen() {
        CATransaction.instantly {
            neck.path = writing.neck
            guard let pen = writing.pen else {
                ink.path = nil
                tip.path = nil
                return
            }
            func circle(_ radius: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: pen.center.x - radius, y: pen.center.y - radius, width: 2 * radius, height: 2 * radius), transform: nil) }
            ink.path = circle(pen.ink)
            tip.path = pen.tip > 0 ? circle(pen.tip) : nil
        }
    }

    // MARK: - Going away

    private func addCloseButton(to index: Int) {
        let size = 23.0
        let corner = canvas.global(writing.sheets[index].frame.origin)
        let area = CGRect(x: corner.x + Self.closeOffset.width - size / 2, y: corner.y + Self.closeOffset.height - size / 2, width: size, height: size)
        let panel = FloatingPanel(area, content: NSHostingView(rootView: CloseButton { [weak self] in self?.close(index) }), isClickable: true)
        panel.orderFrontRegardless()
        nodes[index].close = panel
    }

    private func close(_ index: Int) {
        guard !nodes[index].isClosed else { return }
        nodes[index].isClosed = true
        nodes[index].close?.close()
        Self.wipe(nodes[index].layer, over: writing.sheets[index].frame)
    }

    /// Takes all bubbles away.
    func wipe() {
        pause()
        nodes.indices.forEach(close)
        for layer in [neck, ink, tip] { layer.removeFromSuperlayer() }
    }

    /// Uncovers what is behind a bubble from left to right.
    private static func wipe(_ layer: CALayer, over frame: CGRect) {
        let duration = 0.16
        let shadowRoom = 40.0
        let cover = CALayer()
        cover.backgroundColor = NSColor.black.cgColor
        cover.anchorPoint = .zero
        cover.bounds = layer.bounds
        let end = frame.maxX + shadowRoom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { layer.removeFromSuperlayer() } }
        layer.mask = cover
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = frame.minX - shadowRoom
        slide.toValue = end
        slide.duration = duration
        cover.position = CGPoint(x: end, y: 0)
        cover.add(slide, forKey: "slide")
        CATransaction.commit()
    }
}

private struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(Color(white: 0.35))
                .frame(width: 17, height: 17)
                .background(Circle().fill(Color(white: 0.92)).strokeBorder(Color(white: 0.8), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .padding(3)
        .accessibilityLabel("Close")
    }
}
