import AppKit
import JarvisCore
import JarvisMac

// Scrolls a test page in Chrome the way Jarvis does and reads how far it went from the page's title ("y=480").
func chromeWindow() -> (AXUIElement, CGRect)? {
    guard let chrome = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else { return nil }
    let app = AXUIElementCreateApplication(chrome.processIdentifier)
    var list: CFTypeRef?
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
    for window in (list as? [AXUIElement]) ?? [] {
        var title: CFTypeRef?, position: CFTypeRef?, size: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        guard (title as? String)?.hasPrefix("y=") == true else { continue }
        AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size)
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return (window, CGRect(origin: origin, size: extent))
    }
    return nil
}

func scrolled(_ window: AXUIElement) -> Int {
    var title: CFTypeRef?
    AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
    return Int(((title as? String) ?? "").split(separator: "=").last.flatMap { Int($0.prefix { $0.isNumber }) } ?? -1)
}

let home = Input.pointer
var failures = 0

/// Scrolls from four spots: on the page, the tab strip, the address bar and outside the window.
@MainActor func check(_ label: String) async throws {
    guard let (window, frame) = chromeWindow() else { print("no test window"); exit(1) }
    let spots: [(String, CGPoint)] = [
        ("over the page", CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.7)),
        ("over the tab strip", CGPoint(x: frame.minX + 260, y: frame.minY + 18)),
        ("over the address bar", CGPoint(x: frame.midX, y: frame.minY + 58)),
        ("outside the window", CGPoint(x: frame.maxX + 40 < NSScreen.screens[0].frame.maxX ? frame.maxX + 40 : 5, y: frame.maxY - 5)),
    ]
    for (name, spot) in spots {
        CGWarpMouseCursorPosition(frame.center)
        try await Input().scroll(Scroll(direction: .up, amount: 200), at: frame.center)  // back to the top
        try await Task.sleep(for: .milliseconds(400))
        CGWarpMouseCursorPosition(spot)
        try await Task.sleep(for: .milliseconds(100))
        let start = scrolled(window)
        let place = Windows.scrollSpot(near: spot)  // what QuickRunner does for "scroll down"
        let began = ContinuousClock.now
        try await Input().scroll(Scroll(direction: .down, amount: 12), at: place)
        try await Task.sleep(for: .milliseconds(600))
        let moved = scrolled(window) - start
        if moved != 480 { failures += 1 }
        print("\(moved == 480 ? "ok  " : "FAIL") \(label), \(name): \(moved) px of 480 in \(ContinuousClock.now - began - .milliseconds(600))")
    }
}

/// Full screen moves Chrome's tab strip and toolbar into windows of their own, in front of the page.
@MainActor func fullScreen(_ on: Bool) async throws {
    guard let (window, _) = chromeWindow() else { return }
    AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    try await Task.sleep(for: .seconds(3))  // the animation
}

try await check("window")
try await fullScreen(true)
try await check("full screen")
try await fullScreen(false)
CGWarpMouseCursorPosition(home)
exit(failures == 0 ? 0 : 1)

extension CGRect { var center: CGPoint { CGPoint(x: midX, y: midY) } }
