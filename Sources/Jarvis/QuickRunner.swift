import Foundation
import JarvisCore
import JarvisMac

/// Carries out simple commands on the Mac itself. Nothing here waits for the network.
struct QuickRunner {
    private static let notchesPerScroll = 12

    let hands: MacHands
    let index: AppIndex

    /// Returns what happened, for Claude to know about later.
    func run(_ command: QuickCommand) async throws -> String {
        switch command {
        case .open(let name): try await open(name)
        case .visit(let address): try await open(address)
        case .play(let query, let address): try await open(address) + ", the search results for \"\(query)\""
        case .window(let verb): try await change(WindowRequest(verb: verb))
        case .place(let place): try await change(WindowRequest(verb: .place, place: place))
        case .scroll(let direction, let times): try await scroll(direction, times)
        case .key(let combo): try await press(combo)
        case .media(let key, let times): try change(key, times)
        case .undo: try await press("cmd+z")
        // The controller sees to it itself.
        case .putBack: "put back"
        case .sleep: "stopped listening"
        }
    }

    private func open(_ target: String) async throws -> String {
        try await Opener(index: index).open(OpenRequest(target: target))
        return "opened \(target)"
    }

    private func change(_ request: WindowRequest) async throws -> String {
        _ = try await hands.perform(.window(request))
        return "front window: \(request.place?.rawValue ?? request.verb.rawValue)"
    }

    /// Scrolls what the user points at, or else the front window.
    private func scroll(_ direction: Scroll.Direction, _ times: Int) async throws -> String {
        try Element.requirePermission()
        let pointer = Input.pointer
        let window = Windows.onScreen().first?.frame
        let place = window.map { $0.contains(pointer) ? pointer : $0.middle } ?? pointer
        try await Input().scroll(Scroll(direction: direction, amount: Self.notchesPerScroll * times), at: place)
        return "scrolled \(direction.rawValue)"
    }

    private func press(_ combo: String) async throws -> String {
        try await hands.press(KeyCombo(combo))
        return "pressed \(combo)"
    }

    private func change(_ key: QuickCommand.MediaKey, _ times: Int) throws -> String {
        for _ in 0..<times { try Input.media(key) }
        return "media key: \(key)"
    }
}
