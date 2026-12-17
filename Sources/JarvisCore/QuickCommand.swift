import Foundation

/// A request simple enough to carry out on the Mac itself, with no trip to Claude. Only whole sentences count:
/// "scroll down" is one, "scroll down to the comments" is not.
public enum QuickCommand: Sendable, Equatable {
    public enum MediaKey: Sendable, Equatable { case louder, quieter, mute, unmute, playPause }

    case open(String)
    case visit(String)
    /// Search results for something to play. Opening them is a head start; picking one is left to Claude.
    case play(String, String)
    case window(WindowRequest.Verb)
    case place(Placement)
    case scroll(Scroll.Direction, times: Int)
    case key(String)
    case media(MediaKey, times: Int)
    case undo
    /// "Wapas karo": only what Jarvis did. People say it to each other, too, so it never presses ⌘Z in an app by itself.
    case putBack
    case sleep

    /// True when it moves or changes the window in front.
    public var arranges: Bool { switch self { case .window, .place: true; default: false } }

    /// False when Claude still has to do the rest.
    public var finishesRequest: Bool { if case .play = self { false } else { true } }

    public init?(_ text: String, apps: [String]) {
        let spoken = text.lowercased()
        let words = SpokenWords.words(text)
        guard !words.isEmpty, !SpokenWords.isNegative(words) else { return nil }
        if Self.sleepPhrases.contains(words.joined(separator: " ")) { self = .sleep; return }
        let trimmed = Self.withoutPoliteness(words)
        let once = Self.once(trimmed)
        guard let command = Self.fixed(trimmed) ?? Self.search(once) ?? Self.opening(once, spoken: spoken, apps: apps) else { return nil }
        self = command
    }

    private static let sleepPhrases: Set = [
        "stop listening", "jarvis stop", "jarvis stop listening", "jarvis band karo", "jarvis band ho jao", "sunna band karo",
        "go to sleep", "jarvis go to sleep",
    ]
    private static let polite: Set = ["jarvis", "hey", "ok", "okay", "please", "bhai", "bhaiya", "yaar", "zara", "thoda", "now", "abhi", "jaldi", "se", "just", "na"]

    private static func withoutPoliteness(_ words: [String]) -> [String] {
        var rest = words[...]
        while let first = rest.first, polite.contains(first) { rest.removeFirst() }
        while let last = rest.last, polite.contains(last) { rest.removeLast() }
        for opener in [["can", "you"], ["could", "you"], ["will", "you"]] where rest.starts(with: opener) { rest = rest.dropFirst(2) }
        return Array(rest)
    }

    /// People repeat themselves when nothing seems to happen: "Open Safari. Open Safari." is one wish.
    private static func once(_ words: [String]) -> [String] {
        let length = (1..<max(words.count, 1)).first { words.count.isMultiple(of: $0) && zip(words, words.dropFirst($0)).allSatisfy(==) }
        return length.map { Array(words.prefix($0)) } ?? words
    }
}

// MARK: - Fixed phrases

extension QuickCommand {
    /// Words that carry no meaning of their own in a window or scrolling command.
    private static let filler: Set = [
        "the", "this", "it", "that", "window", "to", "on", "in", "isko", "kisco", "kisko", "ise", "ye", "yeh", "wala", "karo", "kar", "do", "de", "dena",
        "mein", "me", "ko", "move", "make", "put", "snap", "side", "par", "pe", "kholo", "thoda", "video", "a", "open", "page",
    ]

