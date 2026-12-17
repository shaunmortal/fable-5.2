import JarvisCore
import SwiftUI

/// The property wrapper behind SwiftUI's `@State`. That name now stands for a macro which only comes with Xcode, and this builds without Xcode.
typealias LocalState = SwiftUI.State

/// The main window: a place to type, what was said so far, and the settings.
struct HomeView: View {
    let controller: Controller
    @Bindable var navigation: Navigation

    var body: some View {
        NavigationSplitView {
            Group {
                switch navigation.page {
                case .chat: ChatSidebar(controller: controller, navigation: navigation)
                case .settings: SettingsSidebar(navigation: navigation)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } detail: {
            switch navigation.page {
            case .chat: ChatView(controller: controller, chat: navigation.chat)
            case .settings: SettingsView(controller: controller, navigation: navigation)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

/// Which page of the window is open.
@Observable final class Navigation {
    enum Page { case chat, settings }
    var page = Page.chat
    /// An earlier chat to look at; nil for the current one.
    var chat: Transcript.Chat.ID?
    var search = ""
    var highlighted: SettingsRow?
}

private struct ChatSidebar: View {
    let controller: Controller
    let navigation: Navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Jarvis").font(.title3.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10)
            List {
                Button {
                    controller.startNewChat()
                    navigation.chat = nil
                } label: { Label("New chat", systemImage: "square.and.pencil") }
                Button { controller.toggleCallAnswers() } label: {
                    Label(controller.answersCall ? "Stop Q&A" : "Q&A in a call", systemImage: "person.2.wave.2")
                }
                .help("Jarvis listens to the others in a video call instead of you, and shows you answers to their questions.")
                if controller.transcript.chats.count > 1 {
                    Section("Recents") {
                        ForEach(controller.transcript.chats.dropFirst()) { chat in
                            Button(chat.title) { navigation.chat = chat.id }.lineLimit(1)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .buttonStyle(.plain)
            HStack {
                Button { navigation.page = .settings } label: { Label("Settings", systemImage: "gearshape") }
                Spacer()
                Button { controller.toggle() } label: { FlowerIcon().frame(width: 18, height: 18) }
                    .help(controller.isOpen ? "Stop Jarvis" : "Open Jarvis")
                    .accessibilityLabel(controller.isOpen ? "Stop Jarvis" : "Open Jarvis")
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .background(Color.mint.opacity(0.06))
    }
}

/// Jarvis's mark: the orb's flower with the cursor in it.
struct FlowerIcon: View {
    var body: some View {
        SwiftUI.Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size)
            context.stroke(Path(Shapes.flower(in: frame.insetBy(dx: 0.8, dy: 0.8))), with: .foreground, lineWidth: max(1, size.width / 15))
            context.fill(Path(Shapes.cursor(in: frame.insetBy(dx: size.width * 0.33, dy: size.height * 0.33))), with: .foreground)
        }
    }
}

private struct ChatView: View {
    let controller: Controller
    let chat: Transcript.Chat.ID?

    private var lines: [Transcript.Line] {
        let chats = controller.transcript.chats
        return (chats.first { $0.id == chat } ?? chats[0]).lines
    }

    var body: some View {
        VStack(spacing: 0) {
            if lines.isEmpty {
                Spacer()
                FlowerIcon().frame(width: 34, height: 34).foregroundStyle(.secondary)
                Text("What should we do?").font(.title2).padding(.top, 12)
                SetupList(controller: controller, showsOnlyMissing: true).frame(maxWidth: 460).padding(.top, 20)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) { ForEach(lines) { LineView(line: $0) } }.padding(24)
                }
                .defaultScrollAnchor(.bottom)
            }
            Composer { controller.take($0) }.frame(maxWidth: 620).padding(20)
        }
        .frame(maxWidth: .infinity)
        .background(.background)
    }
}

private struct LineView: View {
    let line: Transcript.Line

    var body: some View {
        let isUser = line.speaker == .user
        Text(line.text)
            .textSelection(.enabled)
            .padding(.horizontal, isUser ? 12 : 0)
            .padding(.vertical, isUser ? 7 : 2)
            .background { if isUser { Capsule().fill(.quaternary) } }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}

private struct Composer: View {
    let send: (String) -> Void
    @LocalState private var text = ""
    @FocusState private var isFocused: Bool

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 10) {
            TextField("Do anything", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($isFocused)
                .onSubmit(submit)
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(Circle().fill(words.isEmpty ? Color.gray.opacity(0.4) : .blue))
            }
            .buttonStyle(.plain)
            .disabled(words.isEmpty)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 16)
        .padding([.trailing, .vertical], 9)
        .background(RoundedRectangle(cornerRadius: 22).fill(.background).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard !words.isEmpty else { return }
        send(words)
        text = ""
    }
}
