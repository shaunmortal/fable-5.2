import AppKit
import JarvisCore

/// The flower at the top of the screen. The window server moves it by itself, so it costs this app nothing while it runs.
final class Orb: NSView {
    static let size = 55.0
    private static let glyphSize = 17.0
    private static let faded: Float = 0.6
    private static let margin = 14.0  // around the flower's pictures, for the shadow

    private let flower = CALayer()
    private let gray = CAGradientLayer()
    private let glyph = CAShapeLayer()
    private var movements: [(layer: CALayer, animation: CAAnimation)] = []

    /// Colourful while Jarvis hears something or works, pale while it waits.
    var isVivid = false {
        didSet {
            guard isVivid != oldValue else { return }
            CATransaction.animated(0.3, showMood)
            move()
        }
    }

    /// Swells a little with the user's voice, from 0 to 1.
    func swell(_ loudness: Double) {
        let most = 0.12
        CATransaction.animated(0.09) { flower.transform = CATransform3DMakeScale(1 + most * loudness, 1 + most * loudness, 1) }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        layer?.masksToBounds = false
        flower.frame = bounds
        flower.addSublayer(shadow())
        flower.addSublayer(body())
        glyph.path = Shapes.cursor(in: CGRect(x: (Self.size - Self.glyphSize) / 2, y: (Self.size - Self.glyphSize) / 2, width: Self.glyphSize, height: Self.glyphSize))
        glyph.fillColor = NSColor(red: 0.02, green: 0.09, blue: 0.15, alpha: 0.92).cgColor
        layer?.addSublayer(flower)
        layer?.addSublayer(glyph)
        showMood()
        move()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code only") }

    override var isFlipped: Bool { true }

    private func showMood() {
        gray.opacity = isVivid ? 0 : 0.85
        flower.opacity = isVivid ? 1 : Self.faded
    }

    /// Runs all movements at the pace the mood needs. They carry on where they are, because each has a fixed beginning.
    private func move() {
        for (layer, animation) in movements {
            animation.setPace(isVivid ? .lively : .calm)
            layer.add(animation, forKey: "movement")
        }
    }

    // MARK: - Layers

    /// The flower, turning slowly. It is drawn once as a picture; the window server would draw a shape anew for every frame.
    private func petals(_ draw: (CGContext, CGPath) -> Void) -> CALayer {
        let picture = CALayer(), scale = 2.0
        picture.frame = bounds.insetBy(dx: -Self.margin, dy: -Self.margin)
        let side = Int(picture.frame.width * scale)
        if let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: Self.margin, y: Self.margin)
            draw(context, Shapes.flower(in: bounds))
            picture.contents = context.makeImage()
        }
        movements.append((picture, Self.turn(seconds: 120)))
        return picture
    }

    private func shadow() -> CALayer {
        petals { context, flower in
            context.setShadow(offset: CGSize(width: 0, height: -3), blur: 20, color: NSColor.black.withAlphaComponent(0.25).cgColor)
            context.setFillColor(.white)
            context.addPath(flower)
            context.fillPath()
        }
    }

    /// Colours that stay upright while the flower that cuts them out turns slowly.
    private func body() -> CALayer {
        let body = CALayer()
        body.frame = bounds
        body.mask = petals { context, flower in
            context.addPath(flower)
            context.fillPath()
        }
        let base = Self.gradient([(112, 216, 255), (72, 168, 255), (40, 124, 255)])
        base.frame = bounds
        base.opacity = 0.95
        gray.frame = bounds
        gray.colors = [NSColor(white: 0.96, alpha: 1).cgColor, NSColor(white: 0.78, alpha: 1).cgColor]
        for layer in [base, glow((38, 228, 246), at: CGPoint(x: 0.66, y: 0.34), reach: 0.16, seconds: 6.5),
                      glow((28, 92, 255), at: CGPoint(x: 0.56, y: 0.78), reach: 0.18, seconds: 8),
                      glow((136, 208, 255), at: CGPoint(x: 0.26, y: 0.3), reach: 0.14, seconds: 9.5), gray, rim()] {
            body.addSublayer(layer)
        }
        return body
    }

    /// A soft patch of colour that wanders around a point.
    private func glow(_ color: (CGFloat, CGFloat, CGFloat), at center: CGPoint, reach: Double, seconds: Double) -> CALayer {
        let patch = Self.gradient([color, color])
        patch.type = .radial
        patch.colors = [0.95, 0.5, 0].map { NSColor(red: color.0 / 255, green: color.1 / 255, blue: color.2 / 255, alpha: $0).cgColor }
        patch.startPoint = CGPoint(x: 0.5, y: 0.5)
        patch.endPoint = CGPoint(x: 1, y: 1)
        let width = Self.size * 0.72
        patch.frame = CGRect(x: center.x * Self.size - width / 2, y: center.y * Self.size - width / 2, width: width, height: width)
        let wander = CAKeyframeAnimation(keyPath: "position")
        let range = CGSize(width: reach * Self.size, height: reach * Self.size * 0.8)
        wander.path = CGPath(ellipseIn: CGRect(x: patch.position.x - range.width, y: patch.position.y - range.height, width: 2 * range.width, height: 2 * range.height),
                             transform: nil)
        wander.calculationMode = .paced
        movements.append((patch, wander.repeated(every: seconds)))
        return patch
    }

    /// The bright inner edge, made of strokes that get wider and fainter, with a light that travels around it.
    private func rim() -> CALayer {
        let rim = CALayer()
        rim.frame = bounds
        rim.addSublayer(petals { context, flower in
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.3).cgColor)
            for width in [1.5, 3, 5, 7.5, 10.5] {
                context.setLineWidth(width)
                context.addPath(flower)
                context.strokePath()
            }
        })
        let light = CAGradientLayer()
        light.type = .conic
        light.frame = bounds.insetBy(dx: -Self.size / 2, dy: -Self.size / 2)
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = [1, 0.45, 0.35, 0.8, 1].map { NSColor(white: 0, alpha: $0).cgColor }
        movements.append((light, Self.turn(seconds: 7)))
        rim.mask = light
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.fromValue = 0.6
        breath.toValue = 1
        breath.autoreverses = true
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        movements.append((rim, breath.repeated(every: 1.3)))
        return rim
    }

    private static func gradient(_ colors: [(CGFloat, CGFloat, CGFloat)]) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.colors = colors.map { NSColor(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1).cgColor }
        return layer
    }

    private static func turn(seconds: Double) -> CAAnimation {
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = 2 * Double.pi
        return turn.repeated(every: seconds)
    }
}

extension CAAnimation {
    /// How often something that never stops moving is drawn. Each frame costs the window server the same, however small the thing that moves,
    /// so a flower turning at 60 frames a second would keep half a processor core busy all day.
    enum Pace: Float { case calm = 10, lively = 30 }

    func setPace(_ pace: Pace) {
        preferredFrameRateRange = CAFrameRateRange(minimum: pace.rawValue / 2, maximum: pace.rawValue, preferred: pace.rawValue)
    }

    /// Runs for ever, counted from a fixed moment: added again, it goes on where it was.
    func repeated(every seconds: Double) -> Self {
        duration = seconds
        repeatCount = .infinity
        beginTime = 1
        setPace(.lively)
        return self
    }
}
