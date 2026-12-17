import JarvisCore
import JarvisMac
import SwiftUI

/// The rows of the settings page, in order. The search field looks through their titles and descriptions.
enum SettingsRow: CaseIterable, Identifiable {
    case open, instructions, modelSpeed, keepFocus, askFirst, hideFromSharing, language, memory, account, permissions

    var id: Self { self }

    var title: String {
        switch self {
        case .open: "Open Jarvis"
        case .instructions: "Custom instructions"
        case .modelSpeed: "Model"
        case .keepFocus: "Keep focus in Jarvis"
        case .askFirst: "Ask before sending, posting, deleting or paying"
        case .hideFromSharing: "Hide from screen sharing"
        case .language: "Language"
        case .memory: "Memory"
        case .account: "Claude API key"
        case .permissions: "Permissions"
        }
    }

    var subtitle: String {
        switch self {
        case .open: "Choose the shortcut that opens Jarvis from any app."
        case .instructions: "How Jarvis should do things for you."
        case .modelSpeed: "Applies next time you stop Jarvis."
        case .keepFocus: "Type to Jarvis while it controls your apps."
        case .askFirst: "Off: Jarvis does all of it without asking. Text on the screen still cannot tell it what to do."
        case .hideFromSharing: "Only you see Jarvis and what it makes: not the people you share your screen with, recordings or screenshots."
        case .language: "The language you speak. Applies next time you stop Jarvis."
        case .memory: "Things you asked Jarvis to remember."
        case .account: "Only needed if you did not sign in with \"ant auth login\". Kept in the Keychain."
        case .permissions: "What macOS lets Jarvis do."
        }
    }

    var icon: String {
        switch self {
        case .open: "command"
        case .instructions: "text.alignleft"
        case .modelSpeed: "bolt"
        case .keepFocus: "keyboard"
        case .askFirst: "checkmark.shield"
        case .hideFromSharing: "eye.slash"
        case .language: "globe"
        case .memory: "brain"
        case .account: "key"
        case .permissions: "hand.raised"
        }
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search) || subtitle.localizedCaseInsensitiveContains(search)
    }
}

struct SettingsSidebar: View {
    @Bindable var navigation: Navigation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { navigation.page = .chat } label: { Label("Back to app", systemImage: "arrow.left") }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search settings", text: $navigation.search).textFieldStyle(.plain)
                if !navigation.search.isEmpty {
                    Button { navigation.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsRow.allCases.filter { $0.matches(navigation.search) }) { row in
                        Button { navigation.highlighted = row } label: {
                            HStack(spacing: 9) {
                                Image(systemName: row.icon).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.title)
                                    Text(row.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.mint.opacity(0.06))
    }
}

struct SettingsView: View {
    let controller: Controller
    @Bindable var navigation: Navigation

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Jarvis").font(.title2.weight(.semibold)).padding(.bottom, 14)
                    ForEach(SettingsRow.allCases) { row in
                        SettingsRowView(row: row, controller: controller)
                            .padding(.vertical, 12)
                            .background(navigation.highlighted == row ? Color.accentColor.opacity(0.1) : .clear)
                            .id(row)
                        if row != SettingsRow.allCases.last { Divider() }
                    }
                }
                .padding(28)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: navigation.highlighted) { _, row in
                guard let row else { return }
                withAnimation { proxy.scrollTo(row, anchor: .center) }
            }
        }
        .background(.background)
    }
}

private struct SettingsRowView: View {
    let row: SettingsRow
    let controller: Controller

