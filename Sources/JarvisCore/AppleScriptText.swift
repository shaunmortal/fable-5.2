import Foundation
import RegexBuilder

/// An AppleScript taken apart just far enough to tell its commands from its quoted text.
/// These rules look at what a page can make the model write, so none of them may take long, whatever the script looks like.
/// Patterns are made before a loop and not in it, because making one takes longer than using it.
struct AppleScriptText {
    /// Far more than a useful script has.
    private static let longestScript = 100_000, longestCode = 6000, mostStrings = 200

    /// The commands in lower case, one statement to a line, with every string replaced by its number, such as `tell application "0"`.
    private let code: String
    private let lines: [Substring]
    private let words: Set<Substring>
    let strings: [String]
    /// Every app the script names; nil stands for one it does not name with a plain string.
    let applications: [String?]

    /// Nil when it is not certain what is code and what is text. A quote in a comment or in a name between bars does not start a string,
    /// and neither is needed. Goes by Unicode scalars, because to Swift a quote with an accent on it is another character.
    init?(_ source: String) {
        guard source.utf8.count <= Self.longestScript else { return nil }
        var code = "", strings: [String] = []
        var rest = Substring(source).unicodeScalars
        while let next = rest.popFirst() {
            guard code.utf8.count <= Self.longestCode, strings.count <= Self.mostStrings else { return nil }
            if next == "\"" {
                guard let string = Self.string(from: &rest) else { return nil }
                code += " \"\(strings.count)\" "
                strings.append(string)
            } else {
                guard (" "..."~").contains(next) || "\t\n\r¬".unicodeScalars.contains(next), next != "|", next != "#" else { return nil }
                code.unicodeScalars.append(next)
            }
        }
        guard !code.contains("--"), !code.contains("(*") else { return nil }
        let commands = Self.reduced(code), texts = strings
        self.code = commands
        self.strings = texts
        lines = commands.split(separator: "\n")
        words = Set(commands.split { !$0.isLetter && $0 != "_" })
        applications = commands.matches(of: /\b(?:application|app)\b(?:\s+id)?(?:\s+"(\d+)")?/).map { match in
            match.1.flatMap { Int($0) }.map { texts[$0].lowercased() }
        }
    }

    private static func string(from rest: inout Substring.UnicodeScalarView) -> String? {
        var value = String.UnicodeScalarView()
        while let next = rest.popFirst() {
            if next == "\"" { return String(value) }
            guard next == "\\", let escaped = rest.popFirst() else { value.append(next); continue }
            value.append(["n": "\n", "r": "\r", "t": "\t"][escaped] ?? escaped)
        }
        return nil
    }

    /// Lower case, one statement to a line, every run of spaces reduced to one.
    static func squeezed(_ text: String) -> String {
        text.lowercased().replacing(/¬\s*/, with: " ").split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.joined(separator: "\n")
    }

