import CoreGraphics
import Foundation

extension SafetyPolicy {
    /// Where keys end up: the app, its window, and the control that has the focus.
    public struct Place: Sendable, Equatable {
        public var app: String
        public var title: String
        /// The page a browser shows.
        public var address: URL?
        public var role: String
        public var name: String
        /// What a text field holds.
        public var text: String
        public var isSecure: Bool
        /// The highlighted button of a dialog. Return presses it wherever the focus is.
        public var defaultButton: String?

        public init(app: String, title: String = "", address: URL? = nil, role: String = "", name: String = "", text: String = "", isSecure: Bool = false,
                    defaultButton: String? = nil) {
            self.app = app
            self.title = title
            self.address = address
            self.role = role
            self.name = name
            self.text = text
            self.isSecure = isSecure
            self.defaultButton = defaultButton
        }

        fileprivate var isTerminal: Bool {
            SafetyPolicy.isTerminal(app) || !Set(SpokenWords.words(name)).isDisjoint(with: ["terminal", "console", "shell"])
        }
        /// The address of a page on the web. Documents on this Mac have one, too, which says nothing here.
        private var page: URL? { address?.scheme?.hasPrefix("http") == true ? address : nil }
        /// What tells the app or the site. Anybody can write a title, so it only counts when no address is known.
        fileprivate var names: Set<String> {
            let host = page?.host()?.lowercased() ?? ""
            return Set(SpokenWords.words("\(app) \(address == nil ? title : host)") + [host, WebAddress.domain(of: host)])
        }
        /// The same with the steps of a page's path, such as "checkout".
        fileprivate var steps: Set<String> { names.union((page?.pathComponents ?? []).map { $0.lowercased() }) }
        /// True when a Return in a text field may open what is typed there.
        fileprivate var isBrowser: Bool { page != nil || SafetyPolicy.browsers.contains(app.lowercased()) }
        fileprivate var isText: Bool { ["AXTextArea", "AXTextField", "AXComboBox"].contains(role) }
        /// Nothing says that this is not a text field. A web page that has not been looked into yet is like that.
        fileprivate var isUnclear: Bool { ["", "AXWebArea", "AXGroup", "AXWindow", "AXScrollArea", "AXUnknown"].contains(role) }
    }

    private static let chatApps: Set = ["whatsapp", "messages", "slack", "telegram", "discord", "teams", "signal", "messenger", "instagram", "imessage",
                                        "skype", "wechat", "zoom", "viber", "mattermost", "snapchat", "chat.google.com"]
    /// Sites and apps where Command-Return sends or posts.
    private static let mailApps: Set = ["mail", "gmail", "outlook", "linkedin", "twitter", "x", "facebook", "reddit", "threads"]
    private static let moneyPages: Set = ["checkout", "checkouts", "payment", "payments", "billing", "buy", "transfer", "pay", "upi", "netbanking", "paypal", "paytm",
                                          "phonepe"]
    /// Sites where Return together with another key runs what is written in a cell.
    private static let codePages: Set = ["localhost", "127.0.0.1", "colab", "jupyter", "kaggle", "codespaces", "github.dev", "vscode.dev", "replit", "databricks", "azuredatabricks"]
    /// Panels that open whatever fits what was typed.
    public static let launchers: Set = ["spotlight", "siri", "alfred", "raycast"]
    /// Apps where the delete key alone removes what is selected.
    private static let keepers: Set = ["mail", "outlook", "photos", "notes", "calendar", "reminders", "contacts", "messages"]

    static func isCorrespondence(_ place: String) -> Bool { !chatApps.union(mailApps).isDisjoint(with: SpokenWords.words(place)) }

    /// False for keys that are harmless everywhere, so nobody has to look up where they go.
    public static func matters(_ combo: KeyCombo) -> Bool {
        combo.presses || combo.isDelete || combo.startsCode || combo.buildsCode || combo.entersCommand || combo.logsOut || combo.declinesSaving || combo.opensSelection
    }

    /// Judges a key press.
    public func key(_ combo: KeyCombo, at place: Place) -> Verdict {
        if combo.logsOut { return confirm(.accounts, doing: "log out of this Mac") }
        if place.isTerminal, combo.entersCommand { return confirm(.terminal, doing: "run it") }
        if Self.runsCode(place.app), combo.startsCode || combo.buildsCode && place.app == "Xcode" { return confirm(.code, doing: "run it") }
        if combo.isReturn, combo.startsCode, !Self.codePages.isDisjoint(with: place.names) { return confirm(.code, doing: "run it") }
        if combo.sendsMail, !Self.mailApps.isDisjoint(with: place.names) { return confirm(.sending, doing: "send it") }
        if combo.opensSelection, place.app == "Finder", !place.isText { return .refuse(Self.unseenSelection) }
        if combo.isReturn, Self.launchers.contains(place.app.lowercased()) { return .refuse("Use the open tool instead of \(place.app). It is quicker, too.") }
        if combo.declinesSaving, place.defaultButton != nil { return confirm(.deleting, doing: "close this without saving") }
        let isWriting = place.isText || place.role == "AXSearchField"
        if combo.isDelete, !isWriting, combo.flags.contains(.maskCommand) || !Self.keepers.isDisjoint(with: SpokenWords.words(place.app)) {
            return confirm(.deleting, doing: "delete what is selected")
        }
        guard combo.presses else { return .allow }
        if Self.pressableRoles.contains(place.role) { return press(label: place.name, role: place.role, app: place.app) }
        return combo.isReturn ? enter(combo, at: place) : .allow
    }

