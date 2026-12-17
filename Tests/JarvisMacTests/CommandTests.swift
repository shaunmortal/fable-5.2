import Foundation
import Testing
@testable import JarvisMac

struct CommandTests {
    @Test func returnsWhatTheToolPrints() async throws {
        let result = try await Command.run("/bin/cat", ["-"], input: "Namaste\n", limit: .seconds(5))
        #expect(result.answer == "Namaste" && result.isSuccess)
    }

    @Test func tellsWhenTheToolFailed() async throws {
        #expect(try await Command.run("/usr/bin/false", [], input: "nobody reads this", limit: .seconds(5)).isSuccess == false)
    }

    @Test func endsAToolThatHangs() async {
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) { try await Command.run("/bin/sleep", ["20"], limit: .milliseconds(200)) }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func endsTheToolWhenItIsNoLongerWanted() async {
        let start = ContinuousClock.now
        let work = Task { try await Command.run("/bin/sleep", ["20"], limit: .seconds(20)) }
        try? await Task.sleep(for: .milliseconds(200))
        work.cancel()
        await #expect(throws: (any Error).self) { try await work.value }
        #expect(ContinuousClock.now - start < .seconds(3))
    }
}