    private static let phrases: [String: QuickCommand] = [
        "minimize": .window(.minimize), "minimise": .window(.minimize), "chhota": .window(.minimize),
        "maximize": .place(.maximize), "maximise": .place(.maximize), "full screen": .window(.fullscreen), "fullscreen": .window(.fullscreen),
        "left half": .place(.left), "right half": .place(.right), "left hand": .place(.left), "right hand": .place(.right),
        "top half": .place(.top), "bottom half": .place(.bottom),
        "center": .place(.center), "centre": .place(.center),
        "scroll down": .scroll(.down, times: 1), "scroll up": .scroll(.up, times: 1), "down": .scroll(.down, times: 1), "up": .scroll(.up, times: 1),
        "neeche": .scroll(.down, times: 1), "niche": .scroll(.down, times: 1), "upar": .scroll(.up, times: 1), "oopar": .scroll(.up, times: 1),
        "neeche scroll": .scroll(.down, times: 1), "niche scroll": .scroll(.down, times: 1), "upar scroll": .scroll(.up, times: 1),
        "undo": .undo, "new tab": .key("cmd+t"), "naya tab": .key("cmd+t"), "close tab": .key("cmd+w"), "tab band": .key("cmd+w"),
        "go back": .key("cmd+["), "back jao": .key("cmd+["), "refresh": .key("cmd+r"), "reload": .key("cmd+r"),
        "volume up": .media(.louder, times: 1), "louder": .media(.louder, times: 1), "awaaz badhao": .media(.louder, times: 1), "volume badhao": .media(.louder, times: 1),
        "volume down": .media(.quieter, times: 1), "quieter": .media(.quieter, times: 1), "awaaz kam": .media(.quieter, times: 1), "volume kam": .media(.quieter, times: 1),
        "mute": .media(.mute, times: 1), "unmute": .media(.unmute, times: 1),
        "pehle jaisa": .putBack, "wapas jao": .key("cmd+["),
        // What the recogniser writes when Indian voices say these. Telling it the words beforehand changes nothing. Only spellings with no other
        // meaning are here: "undo" also comes out as "Under" and "tab band karo" as "Tap band karo", and those are left to Claude.
        "andu": .putBack, "ando": .putBack, "pele jaisa": .putBack, "play jaisa": .putBack, "vapas jao": .key("cmd+["),
        "chota": .window(.minimize), "ne scroll": .scroll(.down, times: 1),
        "awaz badhao": .media(.louder, times: 1), "was badhao": .media(.louder, times: 1),
        "awaz kam": .media(.quieter, times: 1), "va kam": .media(.quieter, times: 1),
    ]
    // ponytail: "pause" presses the play/pause key, so it starts a video that is already standing still. Asking the player first would take its app's script.
    /// Single words that only mean something here when the sentence has more to it ("move it left", not "left").
    private static let needsContext: [String: QuickCommand] = [
        "left": .place(.left), "right": .place(.right), "top": .place(.top), "bottom": .place(.bottom), "pause": .media(.playPause, times: 1),
        "scroll": .scroll(.down, times: 1),
    ]
    /// People say "wapas do" to each other, so only these count, word for word.
    private static let puttingBack: Set = ["wapas karo", "wapas kar do", "wapas lao", "vapas karo", "vapas kar do", "vapas lao"]

    private static func fixed(_ words: [String]) -> QuickCommand? {
        if puttingBack.contains(words.joined(separator: " ")) { return .putBack }
        let core = words.filter { !filler.contains($0) }
        guard !core.isEmpty else { return nil }
        // "Up. Up. Up." is one phrase said three times.
        for length in 1...core.count where core.count.isMultiple(of: length) {
            let phrase = Array(core.prefix(length))
            let times = core.count / length
            guard (1..<times).allSatisfy({ core[($0 * length)..<(($0 + 1) * length)].elementsEqual(phrase) }) else { continue }
            let key = phrase.joined(separator: " ")
            if let command = phrases[key] { return command.movesWindow(words) ? nil : command.repeated(times) }
            if words.count > core.count, let command = needsContext[key] { return command }
        }
        return nil
    }

    /// "Move the window down" is not about scrolling, and how far is for Claude to judge.
    private func movesWindow(_ words: [String]) -> Bool {
        guard case .scroll = self else { return false }
        return !words.contains("scroll") && (words.contains("window") || words.contains("move"))
    }

    private func repeated(_ times: Int) -> QuickCommand {
        let most = 20
        return switch self {
        case .scroll(let direction, _): .scroll(direction, times: min(times, most))
        case .media(let key, _) where key == .louder || key == .quieter: .media(key, times: min(times, most))
        default: self
        }
    }
}

// MARK: - Searching

extension QuickCommand {
    private static let searchPages = [
        "youtube": "https://www.youtube.com/results?search_query=", "google": "https://www.google.com/search?q=",
    ]
    private static let searchEndings = [["search", "karo"], ["search", "kar", "do"], ["search", "kar"], ["search"], ["dhundo"], ["dhoondo"], ["khojo"]]
    private static let playEndings = [["chalao"], ["chala", "do"], ["laga", "do"], ["lagao"], ["play", "karo"], ["play", "kar", "do"], ["bajao"]]

    private static func search(_ words: [String]) -> QuickCommand? {
        // "search YouTube for X"
        if words.count > 3, words[0] == "search", words[2] == "for" { return results(on: words[1], for: words.dropFirst(3)) }
        // "search for X on YouTube", "play X on YouTube"
        if words.count > 3, words[words.count - 2] == "on", let verb = words.first, let site = words.last {
            let subject = words.dropFirst().dropLast(2)
            if verb == "search" { return results(on: site, for: subject.first == "for" ? subject.dropFirst() : subject) }
            if verb == "play" { return results(on: site, for: subject, playing: true) }
        }
        // "YouTube pe X search karo", "YouTube pe X chalao"
        guard words.count > 3, ["pe", "par", "mein", "me"].contains(words[1]) else { return nil }
        let rest = words.dropFirst(2)
        for (endings, playing) in [(searchEndings, false), (playEndings, true)] {
            if let ending = endings.first(where: { rest.suffix($0.count).elementsEqual($0) }) {
                return results(on: words[0], for: rest.dropLast(ending.count), playing: playing)
            }
        }
        return nil
    }

