import AppKit
import JarvisCore
import JarvisMac
// Opens Chrome the way "open the chrome" does and checks that it shows, then goes back. Run it from another full-screen Space, with Chrome in one of its own.
func visible(_ pid: pid_t) -> Bool { Windows.onScreen().contains { $0.pid == pid } }
let code = NSWorkspace.shared.frontmostApplication!
let began = ContinuousClock.now
let chrome = try await Opener(index: AppIndex.scan()).open(OpenRequest(target: "Google Chrome"))
while !visible(chrome.processIdentifier) && ContinuousClock.now - began < .seconds(3) { try await Task.sleep(for: .milliseconds(20)) }
let shown = visible(chrome.processIdentifier)
print("\(shown ? "ok  " : "FAIL") from \(code.localizedName ?? ""): chrome visible \(visible(chrome.processIdentifier)) in \(ContinuousClock.now - began)")
try await Task.sleep(for: .seconds(1))
_ = try await Opener(index: AppIndex.scan()).open(OpenRequest(target: code.bundleURL?.path ?? "/System/Library/CoreServices/Finder.app"))  // the name may not be the one in Applications
try await Task.sleep(for: .seconds(1))
print("back: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "") visible \(visible(code.processIdentifier))")
exit(shown ? 0 : 1)
