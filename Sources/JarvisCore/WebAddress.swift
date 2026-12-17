import Foundation

/// Web addresses the way people say and write them.
public enum WebAddress {
    /// Sites people ask for by name.
    static let sites = [
        "youtube": "https://www.youtube.com/", "you tube": "https://www.youtube.com/", "google": "https://www.google.com/",
        "gmail": "https://mail.google.com/", "google maps": "https://www.google.com/maps", "maps": "https://www.google.com/maps",
        "google drive": "https://drive.google.com/", "google docs": "https://docs.google.com/", "google sheets": "https://sheets.google.com/",
        "google calendar": "https://calendar.google.com/", "google photos": "https://photos.google.com/", "google meet": "https://meet.google.com/",
        "whatsapp": "https://web.whatsapp.com/", "whatsapp web": "https://web.whatsapp.com/", "instagram": "https://www.instagram.com/",
        "facebook": "https://www.facebook.com/", "twitter": "https://x.com/", "x": "https://x.com/", "linkedin": "https://www.linkedin.com/",
        "reddit": "https://www.reddit.com/", "github": "https://github.com/", "netflix": "https://www.netflix.com/", "amazon": "https://www.amazon.in/",
        "flipkart": "https://www.flipkart.com/", "hotstar": "https://www.hotstar.com/", "spotify": "https://open.spotify.com/",
        "wikipedia": "https://www.wikipedia.org/", "chatgpt": "https://chatgpt.com/", "claude": "https://claude.ai/", "irctc": "https://www.irctc.co.in/",
        "youtube music": "https://music.youtube.com/", "youtube studio": "https://studio.youtube.com/", "telegram": "https://web.telegram.org/",
        "canva": "https://www.canva.com/", "pinterest": "https://www.pinterest.com/",
    ]
    /// Other sites that many people use. None of them hands what is in an address to strangers.
    private static let wellKnown = """
        accuweather.com airbnb.co.in airbnb.com amazon.com anthropic.com apple.com arxiv.org bbc.com bigbasket.com bing.com blinkit.com booking.com bookmyshow.com \
        coursera.org cricbuzz.com devpost.com duckduckgo.com ebay.com espncricinfo.com figma.com geeksforgeeks.org goibibo.com google.co.in imdb.com indiatimes.com \
        jiosaavn.com khanacademy.org leetcode.com makemytrip.com microsoft.com mozilla.org myntra.com ndtv.com notion.so npmjs.com nytimes.com openai.com \
        openstreetmap.org pexels.com pixabay.com primevideo.com python.org quora.com redbus.in skyscanner.co.in skyscanner.net stackoverflow.com swiggy.com \
        tripadvisor.com tripadvisor.in uber.com udemy.com unsplash.com w3schools.com weather.com yahoo.com youtu.be zomato.com
        """.split(separator: " ").map(String.init)
    private static let familiar = Set(sites.values.map { domain(of: host(of: $0)) } + wellKnown)
    /// Parts of familiar sites where anybody can put up a page or a program of their own.
    private static let strangers: Set = ["script.google.com", "sites.google.com", "translate.google.com"]

    static func isFamiliar(_ address: String) -> Bool {
        guard isReadable(address), let plain = address.removingPercentEncoding?.lowercased() else { return false }  // nobody can tell what it says
        let host = host(of: address), domain = domain(of: host)
        let hidesNext = domain == "bing.com" && plain.contains("/ck/")  // passes visitors on to an address in code: bing.com/ck/a?u=a1aHR0…
        return familiar.contains(domain) && !strangers.contains(host) && !hidesNext
    }

    /// False for an address that is longer than any useful one. To look at everything in it would take too long.
    private static func isReadable(_ address: String) -> Bool {
        let longest = 8000, mostValues = 40, longestFragment = 300
        let bytes = address.utf8, separators = [UInt8(ascii: "&"), UInt8(ascii: ";")]
        return bytes.count <= longest && bytes.count(where: separators.contains) <= mostValues && bytes.drop { $0 != UInt8(ascii: "#") }.count <= longestFragment
    }

    /// "example.org" is a site and "report.pdf" is a file. Only these endings count when nothing else tells them apart.
    private static let endings: Set = [
        "com", "org", "net", "in", "io", "ai", "co", "dev", "gov", "edu", "me", "tv", "info", "uk", "us", "ca", "au", "de", "fr", "eu", "jp", "xyz", "news", "blog",
        "shop", "store", "online", "site", "tech", "cloud", "live", "fm", "gg", "ly", "to", "be", "so", "biz", "page", "link", "world", "club", "space", "games",
    ]

    static func isHost(_ text: String) -> Bool {
        text.wholeMatch(of: /(?:[A-Za-z0-9\-]+\.)+([A-Za-z]{2,})/).map { endings.contains($0.1.lowercased()) } ?? false
    }

