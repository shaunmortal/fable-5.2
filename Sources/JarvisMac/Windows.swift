import AppKit
import JarvisCore
import Synchronization

public struct WindowInfo: Sendable, Equatable {
    public let number: Int
    public let pid: pid_t
    public let app: String
    public let title: String
    public let frame: CGRect
    /// 0 for ordinary windows; menus, the Dock and the menu bar are higher.
    let layer: Int
}

public struct Display: Sendable, Equatable {
    public let id: CGDirectDisplayID
    /// What the user and Claude call it: 1 is the one with the menu bar.
    public let number: Int
    public let frame: CGRect
    /// Without the menu bar and the Dock.
    public let usable: CGRect
}

/// Finds, moves and changes the windows of other apps. All frames start at the top left of the main display.
public enum Windows {
    private static let smallest = 40.0
    private static let ownPid = ProcessInfo.processInfo.processIdentifier

    private static var displayFrames: [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    private static func list() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { entry in
            guard let number = entry[kCGWindowNumber] as? Int, let pid = entry[kCGWindowOwnerPID] as? pid_t,
                  let bounds = entry[kCGWindowBounds], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
                  (entry[kCGWindowAlpha] as? Double ?? 1) > 0.01 else { return nil }
            return WindowInfo(number: number, pid: pid, app: entry[kCGWindowOwnerName] as? String ?? "", title: entry[kCGWindowName] as? String ?? "",
                              frame: frame, layer: entry[kCGWindowLayer] as? Int ?? 0)
        }
    }

    /// Everything on the screen from front to back, menus included.
    private static func everything(withOwn: Bool = false) -> [WindowInfo] {
        let displays = displayFrames
        // The Dock and others keep an invisible sheet over the whole screen. Clicks fall through it, so it does not count.
        return list().filter { window in (withOwn || window.pid != ownPid) && !(window.layer > 0 && displays.contains(where: window.frame.contains)) }
    }

    /// Spotlight, or another search panel that is open. It has the keyboard, although the app behind it still counts as the one in front.
    static var searchPanel: String? {
        let smallest = CGSize(width: 300, height: 40)  // an icon in the menu bar is smaller
        return list().first { $0.layer > 0 && SafetyPolicy.launchers.contains($0.app.lowercased()) && $0.frame.width >= smallest.width && $0.frame.height >= smallest.height }?.app
    }

    static func at(_ place: CGPoint) -> WindowInfo? { everything().first { $0.frame.contains(place) } }

    /// Where the wheel moves something in the app in front: this place when it is over a page or a list there, else the middle of its page.
    /// Over a tab strip, a toolbar or an address bar the wheel moves nothing, and that is where the pointer is after a click on Jarvis's orb.
    /// Chrome in full screen shows its tab strip and its toolbar as windows of their own, in front of the page.
    public static func scrollSpot(near place: CGPoint) -> CGPoint {
        let windows = onScreen()
        guard let pid = windows.first?.pid else { return place }
        let front = windows.prefix { $0.pid == pid }
        if front.contains(where: { $0.frame.contains(place) }) && scrolls(at: place, in: pid) { return place }
        let page = front.first { scrolls(at: $0.frame.middle, in: pid) } ?? front.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        return page?.frame.middle ?? place
    }

    private static func scrolls(at place: CGPoint, in pid: pid_t) -> Bool {
        let scrolling: Set = ["AXScrollArea", "AXWebArea"]
        let deepest = 40  // Chrome's page is 10 levels below its window
        var element = Element.application(pid).hit(place)
        for _ in 0..<deepest {
            guard let current = element else { return false }
            if scrolling.contains(current.role) { return true }
            element = current.parent
        }
        return false
    }

    /// True where Jarvis's own home window would receive a click. The panels that float above everything step aside instead.
    static func isOwn(_ place: CGPoint) -> Bool {
        everything(withOwn: true).first { $0.frame.contains(place) && ($0.pid != ownPid || $0.layer == 0) }?.pid == ownPid
    }

    /// Ordinary windows from front to back.
    public static func onScreen() -> [WindowInfo] {
        everything().filter { $0.layer == 0 && $0.frame.width >= smallest && $0.frame.height >= smallest }
    }

