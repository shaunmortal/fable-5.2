import AppKit
import Observation
import SwiftUI

/// What the top of the screen shows.
@Observable final class HeadModel {
    struct Question: Identifiable {
        let id = UUID()
        let text: String
        let answer: (Bool) -> Void
    }

    var label = ""
    var isWorking = false
    var question: Question?
    var isTyping = false
}

/// Orb, pill, and below them a question or the text field when there is one.
struct Head: View {
    static let size = CGSize(width: 360, height: 250)
    private static let widestPill = 250.0
    private static let overlap = 4.0  // the orb's lowest petal covers the edge of the pill

    let model: HeadModel
    let orb: Orb
    let type: (Bool) -> Void
    let submit: (String) -> Void
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: -Self.overlap) {
                OrbHost(orb: orb)
                    .frame(width: Orb.size, height: Orb.size)
                    .onTapGesture { type(!model.isTyping) }
                    .accessibilityLabel("Jarvis")
                    .zIndex(1)
                Pill(label: model.label, isWorking: model.isWorking, type: { type(!model.isTyping) }, stop: stop)
                    .frame(maxWidth: Self.widestPill)
            }
            if let question = model.question { QuestionCard(question: question) }
            if model.isTyping { TypingField(submit: submit) { type(false) } }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .frame(width: Self.size.width, height: Self.size.height)
        .environment(\.controlActiveState, .key)  // the panel is never the active window, but its buttons must not look switched off
        .animation(.smooth(duration: 0.2), value: model.question?.id)
        .animation(.smooth(duration: 0.2), value: model.isTyping)
    }
}

private struct OrbHost: NSViewRepresentable {
    let orb: Orb
    func makeNSView(context: Context) -> Orb { orb }
    func updateNSView(_ view: Orb, context: Context) {}
}

private struct QuestionCard: View {
    let question: HeadModel.Question

    var body: some View {
        VStack(spacing: 10) {
            Text(question.text)
                .font(.system(size: 12, weight: .medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Don't allow") { question.answer(false) }
                Button("Allow") { question.answer(true) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.regular)
            Text("A spoken yes does not count here. Please click.").font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: 300)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .transition(.blurReplace)
    }
}

/// Lets the user type to Jarvis instead of speaking, while the app they are in stays in front.
private struct TypingField: View {
    let submit: (String) -> Void
    let close: () -> Void
    @LocalState private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Type to Jarvis", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($isFocused)
            .onSubmit {
                let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
                text = ""
                if words.isEmpty { close() } else { submit(words) }
            }
            .onExitCommand(perform: close)
            .padding(.horizontal, 14)
            .frame(width: 270, height: 32)
            .glassEffect(.regular, in: .capsule)
            .transition(.blurReplace)
            .onAppear { isFocused = true }
    }
}
