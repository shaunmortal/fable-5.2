// Runs Jarvis's own agent and Cerebras client on the made-up screen of bench.swift, and times the first action. Claude is a closed
// address here, so nothing is billed there and "to Claude" means that Cerebras did not answer. The app's spending limit counts.
// Build and run: scripts/live/express.sh [rounds] [seconds between requests] [only cases with this word]
import Foundation
import JarvisCore
import Synchronization

let picture = try Data(contentsOf: URL(filePath: CommandLine.arguments[1]))
let rounds = Int(CommandLine.arguments[2]) ?? 1, pause = Double(CommandLine.arguments[3]) ?? 15
let screen = """
    Time: Thursday 17 December 2026, 18:00
    Screenshot: display 1 of 1, 1280x800 pixels
    App in front: Player
    Windows from front to back (x, y, width, height in screenshot pixels):
    - Player "Player" 160, 90, 960, 600
    User's mouse pointer: 640, 740
    """

/// What happened, in order, and when.
final class Notes: Sendable {
    private let all = Mutex<[(what: String, at: ContinuousClock.Instant)]>([])
    func add(_ what: String) { all.withLock { $0.append((what, .now)) } }
    var value: [(what: String, at: ContinuousClock.Instant)] { all.withLock { $0 } }
}

struct PictureHands: Hands {
    let notes: Notes
    func observe() async throws -> ScreenState { ScreenState(context: screen, screenshot: picture) }
    func screenshot() async throws -> Data { picture }
    func perform(_ action: Action) async throws -> ToolOutput {
        notes.add("\(action)")  // a page is here only when all of it has arrived
        return .text("OK")
    }
}

let key = ProcessInfo.processInfo.environment["CEREBRAS_API_KEY"]
let budget = Budget(limit: 4, file: .homeDirectory.appending(path: ".config/jarvis/cerebras-spent"))
let tap = ProcessInfo.processInfo.environment["CEREBRAS_TAP"].flatMap(URL.init)  // a server on this Mac that passes requests on and shows them
let express = CerebrasClient(baseURL: tap?.host() == "127.0.0.1" ? tap! : CerebrasClient.defaultURL, budget: budget) { key }
let config = RequestConfig(system: Prompt.system(facts: [], instructions: "", job: nil), tools: Toolbox.tools(forBackground: false), brain: .instant)
let cases: [(words: String, right: [String])] = [
    ("Open YouTube and search for lofi music", ["youtube"]), ("YouTube par Arijit Singh ke gaane chala do", ["youtube"]),
    ("Press the play button", ["play", "(430", "(429", "(431"]), ("Click the green circle", ["(888", "(887", "(889"]),
    ("Laal wale square par click karo", ["(318", "(317", "(319"]), ("What is the capital of France?", ["paris"]),
    ("Make a stone paper scissors game and let me play it", ["html"]), ("Ek quiz game banao India ke baare mein", ["html"]),
    ("Haan mummy, main abhi khana kha ke aata hoon", ["nothing"]),
    ("LinkedIn par Jarvis ke baare mein ek post likh do", ["linkedin", "type("]),
].filter { CommandLine.arguments[4].isEmpty || $0.0.contains(CommandLine.arguments[4]) }
let before = budget.spent
for round in 1...rounds {
    for (words, right) in cases {
        let notes = Notes()
        let agent = Agent(client: ClaudeClient(baseURL: URL(string: "http://127.0.0.1:9")!, retryDelay: .milliseconds(1)) { _ in .apiKey("none") },
                          express: express, config: config, hands: PictureHands(notes: notes)) { event in
            switch event {
            case .shown(_, let text): notes.add(text)
            case .failed: notes.add("to Claude")
            case .idle: notes.add("nothing")
            default: break
            }
        }
        let start = ContinuousClock.now
        await agent.hear(words)
        while notes.value.last?.what != "nothing", notes.value.count < 5, .now - start < .seconds(20) { try await Task.sleep(for: .milliseconds(5)) }
        await agent.interrupt()
        let found = notes.value, (what, at) = found.first ?? ("too late", .now), after = found.dropFirst().map { $0.what.prefix(50).replacing("\n", with: " ") }
        let seconds = (at - start) / .seconds(1), isRight = right.contains { what.lowercased().contains($0) }
        print(round, isRight ? "right" : what == "to Claude" ? "other" : "WRONG", String(format: "%.2f s", seconds), words.prefix(34), "->", what.prefix(90).replacing("\n", with: " "), "| then", after, separator: "  ")
        try await Task.sleep(for: .seconds(pause))
    }
}
print(String(format: "cost $%.4f, $%.4f spent in all", budget.spent - before, budget.spent))
