import AppKit
import JarvisCore

/// Marks drawn by hand around things on the screen. They go away by themselves.
enum Mark {
    private static let color = NSColor(red: 45 / 255, green: 140 / 255, blue: 220 / 255, alpha: 1)
    private static let drawingTime = 0.35, showingTime = 4.5, fadingTime = 0.3  // seconds

    static func draw(_ shape: Drawing.Shape, around area: CGRect, on canvas: Canvas) {
        let path = Shapes.handDrawn(shape, around: canvas.local(area))
        let mark = CALayer()
        // The pen presses harder at the start.
        for (width, share) in [(2.2, 1.0), (3.2, 0.1)] {
            let line = CAShapeLayer()
            line.path = path
            line.fillColor = nil
            line.strokeColor = color.cgColor
            line.lineWidth = width
            line.lineCap = .round
            line.lineJoin = .round
            line.strokeEnd = share
            let drawing = CABasicAnimation(keyPath: "strokeEnd")
            drawing.fromValue = 0
            drawing.duration = drawingTime * share
            drawing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            line.add(drawing, forKey: "drawing")
            mark.addSublayer(line)
        }
        CATransaction.instantly { canvas.root.addSublayer(mark) }
        Task {
            try? await Task.sleep(for: .seconds(drawingTime + showingTime))
            CATransaction.animated(fadingTime) { mark.opacity = 0 }
            try? await Task.sleep(for: .seconds(fadingTime))
            mark.removeFromSuperlayer()
        }
    }
}
