import AppKit
import Testing
@testable import JarvisMac

@Suite struct AppIndexTests {
    @Test func findsTheAppsThatComeWithEveryMac() {
        let index = AppIndex.scan()
        #expect(index.url(of: "safari")?.lastPathComponent == "Safari.app")
        #expect(index.url(of: "Finder")?.lastPathComponent == "Finder.app")
        #expect(index.url(of: "photo booth")?.lastPathComponent == "Photo Booth.app")
        #expect(index.url(of: "terminal.app")?.lastPathComponent == "Terminal.app")
        #expect(index.fullName(of: "Term") == "Terminal", "the safety policy has to see what will really be opened")
        #expect(index.url(of: "No Such App") == nil)
        #expect(index.url(of: "") == nil)
    }
}

/// One after the other with the tests that open windows.
extension HandsTests {
    /// It runs every time somebody starts to speak.
    @Test func gettingReadyToOpenSomethingOpensNothing() async throws {
        func inFront() -> String? {
            NSWorkspace.shared.frontmostApplication.map { "\($0.processIdentifier) \(Element.application($0.processIdentifier).focusedWindow?.title ?? "")" }
        }
        // The test before this one may still be giving the screen back.
        var last = inFront(), calm = 0
        for _ in 0..<60 where calm < 10 {
            try await Task.sleep(for: .milliseconds(150))
            let now = inFront()
            calm = now == last ? calm + 1 : 0
            last = now
        }
        let before = (inFront(), Set(Windows.onScreen().map(\.number)))
        await Opener.warmUp()
        let spent = await ContinuousClock().measure { await Opener.warmUp() }
        try await Task.sleep(for: .seconds(1))
        #expect(inFront() == before.0, "something else is in front now")
        #expect(Set(Windows.onScreen().map(\.number)).subtracting(before.1).isEmpty, "a window appeared")
        #expect(spent < .milliseconds(200), "took \(spent)")
    }
}
