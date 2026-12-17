import Foundation

extension SafetyPolicy {
    /// So many letters that the user did not say may be in an address to an unknown site, for paths such as "about/contact".
    private static let mostUnsaidLetters = 24
    /// Pages pass their visitors on to pages that do the same, but not more often than this.
    private static let longestChain = 3
    private static let runnable = programs.union(["sh", "zsh", "bash", "scpt", "scptd", "applescript", "py", "rb", "pl", "plist", "iso", "xip", "exe", "url",
                                                  "docm", "xlsm", "pptm", "webarchive"])
    private static let applicationFolders = ["/Applications/", "/System/Applications/", "/System/Library/CoreServices/", NSHomeDirectory() + "/Applications/",
                                             "/System/Volumes/Preboot/Cryptexes/App/System/Applications/"]  // where Safari really is

    /// Apps with an address bar, for scripts also by their identifiers.
    static let browsers: Set = ["google chrome", "safari", "brave browser", "microsoft edge", "arc", "firefox", "chromium", "vivaldi", "opera", "orion", "dia", "comet",
                                "chatgpt atlas", "zen", "duckduckgo", "com.google.chrome", "com.apple.safari"]

    /// Judges opening an app, an address or a file. `front` names the app and window the user is in.
    public func open(_ request: OpenRequest, from front: String = "") -> Verdict {
        if let address = WebAddress.read(request.target) { return visit(address.absoluteString, from: front) }  // judged exactly as it will be opened
        if request.settingsPane != nil { return .allow }
        if request.target.contains(/^[A-Za-z][A-Za-z0-9+.\-]*:/) { return .refuse("Only web addresses, apps and files can be opened.") }
        guard request.target.hasPrefix("/") || request.target.hasPrefix("~") else { return .allow }
        return openFile(URL(filePath: (request.target as NSString).expandingTildeInPath), with: request.app)
    }

    private func openFile(_ written: URL, with app: String?) -> Verdict {
        // What gets opened is what a link or an alias points to.
        let file = ((try? URL(resolvingAliasFileAt: written, options: [.withoutUI, .withoutMounting])) ?? written).resolvingSymlinksInPath()
        let kind = file.pathExtension.lowercased(), question = "Should I open \(file.lastPathComponent)?"
        if kind == "app" {
            let isInstalled = Self.applicationFolders.contains { file.path.hasPrefix($0) }
            return isInstalled ? .allow : .confirm("This app is not in the Applications folder. \(question)")
        }
        let isFile = (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        let isProgram = kind.isEmpty && isFile && FileManager.default.isExecutableFile(atPath: file.path)
        let isHandedToCode = app.map(Self.runsCode) ?? false
        return isProgram || isHandedToCode || Self.runnable.contains(kind) ? .confirm("This can run code. \(question)") : .allow
    }

    /// An address can carry away what is on the screen, and a mail or message can ask for one to be opened.
    func visit(_ address: String, from front: String = "", depth: Int = 0) -> Verdict {
        let host = WebAddress.host(of: address), site = host.isEmpty ? "this address" : host
        if address.contains("formResponse") { return confirm(.sending, doing: "submit a form to \(site)") }  // Google Forms takes answers this way
        if WebAddress.isFamiliar(address) {
            let next = WebAddress.inside(address)
            if depth == Self.longestChain, !next.isEmpty { return confirm(.carrying, doing: "open \(site)") }
            return next.lazy.map { visit($0, from: front, depth: depth + 1) }.first { $0 != .allow } ?? .allow
        }
        if host.isEmpty || isTelling(address, to: host) { return confirm(.carrying, doing: "open \(site)") }
        return Self.isCorrespondence(front) && !hasNamed(host) ? confirm(.visiting, doing: "open \(site)") : .allow
    }

    /// True when an address holds more than the site's name, the user's own words and a short path.
    /// ponytail: a few letters could still be a secret. Asking about every path would stop that, and the user with it.
    private func isTelling(_ address: String, to host: String) -> Bool {
        let known = spokenWords.union(["https", "http", "www"]).union(WebAddress.domain(of: host).split { !$0.isLetter && !$0.isNumber }.map(String.init))
        // Where something runs that the user is building says nothing: "http://localhost:3000".
        let text = ["localhost", "127.0.0.1"].contains(host) ? address.replacing(/^[^:]*:\/\/[^\/?#]*/, with: "") : address
        let unsaid = (text.removingPercentEncoding ?? text).lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !known.contains(String($0)) }
        return unsaid.contains { $0.contains(where: \.isNumber) } || unsaid.joined().count > Self.mostUnsaidLetters
    }

    /// True when the user has said the site's name, in one word or several: "Hindustan Times" for hindustantimes.com.
    private func hasNamed(_ host: String) -> Bool {
        let name = String(WebAddress.domain(of: host).prefix { $0 != "." }), shortestName = 3
        guard name.count >= shortestName else { return false }
        return sentences.contains { words in
            words.indices.contains { start in
                var said = ""
                return words[start...].first { said += $0; return said.count >= name.count }.map { _ in said == name } ?? false
            }
        }
    }
}
