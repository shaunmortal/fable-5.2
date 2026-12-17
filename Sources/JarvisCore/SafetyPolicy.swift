import Foundation

/// What may happen to an action.
public enum Verdict: Sendable, Equatable {
    case allow
    /// Ask the user this first. Only a click counts as a yes: a spoken one could come from a video.
    case confirm(String)
    /// Never do it. The text tells the model why.
    case refuse(String)
}

/// Decides in code, not in the prompt, which actions need the user's yes. Text on the screen can try to talk the
/// model into things; it cannot talk its way past this.
public struct SafetyPolicy: Sendable {
    private static let humanChecks = ["not robot", "captcha", "recaptcha", "hcaptcha", "you are human", "you're human", "i am human", "i'm human"]
    /// Words that change nothing about what a button does: "Place your order".
    private static let smallWords: Set = ["your", "my", "the", "this", "a", "an", "karein"]
    /// A longer label is a sentence that only mentions something.
    private static let longestButton = 8, longestLabel = 4
    private static let longestQuote = 60
    /// A fact that is not in the user's own words can say more than they did, and more the longer it is.
    private static let longestParaphrase = 80
    private static let buttonRoles: Set = ["AXButton", "AXMenuItem", "AXMenuButton"]
    /// Things that do something when they are pressed, with the mouse or with Return or the space bar.
    public static let pressableRoles: Set = ["AXButton", "AXLink", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXTab",
                                             "AXDisclosureTriangle", "AXMenuBarItem", "AXSwitch", "AXToggle"]

    /// What the user themselves said lately, sentence by sentence. Never text from the screen.
    let sentences: [[String]]
    let spokenWords: Set<String>

    public init(recentSpeech: [String] = []) {
        sentences = recentSpeech.map(SpokenWords.words)
        spokenWords = Set(sentences.flatMap { $0 })
    }

    /// Judges pressing something by its name.
    public func press(label: String, role: String, app: String = "") -> Verdict {
        let words = SpokenWords.words(label).filter { !Self.smallWords.contains($0) }
        let name = words.joined(separator: " "), what = label.isEmpty ? "press this" : "press \"\(label.prefix(Self.longestQuote))\""
        func mentions(_ phrase: String) -> Bool { " \(name) ".contains(" \(phrase) ") }
        if Self.humanChecks.contains(where: mentions) { return .refuse("This checks that a human is present. Ask the user to do it themselves.") }
        if let verdict = pressSpecial(name, role: role, app: app, doing: what) { return verdict }
        if role != "AXLink", Self.namesProgram(label) { return .confirm("This file can run code. Should I \(what)?") }
        let isButton = Self.buttonRoles.contains(role)
        if !isButton, Self.trashes.contains(name) { return .allow }  // a look into it, not a way to fill or empty it
        if isButton, label.wholeMatch(of: /\s*[₹$€£]\s?[\d.,]+\s*/) != nil { return confirm(.spending, doing: what) }
        let isShort = words.count <= (isButton ? Self.longestButton : Self.longestLabel)
        let concern = Concern.labelled.first { concern in
            concern.exact.contains(name) || isShort && concern.phrases.contains(where: mentions)
                || isButton && concern.phrases.contains { " \(name) ".hasPrefix(" \($0) ") }
        }
        return concern.map { confirm($0, doing: what) } ?? .allow
    }

    /// Judges what depends on the app: the same word can be harmless in another one.
    private func pressSpecial(_ name: String, role: String, app: String, doing what: String) -> Verdict? {
        func mentions(_ phrase: String) -> Bool { " \(name) ".contains(" \(phrase) ") }
        if Self.systemDialogs.contains(app.lowercased()), !Self.declining.contains(name) { return confirm(.warning, doing: what) }
        if Self.isTerminal(app), mentions("paste") { return confirm(.terminal, doing: what) }
        if Self.runsCode(app), Self.runWords.contains(where: mentions) { return confirm(.code, doing: what) }
        if app == "Finder", role == "AXMenuItem" {
            if name == "open" { return .refuse(Self.unseenSelection) }
            if Self.runsCode(name) { return confirm(.code, doing: what) }  // "Open With", and then the name of the app
        }
        let isSetting = Self.settingsApps.contains(app.lowercased()) && Self.switches.contains(role)
        return isSetting && !hasMentioned(name) ? confirm(.changingSettings, doing: what) : nil
    }

    static let unseenSelection = "Nobody has checked what is selected. Double-click it, or use the open tool with its path."
    private static let settingsApps: Set = ["system settings", "system preferences"]
    private static let switches: Set = ["AXCheckBox", "AXSwitch", "AXToggle"]

    /// True when the user has said at least half of these words.
    private func hasMentioned(_ name: String) -> Bool {
        let words = Set(name.split(separator: " ").map(String.init))
        return !words.isEmpty && words.intersection(spokenWords).count * 2 >= words.count
    }

    private static let trashes: Set = ["trash", "bin"]

