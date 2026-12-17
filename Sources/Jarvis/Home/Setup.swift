import ApplicationServices
import AppKit
import AVFoundation
import JarvisMac
import SwiftUI

/// What has to be in place before Jarvis can do its work. macOS only lets the user grant these.
enum SetupStep: CaseIterable, Identifiable {
    case microphone, accessibility, screen, speech, signIn

    var id: Self { self }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .screen: "Screen Recording"
        case .speech: "Speech model"
        case .signIn: "Claude account"
        }
    }

    var reason: String {
        switch self {
        case .microphone: "To hear you. Speech is turned into text on this Mac."
        case .accessibility: "To click, type and move windows for you."
        case .screen: "To see what is on the screen. Reopen Jarvis after allowing it."
        case .speech: "Apple's model for the language you speak, about 100 MB."
        case .signIn: "Run \"ant auth login\" in Terminal, or add an API key in Settings."
        }
    }

    func isDone(_ credentials: Credentials) async -> Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        case .screen: CGPreflightScreenCaptureAccess()
        case .speech: await Preferences.language.isInstalled
        case .signIn: await (try? credentials.current()) != nil
        }
    }

    /// Nil where the user has to do it somewhere else.
    var button: String? {
        switch self {
        case .microphone, .accessibility, .screen: "Allow…"
        case .speech: "Download from Apple"
        case .signIn: nil
        }
    }

    func request() async throws {
        switch self {
        case .microphone: if !(await AVCaptureDevice.requestAccess(for: .audio)) { Self.openSettings("Privacy_Microphone") }
        case .accessibility: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screen: if !CGRequestScreenCaptureAccess() { Self.openSettings("Privacy_ScreenCapture") }
        case .speech: try await Preferences.language.download()
        case .signIn: break
        }
    }

    private static func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct SetupList: View {
    private static let checkInterval: Duration = .seconds(2)

    let controller: Controller
    var showsOnlyMissing = false
    @LocalState private var done: Set<SetupStep>?
    @LocalState private var busy: SetupStep?
    @LocalState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let done {
                ForEach(SetupStep.allCases.filter { !showsOnlyMissing || !done.contains($0) }) { step in row(step, isDone: done.contains(step)) }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        }
        .task {
            while !Task.isCancelled {
                // This view lives on when its window is closed, but then nobody needs to know.
                if done == nil || NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { await check() }
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    private func check() async {
        var found: Set<SetupStep> = []
        for step in SetupStep.allCases where await step.isDone(controller.credentials) { found.insert(step) }
        done = found
    }

    private func row(_ step: SetupStep, isDone: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(isDone ? .green : .secondary)
                .accessibilityLabel(isDone ? "Done" : "Missing")
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                Text(step.reason).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if busy == step { ProgressView().controlSize(.small) } else if !isDone, let button = step.button { Button(button) { request(step) } }
        }
    }

    private func request(_ step: SetupStep) {
        Task {
            busy = step
            problem = nil
            do { try await step.request() } catch { problem = "\(step.title): \(error.localizedDescription)" }
            busy = nil
        }
    }
}