    /// The address a text stands for: "https://example.org/a", or just "example.org/a". Nil for the names of apps and files,
    /// and for anything with a backslash, which macOS and browsers read differently.
    public static func read(_ text: String) -> URL? {
        let line = inOneLine(text)
        guard !line.contains("\\") else { return nil }
        if let (start, scheme) = line.prefixMatch(of: /(?i)(https?):\/*/)?.output { return URL(string: "\(scheme.lowercased())://\(line.dropFirst(start.count))") }
        // The user's own machines, where hardly anything speaks https.
        if line.wholeMatch(of: /(?:localhost|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?(?:[\/?#].*)?/) != nil { return URL(string: "http://" + line) }
        let host = host(of: "https://" + line), start = line.prefix { !"/?#".contains($0) }
        guard !line.contains(where: \.isWhitespace), !(start == line && line.contains("@")) else { return nil }  // a search, a mail address
        // With something after it, even an unusual ending belongs to a site.
        let isSite = isHost(host) || start != line && host.wholeMatch(of: /(?:[a-z0-9\-]+\.)+[a-z]{2,}/) != nil
        return isSite ? URL(string: "https://" + line) : nil
    }

    /// What a browser may open when this is typed into its address bar, for judging it beforehand. Nil for a search.
    static func typed(_ text: String) -> String? {
        let line = inOneLine(text)
        if let scheme = line.prefixMatch(of: /(?i)(?:view-source:)?(?:https?:[\/\\]*|[a-z][a-z0-9+.\-]*:[\/\\]{2,})/) { return "https://" + line[scheme.range.upperBound...] }
        let start = line.prefix { !"/\\?#".contains($0) }, isAlone = start.count == line.count
        guard !start.contains(where: \.isWhitespace), !(isAlone && line.contains("@")) else { return nil }
        return couldBeSite(host(of: "https://" + line), isAlone: isAlone) ? "https://" + line : nil
    }

    /// Browsers know every ending there is, and the numbers that stand for a site.
    private static func couldBeSite(_ host: String, isAlone: Bool) -> Bool {
        let parts = host.split(separator: ".")
        if host.hasPrefix("[") { return true }
        if host.wholeMatch(of: /[\d.]+/) != nil { return parts.count == 4 || !isAlone && host.wholeMatch(of: /\d{8,10}/) != nil }
        if isAlone, parts.last?.allSatisfy(\.isNumber) == true { return false }  // "v2.0.1"
        return parts.count > 1 && !(isAlone && files.contains(String(parts[parts.count - 1]))) || !isAlone && host.hasPrefix("0x")
    }

    /// True when a browser or the Finder would hand this to another app, or connect to another machine: "shortcuts://run-shortcut?name=x".
    /// "site:example.org" is a search and "localhost:3000" a page.
    static func leavesTheWeb(_ text: String) -> Bool {
        guard let (_, name, slashes) = inOneLine(text).prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):([\/\\]*)/)?.output else { return false }
        let scheme = name.lowercased()
        return !pageSchemes.contains(scheme) && (slashes.count > 1 || scheme.hasPrefix("x-") || appSchemes.contains(scheme))
    }
    private static let pageSchemes: Set = ["http", "https", "view-source", "chrome", "edge", "brave", "arc", "about", "file"]
    private static let appSchemes: Set = ["facetime", "facetime-audio", "tel", "sms", "imessage", "mailto", "shortcuts", "ssh", "telnet", "vnc", "smb", "afp", "ftp"]

    private static let files: Set = ["pdf", "txt", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "jpg", "jpeg", "png", "gif", "html", "json"]

    /// Browsers drop tabs and line breaks from addresses, so "java", a line break and "script:" are one word to them.
    static func inOneLine(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).filter { $0 != "\t" && !$0.isNewline }
    }

    /// The host that a browser goes to. It takes "\\" for "/", what stands before an "@" for a user's name, and wide letters and dots for ordinary ones.
    /// Empty when the name hides something that cannot be part of one.
    static func host(of address: String) -> String {
        let start = address.replacing(/^[^:]*:[\/\\]*/, with: "").prefix { !"/\\?#".contains($0) }
        let host = (start.split(separator: "@").last ?? "").prefixMatch(of: /\[[^\]]*\]?|[^:]*/).map { String($0.0) } ?? ""  // "[::1]" has colons of its own
        let plain = (host.removingPercentEncoding ?? host).precomposedStringWithCompatibilityMapping.lowercased()
        return plain.contains { "/\\?#@ ".contains($0) } ? "" : plain.split { ".。".contains($0) }.joined(separator: ".")
    }

    /// The addresses that pages such as google.com/url?q=… pass their visitors on to. Some do without the "https:", as in ?q=//example.org/a.
    static func inside(_ address: String) -> [String] {
        let rest = address.replacing(/^[^:]*:[\/\\]*/, with: "")
        let next = (rest.removingPercentEncoding ?? rest).firstMatch(of: /(?is)https?:[\/\\]+(\S+)|\/amp\/(?:s\/)?(.+)/).flatMap { $0.1 ?? $0.2 }
        // A browser takes what follows the "#" along to the next page.
        let query = rest.drop { $0 != "?" }.dropFirst().prefix { $0 != "#" }, fragment = rest.drop { $0 != "#" }
        let values = query.split { "&;".contains($0) }.compactMap { field in
            let value = String((field.split(separator: "=", maxSplits: 1).last ?? field) + fragment).replacing("+", with: " ")
            return typed(value.removingPercentEncoding ?? value)
        }
        return (next.map { ["https://" + $0] } ?? []) + values
    }

    /// The part of a host that somebody had to register: "youtube.com" in m.youtube.com, "irctc.co.in" in www.irctc.co.in. Empty for a number.
    static func domain(of host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        if host.hasPrefix("[") || parts.last?.allSatisfy(\.isNumber) == true { return "" }
        let isTwoPartEnding = parts.count > 2 && parts[parts.count - 1].count == 2 && ["co", "com", "org", "net", "gov", "ac", "edu", "nic"].contains(parts[parts.count - 2])
        return parts.suffix(isTwoPartEnding ? 3 : 2).joined(separator: ".")
    }
}