    private static func results(on site: String, for words: ArraySlice<String>, playing: Bool = false) -> QuickCommand? {
        let query = words.joined(separator: " ")
        guard let page = searchPages[site], !query.isEmpty, !(playing && site != "youtube"),
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) else { return nil }
        return playing ? .play(query, page + encoded) : .visit(page + encoded)
    }
}

// MARK: - Opening apps and sites

extension QuickCommand {
    private static let openings = [["go", "to"], ["open", "up"], ["open"], ["launch"], ["start"]]
    private static let hindiOpenings = [["khol", "do"], ["khol", "de"], ["khol", "dena"], ["kholo"], ["khol"], ["kholna"], ["kholiye"], ["open", "karo"],
                                        ["open", "kar", "do"], ["open", "kar"], ["chalu", "karo"], ["chalu", "kar", "do"], ["launch", "karo"],
                                        ["start", "karo"], ["pe", "jao"], ["par", "jao"],
                                        // What the recogniser writes when it expects English and hears "kholo".
                                        ["kalo"], ["khalo"], ["kolo"], ["colo"], ["cholo"], ["khulo"], ["call"]]

    /// "WhatsApp call" is not "WhatsApp kholo" misheard.
    private static let callers: Set = ["whatsapp", "facetime", "phone", "skype", "telegram", "teams", "zoom", "meet", "signal"]
    private static let nicknames = ["vs code": "visual studio code", "vscode": "visual studio code", "settings": "system settings",
                                    "system preferences": "system settings", "capcut": "capcut", "premiere": "adobe premiere pro"]

    private static func opening(_ words: [String], spoken: String, apps: [String]) -> QuickCommand? {
        guard let name = subject(of: words) else { return nil }
        let wanted = name.joined(separator: " "), app = nicknames[wanted] ?? wanted
        if let app = exactly(app, in: apps) { return .open(app) }
        // Before similar names, so that "open YouTube" does not open an app called "YouTube Music".
        if let site = WebAddress.sites[wanted.hasSuffix(" com") ? String(wanted.dropLast(4)) : wanted] { return .visit(site) }
        if let app = installed(app, in: apps) { return .open(app) }
        return address(in: spoken, matching: name).map(QuickCommand.visit)
    }

    /// The thing to open, once the verb and small words around it are gone.
    private static func subject(of words: [String]) -> [String]? {
        var rest: ArraySlice<String>?
        if let verb = openings.first(where: { words.starts(with: $0) }) { rest = words.dropFirst(verb.count) }
        if let verb = hindiOpenings.first(where: { words.suffix($0.count).elementsEqual($0) }) { rest = words.dropLast(verb.count) }
        guard var name = rest else { return nil }
        if words.last == "call", callers.contains(where: name.contains) { return nil }  // here it may well be a call that is wanted
        if name.first == "the" { name.removeFirst() }
        if let last = name.last, ["app", "ko", "website"].contains(last) { name.removeLast() }
        return name.isEmpty ? nil : Array(name)
    }

    /// WhatsApp's name starts with an invisible character, which nobody says.
    private static func plain(_ name: String) -> String {
        String(String.UnicodeScalarView(name.lowercased().unicodeScalars.filter { $0.properties.generalCategory != .format }))
    }

    private static func exactly(_ wanted: String, in apps: [String]) -> String? { apps.first { plain($0) == wanted } }

    /// The one installed app with this name. "Chrome" finds "Google Chrome"; a name that fits two apps finds none.
    public static func installed(_ wanted: String, in apps: [String]) -> String? {
        if let exact = exactly(wanted, in: apps) { return exact }
        let matches = apps.filter { " \(plain($0)) ".contains(" \(wanted) ") }
        return matches.count == 1 ? matches[0] : nil
    }

    /// A web address such as "example.org", spoken as one word.
    private static func address(in spoken: String, matching name: [String]) -> String? {
        guard let match = spoken.firstMatch(of: /(?:^|\s)((?:[a-z0-9\-]+\.)+[a-z]{2,})(?:[.\s]|$)/) else { return nil }
        let host = String(match.1)
        return WebAddress.isHost(host) && SpokenWords.words(host) == name ? "https://\(host)/" : nil
    }
}
