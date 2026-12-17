import AppKit
import JarvisCore
import Synchronization

/// One thing on the screen as the accessibility system sees it: an app, a window, a button.
public struct Element: @unchecked Sendable {  // AXUIElement is an immutable, thread-safe reference
    let ref: AXUIElement

    /// An app that does not answer within this time is treated as having nothing to say, so one frozen app cannot freeze Jarvis.
    private static let answerTimeout: Float = 1

    init(_ ref: AXUIElement) { self.ref = ref }

    /// Without this permission macOS drops every click and key without a word.
    public static func requirePermission() throws {
        guard AXIsProcessTrusted() else {
            throw HandsError("Jarvis may not control the Mac yet. Allow it under System Settings > Privacy & Security > Accessibility.")
        }
    }

    public static func application(_ pid: pid_t) -> Element {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, answerTimeout)
        return Element(app)
    }

    // MARK: - Reading

    private func raw(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(ref, name as CFString, &value) == .success ? value : nil
    }

    func element(_ name: String) -> Element? {
        raw(name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? Element($0 as! AXUIElement) : nil }
    }

    func elements(_ name: String) -> [Element] { (raw(name) as? [AXUIElement] ?? []).map(Element.init) }
    func string(_ name: String) -> String? { (raw(name) as? String).flatMap { $0.isEmpty ? nil : $0 } }
    /// Nil when the app does not say.
    func state(_ name: String) -> Bool? { raw(name) as? Bool }
    func flag(_ name: String) -> Bool { state(name) ?? false }

    public var role: String { string(kAXRoleAttribute) ?? "" }
    public var title: String? { string(kAXTitleAttribute) }
    public var isSecure: Bool { string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole }
    var parent: Element? { element(kAXParentAttribute) }
    var windows: [Element] { elements(kAXWindowsAttribute) }
    public var focusedWindow: Element? { element(kAXFocusedWindowAttribute) ?? element(kAXMainWindowAttribute) ?? windows.first }
    var focused: Element? { element(kAXFocusedUIElementAttribute) }

    public var frame: CGRect? {
        guard let position = raw(kAXPositionAttribute), let size = raw(kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard CFGetTypeID(position) == AXValueGetTypeID(), AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              CFGetTypeID(size) == AXValueGetTypeID(), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// What a person would call this: its title, else its description, else its text.
    var name: String? {
        string(kAXTitleAttribute) ?? string(kAXDescriptionAttribute) ?? string(kAXValueAttribute) ?? string(kAXHelpAttribute)
            ?? element(kAXTitleUIElementAttribute)?.string(kAXValueAttribute)
    }

    var actions: [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(ref, &names) == .success ? names as? [String] ?? [] : []
    }

    /// The element of this app at a point on the screen.
    func hit(_ point: CGPoint) -> Element? {
        var found: AXUIElement?
        return AXUIElementCopyElementAtPosition(ref, Float(point.x), Float(point.y), &found) == .success ? found.map(Element.init) : nil
    }

    // MARK: - Acting

    @discardableResult
    func perform(_ action: String) -> Bool { AXUIElementPerformAction(ref, action as CFString) == .success }

    @discardableResult
    func set(_ name: String, _ value: CFTypeRef) -> Bool { AXUIElementSetAttributeValue(ref, name as CFString, value) == .success }

    func setFrame(_ frame: CGRect) -> Bool {
        var origin = frame.origin, size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return false }
        // Some apps limit the size by where the window is now, others move when resized: size, place, size settles both.
        set(kAXSizeAttribute, extent)
        let moved = set(kAXPositionAttribute, position)
        return set(kAXSizeAttribute, extent) || moved
    }

    // MARK: - Walking the tree

    /// What one step of a walk needs, fetched in a single round trip to the app.
    struct Node {
        let element: Element
        let role: String
        let texts: [String]
        let children: [Element]
        var name: String? { texts.first }
    }

    nonisolated(unsafe) private static let nodeAttributes = [  // never changes
        kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute, kAXChildrenAttribute,
    ] as CFArray

    private var node: Node {
        var values: CFArray?
        AXUIElementCopyMultipleAttributeValues(ref, Self.nodeAttributes, [], &values)
        let found = values as? [Any] ?? []
        func text(_ index: Int) -> String? { (found.indices.contains(index) ? found[index] as? String : nil).flatMap { $0.isEmpty ? nil : $0 } }
        let children = found.count > 5 ? found[5] as? [AXUIElement] ?? [] : []
        return Node(element: self, role: text(0) ?? "", texts: (1...4).compactMap(text), children: children.map(Element.init))
    }

    /// Visits this element and everything in it, level by level or in reading order, until `visit` returns false or the limits are reached.
    func walk(inReadingOrder: Bool = false, most: Int = 6000, within limit: Duration = .seconds(2), visit: (Node) -> Bool) {
        let deadline = ContinuousClock.now + limit
        var queue = [self], next = 0
        while next < queue.count, next < most, ContinuousClock.now < deadline, !Task.isCancelled {
            let node = (inReadingOrder ? queue.removeLast() : queue[next]).node
            if !inReadingOrder { next += 1 }
            guard visit(node) else { return }
            queue += inReadingOrder ? node.children.reversed() : node.children
        }
    }

    // MARK: - Web pages

    /// Every app looked at so far, and whether it was asked to describe its pages.
    private static let known = Mutex<[pid_t: Bool]>([:])

    /// Browsers and Electron apps describe their pages only when asked. Returns true when they had to be asked; the description then takes a moment.
    @discardableResult
    func wakeWebContent() -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(ref, &pid) == .success, Self.known.withLock({ $0.updateValue($0[pid] ?? false, forKey: pid) }) == nil,
              Self.hasWebEngine(pid), !flag("AXManualAccessibility"), !flag("AXEnhancedUserInterface"),
              set("AXManualAccessibility", kCFBooleanTrue) || set("AXEnhancedUserInterface", kCFBooleanTrue) else { return false }
        Self.known.withLock { $0[pid] = true }
        return true
    }

    /// Leaves the browsers as they were found, because describing every page makes them slower.
    public static func restWebContent() {
        let apps = known.withLock { known in
            defer { known = [:] }
            return known.filter(\.value).keys.map(application)
        }
        for app in apps where !app.set("AXManualAccessibility", kCFBooleanFalse) { app.set("AXEnhancedUserInterface", kCFBooleanFalse) }
    }

    /// Chromium, which Electron apps and most browsers are made of, is a framework inside the app. Safari describes its pages without being asked.
    private static func hasWebEngine(_ pid: pid_t) -> Bool {
        guard let folder = NSRunningApplication(processIdentifier: pid)?.bundleURL?.appending(path: "Contents/Frameworks"),
              let frameworks = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }  // most apps have no such folder
        return frameworks.contains { $0.hasSuffix(" Framework.framework") || $0 == "ArcCore.framework" }
    }
}
