import Foundation
import JarvisCore

/// Runs a command line tool in a process of its own, and ends it when it takes too long or is no longer wanted.
enum Command {
    private static let longestAnswer = 8000  // bytes

    static func run(_ tool: String, _ arguments: [String], input: String = "", readsErrors: Bool = false, limit: Duration) async throws -> (answer: String, isSuccess: Bool) {
        let process = Process(), source = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = source
        process.standardOutput = output
        process.standardError = readsErrors ? output : FileHandle.nullDevice
        let ended = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in ended.continuation.finish() }
        try process.run()
        _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)  // a tool that ends early must not take Jarvis with it
        try? source.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try source.fileHandleForWriting.close()
        let timeout = Task {
            try await Task.sleep(for: limit)
            process.terminate()
        }
        defer { timeout.cancel() }
        let answer = try await withTaskCancellationHandler {
            var data = Data()
            for try await byte in output.fileHandleForReading.bytes where data.count < longestAnswer { data.append(byte) }
            for await _ in ended.stream {}
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        guard process.terminationReason == .exit else { throw HandsError("\(URL(filePath: tool).lastPathComponent) took longer than \(limit.components.seconds) seconds and was stopped.") }
        return (answer, process.terminationStatus == 0)
    }
}

enum Script {
    /// Runs AppleScript. `SafetyPolicy` has to approve the source first.
    static func run(_ source: String) async throws -> String {
        let (answer, isSuccess) = try await Command.run("/usr/bin/osascript", ["-"], input: source, readsErrors: true, limit: .seconds(20))
        guard isSuccess else { throw HandsError("The script failed: \(answer)") }
        return answer.isEmpty ? "OK" : answer
    }
}