    @MainActor public static func displays() -> [Display] {
        let height = NSScreen.screens.first?.frame.maxY ?? 0  // AppKit counts from the bottom, everything else here from the top
        func flipped(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height) }
        return NSScreen.screens.enumerated().compactMap { index, screen in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return Display(id: id, number: index + 1, frame: flipped(screen.frame), usable: flipped(screen.visibleFrame))
        }
    }

    // MARK: - Finding

    /// The app the user is in. When that is Jarvis, the one right behind it.
    static func frontApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPid { return front }
        return onScreen().first.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
    }

    static func runningApp(named name: String?) throws -> NSRunningApplication {
        guard let name else {
            guard let front = frontApp() else { throw HandsError("No app is open.") }
            return front
        }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.localizedName != nil && $0.processIdentifier != ownPid }
        let wanted = AppIndex.match(name, in: apps.map { $0.localizedName ?? "" })
        guard let app = apps.first(where: { $0.localizedName == wanted }) else { throw HandsError("\(name) is not running.") }
        return app
    }

    static func window(of app: Element, titled title: String?) throws -> Element {
        guard let title else {
            guard let window = app.focusedWindow else { throw HandsError("\(app.title ?? "The app") has no open window.") }
            return window
        }
        let windows = app.windows
        guard let match = windows.first(where: { $0.title?.localizedCaseInsensitiveContains(title) == true }) else {
            throw HandsError("No window is called \"\(title)\". Open windows: \(windows.compactMap(\.title).joined(separator: "; ")).")
        }
        return match
    }

    /// The front window of an app, for a helper to work in.
    public static func frontWindow(ofApp name: String) throws -> WindowInfo {
        let app = try runningApp(named: name)
        guard let window = onScreen().first(where: { $0.pid == app.processIdentifier }) else { throw HandsError("\(name) has no window on the screen. Open it first.") }
        return window
    }

    /// Where the front window is now, so that a change to it can be undone.
    public static func snapshot() async -> (@Sendable () async throws -> Void)? {
        try? await settled()
        guard let app = frontApp() else { return nil }
        let element = Element.application(app.processIdentifier)
        guard let window = element.focusedWindow, let frame = window.frame else { return nil }
        let wasFull = window.flag(fullScreen)
        return {
            try await settled()
            if wasFull {
                window.set(kAXMinimizedAttribute, kCFBooleanFalse)
                guard try await setFullScreen(true, window) else { throw HandsError("This window does not go back to full screen.") }
            } else { try await place(window, of: element, at: frame) }
            bringForward(window, of: app)
        }
    }

    // MARK: - Changing

    private static let fullScreen = "AXFullScreen"
    // The screen was seen moving for up to 0.62 s in and out of full screen, and for up to 0.42 s from one space to another.
    private static let fullScreenAnimation: Duration = .milliseconds(750)
    private static let slide: Duration = .milliseconds(450)
    /// A window says that it is minimized 0.58-0.61 s after it was asked.
    private static let wayIntoTheDock: Duration = .milliseconds(700)
    /// When the animation that was started here last will have ended.
    private static let calm = Mutex(ContinuousClock.now)
    private static func expect(_ animation: Duration) { calm.withLock { $0 = max($0, .now + animation) } }

    /// Waits for an animation that is under way. Until then neither a picture nor the place of a window is worth anything.
    static func settled() async throws {
        while case let end = calm.withLock({ $0 }), end > .now { try await Task.sleep(until: end) }
    }

    /// Asks again every half a second, because a window that is still on its way out says yes to going back in and does nothing.
    private static func setFullScreen(_ value: Bool, _ window: Element) async throws -> Bool {
        if window.state(fullScreen) == value { return true }
        for _ in 0..<8 {
            guard window.set(fullScreen, value ? kCFBooleanTrue : kCFBooleanFalse) else { return false }
            for _ in 0..<50 {
                if window.state(fullScreen) == value { expect(fullScreenAnimation); return true }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        return false
    }

    /// In full screen a window says yes to being moved or minimized, too, and stays. It can be moved as soon as it has left, long before the animation ends.
    private static func leaveFullScreen(_ window: Element) async throws {
        guard window.flag(fullScreen) else { return }
        guard try await setFullScreen(false, window) else { throw HandsError("This window does not leave full screen.") }
    }

    static func place(_ window: Element, of app: Element, at frame: CGRect) async throws {
        try await leaveFullScreen(window)
        if window.flag(kAXMinimizedAttribute) { window.set(kAXMinimizedAttribute, kCFBooleanFalse) }
        // With this flag on, which web pages need, apps animate every move. Off for a moment makes it instant.
        let isSlow = app.flag("AXEnhancedUserInterface")
        if isSlow { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if isSlow { app.set("AXEnhancedUserInterface", kCFBooleanTrue) } }
        guard window.setFrame(frame) else { throw HandsError("This window cannot be moved or resized.") }
    }

    private static func minimize(_ window: Element) async throws -> Bool {
        try await leaveFullScreen(window)
        try await settled()  // minimized during the animation, it would come back when that ends
        guard window.set(kAXMinimizedAttribute, kCFBooleanTrue) else { return false }
        expect(wayIntoTheDock)
        return true
    }

    /// Carries out everything except `place`, which needs to know the displays.
    static func change(_ verb: WindowRequest.Verb, _ window: Element, of app: NSRunningApplication) async throws {
        let done = switch verb {
        case .minimize: try await minimize(window)
        case .restore: window.set(kAXMinimizedAttribute, kCFBooleanFalse)
        case .fullscreen: try await setFullScreen(true, window)
        case .exitFullscreen: try await setFullScreen(false, window)
        case .close: window.element(kAXCloseButtonAttribute)?.perform(kAXPressAction) ?? false
        case .hideApp: app.hide()
        case .focus, .place: true
        }
        guard done else { throw HandsError("\(app.localizedName ?? "The app") does not allow that.") }
        if verb == .focus || verb == .restore { bringForward(window, of: app) }
    }

    /// Opening a running app whose windows are all in another Space, such as Chrome in full screen, gives it the keyboard but leaves
    /// the screen where it was, so the user sees nothing happen. Raising its window slides the screen over, in about 0.1 s.
    static func show(_ app: NSRunningApplication) {
        guard !onScreen().contains(where: { $0.pid == app.processIdentifier }),
              let window = Element.application(app.processIdentifier).focusedWindow else { return }  // one just started shows its window here
        bringForward(window, of: app)
    }

    static func bringForward(_ window: Element?, of app: NSRunningApplication) {
        // With no window of it in sight, macOS slides to the space where one is.
        if !onScreen().contains(where: { $0.pid == app.processIdentifier }) { expect(slide) }
        window?.perform(kAXRaiseAction)
        // This works even though Jarvis is not the active app. `activate()` does not, and now and then it takes a whole second to say so.
        if !Element.application(app.processIdentifier).set(kAXFrontmostAttribute, kCFBooleanTrue) { app.activate() }
    }
}
