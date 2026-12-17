import AppKit
import SwiftUI

/// The pill under the orb: what Jarvis is doing, and a button to stop it.
struct Pill: View {
    let label: String
    let isWorking: Bool
    let type: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            ShimmerText(text: label, isShimmering: isWorking)
                .id(label)
                .transition(.blurReplace)
                .onTapGesture(perform: type)
                .help("Click to type to Jarvis")
            Button(action: stop) {
                Circle()
                    .fill(.black)
                    .overlay { RoundedRectangle(cornerRadius: 1.5).fill(.white).frame(width: 6.5, height: 6.5) }
                    .frame(width: 15.5, height: 15.5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop Jarvis")
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .frame(height: 27)
        .glassEffect(.regular, in: .capsule)
        .animation(.smooth(duration: 0.25), value: label)
    }
}

/// One line of text with a light running through it. Core Animation moves the light, so it takes no work from this app.
private struct ShimmerText: NSViewRepresentable {
    let text: String
    let isShimmering: Bool

    func makeNSView(context: Context) -> ShimmerLabel { ShimmerLabel(text) }
    func updateNSView(_ view: ShimmerLabel, context: Context) { view.isShimmering = isShimmering }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShimmerLabel, context: Context) -> CGSize? {
        let wanted = nsView.intrinsicContentSize
        return CGSize(width: min(wanted.width, proposal.width ?? wanted.width), height: wanted.height)
    }
}

private final class ShimmerLabel: NSView {
    private let field: NSTextField
    private let light = CAGradientLayer()

    init(_ text: String) {
        field = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.lineBreakMode = .byTruncatingTail
        field.wantsLayer = true
        addSubview(field)
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = [1, 0.3, 1].map { NSColor(white: 0, alpha: $0).cgColor }
        light.locations = [0, 0, 0]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code only") }

    override var intrinsicContentSize: NSSize {
        // The field's own answer leaves out the margin it draws with, which would turn the last letters into "…".
        let size = field.cell?.cellSize ?? field.intrinsicContentSize
        return NSSize(width: ceil(size.width), height: ceil(size.height))
    }

    var isShimmering = false {
        didSet {
            guard isShimmering != oldValue else { return }
            field.layer?.mask = isShimmering ? light : nil
            isShimmering ? light.add(Self.sweep, forKey: "sweep") : light.removeAllAnimations()
        }
    }

    private static var sweep: CAAnimation {
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.9, -0.45, 0]
        sweep.toValue = [1, 1.45, 1.9]
        return sweep.repeated(every: 1.7)
    }

    override func layout() {
        super.layout()
        field.frame = bounds
        CATransaction.instantly { light.frame = bounds }
    }
}