    /// Judges Return where it does not press the control that has the focus: in a text field or a dialog.
    private func enter(_ combo: KeyCombo, at place: Place) -> Verdict {
        if let button = place.defaultButton {
            let verdict = press(label: button, role: "AXButton", app: place.app)
            if verdict != .allow { return verdict }
        }
        if Self.isScript(place.text) { return confirm(.code, doing: "run this script in the page") }
        guard place.isText || place.isUnclear else { return .allow }
        if !Self.moneyPages.isDisjoint(with: place.steps) { return confirm(.spending, doing: "press Return here") }
        let senders = combo.flags.contains(.maskCommand) ? Self.chatApps.union(Self.mailApps) : Self.chatApps
        let isLineBreak = combo.flags.contains(.maskShift)
        if !isLineBreak, !senders.isDisjoint(with: place.names) { return confirm(.sending, doing: "send it") }
        guard place.role != "AXTextArea" else { return .allow }  // just text that happens to hold an address
        if WebAddress.leavesTheWeb(place.text) { return .refuse("Only web addresses can be opened this way.") }
        return place.isBrowser ? WebAddress.typed(place.text).map { visit($0) } ?? .allow : .allow
    }

    /// Judges typing text without line breaks.
    public func type(_ text: String, at place: Place) -> Verdict {
        if place.isSecure { return .refuse("This is a password field. Ask the user to type it themselves.") }
        if Self.isScript(text) { return confirm(.code, doing: "type a script into \(place.app)") }
        // A space presses a button that has the focus.
        let isPressing = text.contains(where: \.isWhitespace) && Self.pressableRoles.contains(place.role)
        return isPressing ? press(label: place.name, role: place.role, app: place.app) : .allow
    }

    /// Browsers run such an address instead of opening it.
    static func isScript(_ text: String) -> Bool {
        WebAddress.inOneLine(text).contains(/(?i)^\P{L}*(?:javascript:|data:[a-z]+\/[a-z0-9.+\-]+[;,])/)
    }
}

extension KeyCombo {
    /// True for the keys that press whatever has the focus.
    public var presses: Bool { isReturn || isSpace }

    private static let c: CGKeyCode = 8, v: CGKeyCode = 9, r: CGKeyCode = 15, b: CGKeyCode = 11, u: CGKeyCode = 32, d: CGKeyCode = 2, q: CGKeyCode = 12
    private static let a: CGKeyCode = 0, e: CGKeyCode = 14, k: CGKeyCode = 40, l: CGKeyCode = 37, w: CGKeyCode = 13, z: CGKeyCode = 6
    private static let o: CGKeyCode = 31, down: CGKeyCode = 125
    private static let backspace: CGKeyCode = 51, forwardDelete: CGKeyCode = 117, f5: CGKeyCode = 96, space: CGKeyCode = 49

    private var hasCommand: Bool { flags.contains(.maskCommand) }
    private var hasControl: Bool { flags.contains(.maskControl) }

    fileprivate var isSpace: Bool { code == Self.space && !hasCommand }
    fileprivate var isDelete: Bool { code == Self.backspace || code == Self.forwardDelete }
    fileprivate var logsOut: Bool { code == Self.q && flags.isSuperset(of: [.maskCommand, .maskShift]) }
    /// Sends a message in Apple's Mail.
    fileprivate var sendsMail: Bool { code == Self.d && flags.isSuperset(of: [.maskCommand, .maskShift]) }
    /// Command-D is "Don't Save" in a dialog.
    fileprivate var declinesSaving: Bool { code == Self.d && hasCommand }
    /// Opens the selected files in the Finder.
    fileprivate var opensSelection: Bool { hasCommand && (code == Self.o || code == Self.down) }
    /// Builds or tests in Xcode. Elsewhere these keys show the sidebar or make text bold.
    fileprivate var buildsCode: Bool { hasCommand && (code == Self.b || code == Self.u) }
    /// Runs something in apps made for code.
    fileprivate var startsCode: Bool {
        (hasCommand || hasControl) && code == Self.r || code == Self.f5
            || isReturn && !flags.isDisjoint(with: [.maskCommand, .maskControl, .maskShift, .maskAlternate])
    }
    /// Runs something in a terminal. Control with most letters does so one way or another, so only the harmless ones are named.
    fileprivate var entersCommand: Bool {
        isReturn || hasCommand && code == Self.v || hasControl && ![Self.c, Self.z, Self.l, Self.a, Self.e, Self.u, Self.k, Self.w].contains(code)
    }
}
