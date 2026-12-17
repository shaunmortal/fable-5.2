// Helper for run.sh. It only reads which windows are on screen and brings one app forward; it never clicks or types.
import AppKit

let arguments = CommandLine.arguments
let command = arguments.count > 1 ? arguments[1] : ""

func onScreen() -> [[CFString: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
}

func bounds(_ window: [CFString: Any]) -> CGRect {
    (window[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .null
}

switch command {
case "front":  // front <pid>: brings that app forward
    guard arguments.count > 2, let pid = pid_t(arguments[2]), let app = NSRunningApplication(processIdentifier: pid) else { exit(1) }
    if !app.activate(options: [.activateAllWindows]) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
case "owner":  // owner <x> <y>: the pid of the topmost ordinary window (or test window) under that point, 0 if none
    guard arguments.count > 3, let x = Double(arguments[2]), let y = Double(arguments[3]) else { exit(1) }
    let spot = CGPoint(x: x, y: y)
    let hit = onScreen().first { window in
        let owner = window[kCGWindowOwnerName] as? String ?? ""
        let layer = window[kCGWindowLayer] as? Int ?? -1
        return bounds(window).contains(spot) && (window[kCGWindowAlpha] as? Double ?? 0) > 0.01 && owner != "Jarvis"
            && (layer == 0 || owner == "Fixture")
    }
    print(hit?[kCGWindowOwnerPID] as? Int ?? 0)
case "backdrop":  // prints 1 when a test window covers the whole main display
    let display = CGDisplayBounds(CGMainDisplayID())
    print(onScreen().contains { ($0[kCGWindowOwnerName] as? String) == "Fixture" && bounds($0) == display } ? 1 : 0)
default:
    FileHandle.standardError.write(Data("usage: tap front <pid> | owner <x> <y> | backdrop\n".utf8))
    exit(1)
}