    /// Judges letting go of something that was dragged here.
    public func drop(on label: String) -> Verdict {
        if Self.runsCode(label) { return confirm(.code, doing: "open this with \(label)") }
        return Self.trashes.contains(SpokenWords.words(label).joined(separator: " ")) ? confirm(.deleting, doing: "move this to the Trash") : .allow
    }

    /// Judges keeping a fact. It is read again in every conversation, so it has to come from the user and not from the screen.
    public func remember(_ written: String) -> Verdict {
        let fact = Memory.line(written), words = SpokenWords.words(fact), shortestTellingWord = 3
        let telling = Set(words.filter { $0.count >= shortestTellingWord }).subtracting(Self.frame)
        let isOwn = !telling.isEmpty && sentences.contains { said in
            let added = telling.subtracting(said).count  // one word may be Claude's, next to at least two of the user's
            return added <= 1 && added * 3 <= telling.count && SpokenWords.isNegative(said) == SpokenWords.isNegative(words)
        }
        let address = /@|:\/\/|[\p{L}\p{N}][.。．｡]\p{L}{2,}|\d+(?:\.\d+){3}/
        let holdsAddress = fact.split(whereSeparator: \.isWhitespace).contains { part in
            part.contains(address) && !hasSaid(SpokenWords.words(String(part)))  // but not "Node.js" if they said it
        }
        let isWanted = isOwn || fact.count <= Self.longestParaphrase && isAskedFor(.remembering)
        return isWanted && !holdsAddress ? .allow : .confirm("Should I remember this for good? \"\(fact)\"")
    }

    /// True when the user said these words, one right after the other.
    private func hasSaid(_ words: [String]) -> Bool {
        sentences.contains { " \($0.joined(separator: " ")) ".contains(" \(words.joined(separator: " ")) ") }
    }

    /// Words that only turn what the user said into a fact about them.
    private static let frame: Set = ["user", "user's", "users", "their", "they", "wants", "likes", "prefers", "does", "has", "are", "the", "and", "for", "when", "with", "that"]

    // MARK: - Asking

    func confirm(_ concern: Concern, doing what: String) -> Verdict {
        isAskedFor(concern) ? .allow : .confirm("\(concern.question). Should I \(what)?")
    }

    /// What turns a noun into a request when it follows: "message karo", "post it", "share the photo".
    private static let doing: Set = ["karo", "kar", "kardo", "karna", "kariye", "karde", "it", "this", "these", "them", "him", "her", "my", "the", "to", "with"]

    /// Words that start a message when its receiver follows: "message Mom I'm late". With the others it is about something else: "message from Mom", "mail dikhao".
    private static let messaging: Set = ["message", "text", "whatsapp", "email", "mail", "dm", "reply", "forward"]
    private static let polite: Set = ["please", "hey", "jarvis", "can", "could", "you", "now", "ok", "okay", "and", "then", "also", "just", "bhai", "zara"]
    private static let otherUses: Set = ["from", "of", "in", "size", "box", "address", "id", "app", "web", "list", "settings", "ka", "ki", "ke", "open", "show", "read", "check", "kholo",
                                         "khol", "dikhao", "dikha", "padho", "padh", "sunao", "dekho"]

    private static func startsMessage(_ sentence: [String]) -> Bool {
        let words = sentence.drop(while: polite.contains), shortestMessage = 3
        guard let first = words.first, let last = words.last, words.count >= shortestMessage else { return false }
        return messaging.contains(first) && ![words[words.startIndex + 1], last].contains(where: otherUses.contains)
    }

    /// True when the user has asked for this kind of thing in one of their last sentences. "Don't send it" asks for the opposite.
    private func isAskedFor(_ concern: Concern) -> Bool {
        sentences.contains { words in
            guard !SpokenWords.isNegative(words) else { return false }
            let sentence = " \(words.joined(separator: " ")) "
            return concern.isMessage && Self.startsMessage(words) || concern.requests.contains { sentence.contains(" \($0) ") }
                || zip(words, words.dropFirst()).contains { concern.nouns.contains($0) && Self.doing.contains($1) }
        }
    }
}

// MARK: - Programs

extension SafetyPolicy {
    private static let terminals: Set = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper"]
    private static let codeApps = ["script editor", "automator", "shortcuts", "xcode", "code", "cursor", "windsurf", "zed", "pycharm", "webstorm", "intellij",
                                   "android studio", "rstudio"]
    private static let runWords = ["run", "build", "debug", "debugging", "execute"]
    /// Where macOS itself asks whether something may run or have access.
    private static let systemDialogs: Set = ["coreservicesuiagent", "usernotificationcenter", "securityagent", "universalaccessauthwarn"]
    private static let declining: Set = ["cancel", "don't allow", "deny", "done", "not now", "don't open"]
    /// Files that start something on this Mac when they are opened.
    static let programs: Set = ["pkg", "mpkg", "dmg", "command", "tool", "terminal", "workflow", "action", "shortcut", "jar", "jnlp", "mobileconfig", "prefpane",
                                "webloc", "inetloc", "fileloc", "kext", "osax", "qlgenerator", "saver"]

