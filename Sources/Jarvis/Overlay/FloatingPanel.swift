import AppKit
import JarvisMac

extension CGRect {
    /// The same area in AppKit's coordinates, which start at the bottom left of the main display, or back again.
    var flipped: CGRect { CGRect(x: minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - maxY, width: width, height: height) }
}

/// A see-through panel above all other windows that never takes the front from the app the user is in.
final class FloatingPanel: NSPanel {
    private static let ownPid = Int64(ProcessInfo.processInfo.processIdentifier)

    /// - Parameter area: in screen points from the top left.
    init(_ area: CGRect, content: NSView, isClickable: Bool) {
        super.init(contentRect: area.flipped, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .init(Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)  // menus Claude opens must not hide its cursor
        sharingType = Preferences.sharing
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
        becomesKeyOnlyIfNeeded = true  // pressing the stop button must not take the keyboard away from the user's app
        // Left alone, macOS lets clicks through wherever the panel is transparent. Setting this to false would turn that off.
        if !isClickable { ignoresMouseEvents = true }
        contentView = content
    }

    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }

    /// Claude's own clicks must never press Jarvis's buttons, least of all "Allow".
    override func sendEvent(_ event: NSEvent) {
        let isOwn = event.type == .leftMouseDown && event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Self.ownPid
        if !isOwn { super.sendEvent(event) }
    }
}

/// A sheet over one display that Jarvis draws on. The mouse goes straight through it.
final class Canvas {
    let frame: CGRect
    let root = CALayer()
    private let view = NSView()
    private let panel: FloatingPanel

    init(_ display: Display) {
        frame = display.frame
        view.layer = CALayer()
        view.wantsLayer = true
        panel = FloatingPanel(display.frame, content: view, isClickable: false)
        root.isGeometryFlipped = true  // from the top left, like everything else here
        root.actions = ["sublayers": NSNull()]  // otherwise adding or removing one thing cross-fades everything on the screen
        root.frame = CGRect(origin: .zero, size: display.frame.size)
        view.layer?.addSublayer(root)
        panel.orderFrontRegardless()
    }

    func close() { panel.close() }

    func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) }
    func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
    func global(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + frame.minX, y: point.y + frame.minY) }

    var scale: CGFloat { panel.backingScaleFactor }

    /// Calls back before every screen refresh, until it is invalidated.
    func link(_ target: Any, _ selector: Selector) -> CADisplayLink {
        let link = view.displayLink(target: target, selector: selector)
        link.add(to: .main, forMode: .common)
        return link
    }
}

extension CATransaction {
    /// Changes layers without the quarter-second animation Core Animation adds by itself.
    static func instantly(_ changes: () -> Void) {
        begin()
        setDisableActions(true)
        changes()
        commit()
    }

    static func animated(_ duration: Double, _ changes: () -> Void) {
        begin()
        setAnimationDuration(duration)
        changes()
        commit()
    }
}