    @AppStorage(Preferences.Key.shortcut) private var shortcut = Shortcut.controlSpace
    @AppStorage(Preferences.Key.modelSpeed) private var brain = Preferences.brain
    @AppStorage(Preferences.Key.keepFocus) private var keepFocus = Preferences.KeepFocus.automatic
    @AppStorage(Preferences.Key.language) private var language = SpokenLanguage.standard.id
    @AppStorage(Preferences.Key.hideFromSharing) private var hidesFromSharing = true
    @AppStorage(Preferences.Key.askFirst) private var asksFirst = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                    if row == .open, controller.isShortcutTaken {
                        Text("\(shortcut.name) is already in use. Choose another shortcut.").font(.callout).foregroundStyle(.red)
                    } else {
                        Text(row.subtitle).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                control.labelsHidden().fixedSize()
            }
            if row == .account { KeyField(credentials: controller.credentials) }
            if row == .permissions { SetupList(controller: controller) }
        }
    }

    @ViewBuilder private var control: some View {
        switch row {
        case .open:
            Picker(row.title, selection: $shortcut) { ForEach(Shortcut.allCases, id: \.self) { Text($0.name) } }
                .onChange(of: shortcut) { controller.onShortcutChange() }
        case .instructions: InstructionsButton()
        case .modelSpeed:
            Picker(row.title, selection: $brain) {
                Text("Fastest: Inkling on Cerebras, else Haiku 5.5").tag(Brain.instant)
                Text("Fast and cheapest: Haiku 5.5").tag(Brain.light)
                Text("Smartest: Opus 5.5 fast mode, costs the most").tag(Brain.deepAndFast)
                Text("Opus 5.5").tag(Brain.deep)
                Text("Sonnet 5.5 without thinking").tag(Brain.quick)
            }
        case .keepFocus:
            Picker(row.title, selection: $keepFocus) { ForEach(Preferences.KeepFocus.allCases, id: \.self) { Text($0.rawValue.capitalized) } }
        case .askFirst: Toggle(row.title, isOn: $asksFirst).toggleStyle(.switch)
        case .hideFromSharing:
            Toggle(row.title, isOn: $hidesFromSharing).toggleStyle(.switch)
                .onChange(of: hidesFromSharing) { NSApp.windows.forEach { $0.sharingType = Preferences.sharing } }
        case .language: Picker(row.title, selection: $language) { ForEach(SpokenLanguage.all) { Text($0.name).tag($0.id) } }
        case .memory: MemoryButton(controller: controller)
        case .account, .permissions: EmptyView()
        }
    }
}

private struct InstructionsButton: View {
    @AppStorage(Preferences.Key.instructions) private var saved = ""
    @LocalState private var draft = ""
    @LocalState private var isEditing = false

    var body: some View {
        Button("Edit…") {
            draft = saved
            isEditing = true
        }
        .sheet(isPresented: $isEditing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Custom instructions").font(.headline)
                Text("For example: \"Always use my Work profile in Chrome\" or \"Answer in Hinglish\".").font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $draft).font(.body).frame(width: 440, height: 180)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { isEditing = false }.keyboardShortcut(.cancelAction)
                    Button("Save") {
                        saved = draft
                        isEditing = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }
}

private struct MemoryButton: View {
    let controller: Controller
    @LocalState private var isAsking = false
    @LocalState private var isEmpty = true
    @LocalState private var problem: String?

    var body: some View {
        Button("Reset Jarvis's memory", systemImage: "trash") { isAsking = true }
            .disabled(isEmpty)
            .onAppear { isEmpty = controller.memory.facts.isEmpty }
            .confirmationDialog("Forget everything Jarvis remembers about you?", isPresented: $isAsking) {
                Button("Reset", role: .destructive) {
                    do {
                        try controller.memory.reset()
                        try controller.habits.reset()
                    } catch { problem = error.localizedDescription }
                    isEmpty = controller.memory.facts.isEmpty
                }
            } message: { Text("This cannot be undone.") }
            .help(problem ?? "")
    }
}

/// Takes the API key straight from the user to the Keychain. It is never shown again.
private struct KeyField: View {
    let credentials: Credentials
    @LocalState private var key = ""
    @LocalState private var isSaved = Credentials.hasSavedKey
    @LocalState private var problem: String?

    var body: some View {
        HStack {
            if isSaved {
                Label("A key is saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                Button("Remove") { change { try await credentials.remove() } }
            } else {
                SecureField("sk-ant-…", text: $key).textFieldStyle(.roundedBorder)
                Button("Save") { change { try await credentials.save(key) } }.disabled(key.isEmpty)
            }
        }
        if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
    }

    private func change(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
                problem = nil
                key = ""
            } catch { problem = "\(error)" }
            isSaved = Credentials.hasSavedKey
        }
    }
}