    static func isTerminal(_ app: String) -> Bool { !terminals.isDisjoint(with: SpokenWords.words(app)) }

    static func runsCode(_ app: String) -> Bool {
        let name = " \(SpokenWords.words(app).joined(separator: " ")) "
        return isTerminal(app) || codeApps.contains { name.contains(" \($0) ") }
    }

    /// True for "setup.pkg" and "Zoom.dmg, 40 MB".
    private static func namesProgram(_ label: String) -> Bool {
        label.lowercased().split { $0.isWhitespace || ",;()".contains($0) }.contains { programs.contains((String($0) as NSString).pathExtension) }
    }
}

// MARK: - Concerns

extension SafetyPolicy {
    /// A kind of action with consequences, the button names that cause it, and the words with which a user asks for it.
    struct Concern: Sendable {
        let question: String
        /// Found anywhere in a short label.
        var phrases: [String] = []
        /// Must be the whole label, because the word is harmless in longer ones.
        var exact: Set<String> = []
        /// What a user says who wants this. Without any, they are always asked.
        var requests: [String] = []
        /// Words that are a request only together with what to do: "post it", but not "my last post".
        var nouns: Set<String> = []
        var isMessage = false

        static let spending = Concern(
            question: "This may spend money",
            phrases: ["buy", "pay", "purchase", "complete purchase", "confirm purchase", "confirm and pay", "payment", "checkout", "check out now",
                      "place order", "confirm order", "complete order", "submit order", "finish order", "order now", "book now", "confirm booking", "complete booking", "subscribe", "donate", "place bid", "start trial", "start free trial",
                      "send money", "transfer money", "add money", "recharge", "upgrade"],
            exact: ["transfer", "order", "book", "check out"])
        static let sending = Concern(
            question: "This sends something",
            phrases: ["send", "reply all"], exact: ["reply", "submit"],
            requests: ["send", "bhej", "bhejo", "bhejna", "bhejdo", "bhejiye", "submit", "jawab do", "jawab de"],
            nouns: ["message", "msg", "mail", "email", "text", "dm", "reply", "forward"], isMessage: true)
        static let publishing = Concern(
            question: "This publishes something",
            phrases: ["publish", "tweet", "go live", "post now"], exact: ["post", "share", "upload", "comment"],
            requests: ["publish", "go live", "live jao", "post daalo", "post daal do", "story daalo", "story daal do", "status daalo", "status daal do"],
            nouns: ["post", "tweet", "share", "upload", "comment", "live"])
        static let deleting = Concern(
            question: "This deletes something",
            phrases: ["delete", "trash", "erase", "don't save", "dont save", "discard", "uninstall", "empty bin", "move to bin", "revert to", "clear history", "clear data",
                      "clear browsing data"],
            exact: ["remove", "clear all", "reset", "format", "replace"],
            requests: ["delete", "hata", "hatao", "hatado", "erase", "remove", "replace", "mita", "mitao", "discard", "uninstall", "uda do", "udao"],
            nouns: ["trash", "bin", "clear", "reset", "revert"])
        static let accounts = Concern(
            question: "This changes an account or accepts terms",
            phrases: ["log out", "logout", "sign out", "sign up", "create account", "agree", "deactivate", "authorize", "authorise", "allow access", "grant access",
                      "accept all", "accept terms", "shut down", "restart"],
            exact: ["accept", "allow", "ok and accept", "install"],
            requests: ["log out", "logout", "sign out", "sign up", "signup", "create account", "create an account", "account banao", "account bana do", "agree", "accept",
                       "allow", "authorize", "authorise", "install", "restart", "shut down", "shutdown", "deactivate"])
        static let terminal = Concern(question: "This runs a command in the terminal")
        static let code = Concern(question: "This runs code", requests: ["run", "build", "execute", "debug", "compile"])
        static let warning = Concern(question: "macOS wants an answer from you")
        static let visiting = Concern(question: "This opens a site you have not mentioned", requests: ["link", "links", "url"])
        static let carrying = Concern(question: "This address may carry something from your screen away")
        static let hidden = Concern(question: "This puts a file in a place that needs a second look")
        static let filing = Concern(
            question: "This saves or moves something",
            requests: ["save", "export", "move", "copy", "duplicate", "rename", "organise", "organize", "sort", "arrange", "tidy", "clean up", "archive", "saaf",
                       "add", "put", "title", "call it", "naam", "rakho", "daalo", "daal do", "jodo"])
        static let changingSettings = Concern(question: "This changes a setting you have not mentioned")
        static let remembering = Concern(
            question: "This is kept for good",
            requests: ["remember that", "remember this", "remember it", "remember my", "remember i", "remember me", "yaad rakh", "yaad rakhna", "yaad rakho", "yaad rakhiye",
                       "yaad rakhiyega", "yaad kar lo", "yaad kar le"])

        fileprivate static let labelled = [spending, sending, publishing, deleting, accounts]
    }
}