    /// With a space on both sides of every sign, and after a number, because AppleScript needs none: `1to("a")` is `1 to ("a")`.
    /// Without what changes nothing: the word "the", and brackets around a single string.
    private static func reduced(_ code: String) -> String {
        // The folders that everybody looks into, as in `(path to desktop as text) & "notes.txt"`. One is as good as the other here.
        let folder = /\( path to (?:desktop|documents|downloads|movies|music|pictures)(?: folder)?(?: from user domain)?(?: as (?:text|string|alias))? \)/
        return squeezed(code.replacing(/[^\w\s"']/) { " \($0.output) " }.replacing(/(\d)(?=[A-Za-z])/) { "\($0.1) " })
            .replacing(#/\bthe /#, with: "")
            // A mail has a "read status", but to other apps these words mean: read the file called "status". Neither of these two can.
            .replacing(/\bset read status of\b/, with: "set status of")
            .replacing(/\bread status(?: of \w+)? (?:is|=)(?: not)? (?:true|false)\b/, with: "status")
            .replacing(Regex { folder; #/ & (?="\d+")/# }, with: "").replacing(folder, with: "desktop")
            .replacing(/\( ("\d+") \)/) { "\($0.1)" }
    }

    /// Whole words only, so that "run" is not found in "return" or "trunk".
    func says(_ phrase: String) -> Bool {
        guard phrase.split(separator: " ").allSatisfy(words.contains) else { return false }
        return !phrase.contains(" ") || code.ranges(of: phrase).contains { range in
            let before = range.lowerBound > code.startIndex ? code[code.index(before: range.lowerBound)] : " "
            let after = range.upperBound < code.endIndex ? code[range.upperBound] : " "
            return !before.isLetter && !after.isLetter && before != "_" && after != "_"
        }
    }

    // MARK: - Values

    /// One entry for every time this property gets a value, in `set url of document 1 to "0"` or `{ name : "1" }`.
    /// True when the value is a single string; about anything else nobody could say beforehand what it is.
    private func values(of property: String) -> [Bool] {
        guard words.contains(Substring(property)) else { return [] }
        let name = Regex { Anchor.wordBoundary; property; Anchor.wordBoundary }, set = #/\bset /#, string = /"\d+"/
        let inStatements = lines.filter { $0.contains(name) }.flatMap { line in
            // What stands between the first "set" and the next "to" gets everything that follows.
            let parts = line.split(separator: " to ")
            let given = zip(parts, parts.dropFirst()).filter { what, _ in
                what.firstRange(of: set).map { what[$0.upperBound...].contains(name) } ?? false
            }
            return given.map { line[$0.1.startIndex...].wholeMatch(of: string) != nil }
        }
        let entry = Regex { name; #/\s?:/#; Optionally { Capture(#/ "\d+"(?: [,}]|$)/#.anchorsMatchLineEndings()) } }
        return inStatements + code.matches(of: entry).map { $0.1 != nil }
    }

    private func builds(_ property: String) -> Bool { values(of: property).contains(false) }

    /// True when something can get a value in another way than with "set", or when it is not said what gets it.
    private var assignsIndirectly: Bool { ["copy", "reference", "ref", "set contents"].contains(where: says) }

    // MARK: - Files

    private var asksFinder: Bool { applications.contains("finder") || applications.contains("com.apple.finder") }
    private static let savingWords = ["save", "saving", "export"], placingWords = ["duplicate", "move", "make", "copy"]

    /// True when it can create, move or rename files.
    private var movesFiles: Bool {
        Self.savingWords.contains(where: says)
            || asksFinder && (Self.placingWords.contains(where: says) || !values(of: "name").isEmpty || !values(of: "extension").isEmpty)
    }

    /// True when files may end up where they decide what starts on this Mac, such as ~/Library/LaunchAgents, ~/.zshrc or /opt/homebrew/bin, or are programs.
    var namesHiddenPlace: Bool {
        guard movesFiles else { return false }
        // Anything can be the name of a file or a folder, except for an ending, as in `whose name ends with ".png"`.
        let names = code.matches(of: /(ends with |contains )?"(\d+)"/).filter { $0.1 == nil }.map { string($0.2).lowercased() }
        let onDisks = code.matches(of: /\bfolder "(\d+)" of disk "(\d+)"/).map { "\(string($0.2)):\(string($0.1))" }
        return names.contains { ["library", "applications"].contains($0) || $0.hasPrefix(".") } || Self.needSecondLook(strings + onDisks)
            || code.contains(/\bpath to (?!desktop|documents|downloads|movies|music|pictures|home)/) || asksFinder && !values(of: "extension").isEmpty
    }

    private func string(_ number: Substring) -> String { Int(number).map { strings[$0] } ?? "" }

    /// True for a whole path, unless it leads into one of the folders that everybody uses, for one that goes up again, and for programs.
    private static func needSecondLook(_ texts: [String]) -> Bool {
        let longestPath = 1024  // what comes later cannot be part of one
        let whole = /(?i)\/|~|[^:\/]+:(?:applications|bin|etc|library|opt|private|sbin|system|tmp|users|usr|var|volumes)(?::|$)/
        let everyday = /(?i)(?:~|\/users\/[^\/]+|[^:\/]+:users:[^:]+)[:\/](?:desktop|documents|downloads|movies|music|pictures)(?:[:\/]|$)/
        let hidden = /(?i)^:|::|[:\/]\.|[:\/]library|library[:\/]|launch(?:agents|daemons)/
        return texts.map { String($0.unicodeScalars.prefix(longestPath)) }.contains { text in
            text.contains(hidden) || text.prefixMatch(of: whole) != nil && text.prefixMatch(of: everyday) == nil
                || SafetyPolicy.programs.contains((text as NSString).pathExtension.lowercased())
        }
    }

    /// True when files end up in a place or get a name that is not written out in one piece, or are looked up among the settings in the home folder.
    var buildsPath: Bool {
        guard movesFiles else { return false }
        let built = /&|\bas (?:text|string|unicode text)\b|\b(?:string|character|text) id\b|\b(?:file|folder|alias) \(|\b(?:to|at) folder (?!"\d+"|\d)|[^"] of home whose\b/
        return assignsIndirectly || builds("path") || savesElsewhere || asksFinder && (builds("name") || looksUpPlaces || code.contains(built))
    }

    private var savesElsewhere: Bool {
        let save = /\b(?:save|saving|export)\b/
        let elsewhere = #/&| (?:in|to) (?!(?:file |alias )?"\d+"(?: (?:as|with|without|using)\b|$))/#
        return Self.savingWords.contains(where: says) && lines.contains { line in
            line.firstRange(of: save).map { line[$0.upperBound...].contains(elsewhere) } ?? false
        }
    }

    /// True unless everything that the Finder moves or makes goes to a place that is written out, such as `folder "0" of desktop`.
    /// One that is looked up, such as `first folder of home whose name begins with "0"`, could be any.
    private var looksUpPlaces: Bool {
        guard Self.placingWords.contains(where: says) else { return false }
        let move = /\b(?:move|duplicate)\b/, make = /\bmake\b/, file = #/\b(?:folder|file|alias|item)\b/#, spot = #/ (?:at|in) /#, tell = #/\btell /#
        let destinations = lines.flatMap { line in
            let moving = line.firstRange(of: move).map { line[$0.upperBound...] } ?? "", making = line.firstRange(of: make).map { line[$0.upperBound...] } ?? ""
            let moved = moving.split(separator: " to ", omittingEmptySubsequences: false).dropFirst()
            let made = making.contains(file) ? making.split(separator: spot, omittingEmptySubsequences: false).dropFirst() : []
            // Where nothing else is said, it happens in what the script is talking to.
            return moved + made + line.matches(of: tell).map { line[$0.range.upperBound...] }
        }
        let place = /(?:\( )?(?:(?:folder|disk) "\d+" of )*(?:(?:folder|disk|app|application(?: id)?) "\d+"|desktop|home|trash)(?: \))?/
        let options = #/ (?:to|with|without) /#
        return renamesPlaces || destinations.contains { text in
            let end = text.firstRange(of: options)?.lowerBound ?? text.endIndex
            return text[..<end].wholeMatch(of: place) == nil
        }
    }

    /// True when words such as "home" can mean something of the script's own: `set home to x`, `repeat with home in x`, `on f(home)`.
    private var renamesPlaces: Bool {
        code.contains(/(?m)(?:^|\W |\b(?:set|with|property|global|local) )(?:home|desktop|trash)\b|^(?:on|to) .*\b(?:home|desktop|trash)\b/)
    }

    /// True when a note gets anything but its old text with something before or after it, as in `set body of n to ( body of n ) & "0"`.
    var overwritesNote: Bool {
        guard says("body") else { return false }
        let set = #/\bset /#, text = /\b(?:body|properties)\b/, plain = /"\d+"|\w+/
        return assignsIndirectly || lines.contains { line in
            guard let start = line.firstRange(of: set)?.upperBound, let to = line[start...].firstRange(of: " to ") else { return false }
            let name = comparable(line[start..<to.lowerBound]), joined = line[to.upperBound...].split(separator: " & ").map(comparable)
            return name.contains(text) && !(joined.contains(name) && joined.allSatisfy { $0 == name || $0.wholeMatch(of: plain) != nil })
        }
    }

    /// Without brackets, and with the same number for the same string, so that it shows whether two of them mean the same note.
    private func comparable(_ code: Substring) -> String {
        String(code).replacing("( ", with: "").replacing(" )", with: "").replacing(/"(\d+)"/) { "\"\(strings.firstIndex(of: string($0.1)) ?? 0)\"" }
    }

    // MARK: - Addresses

    /// Also true for commands such as "OpenURL".
    var mentionsAddress: Bool { code.contains("url") }

    /// True when a page is sent to an address that is not written out in one piece.
    var buildsAddress: Bool {
        mentionsAddress && (assignsIndirectly || builds("url")) || code.contains(/(?m)\b(?:(?:open|get)url|search web for) (?!"\d+"(?: in |$))/)
    }
}
