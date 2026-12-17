import AppKit
import JarvisCore

/// The apps installed on this Mac, by name.
public struct AppIndex: Sendable {
    private let paths: [String: URL]
    public let names: [String]

    private static let folders = ["/Applications", "/System/Cryptexes/App/System/Applications", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices/Applications",
                                  NSHomeDirectory() + "/Applications"]

    /// Looks through the Applications folders, and one level into their subfolders, where Adobe and others put theirs.
    public static func scan() -> AppIndex {
        func contents(_ folder: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        }
        let top = folders.flatMap { contents(URL(filePath: $0)) }
        let nested = top.filter { $0.pathExtension.isEmpty }.flatMap(contents)
        let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
        let apps = ([finder] + top + nested).filter { $0.pathExtension == "app" }
        return AppIndex(paths: Dictionary(apps.map { ($0.deletingPathExtension().lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first }))
    }

    private init(paths: [String: URL]) {
        self.paths = paths
        names = paths.keys.sorted()
    }

    /// The apps the user put there, not the ones that come with macOS.
    public var userInstalled: [String] { names.filter { paths[$0]?.path.hasPrefix("/Applications/") == true } }

    public func url(of name: String) -> URL? { fullName(of: name).flatMap { paths[$0] } }
    public func fullName(of name: String) -> String? { Self.match(name, in: names) }

    /// The best match for a name: the same, then "Chrome" for "Google Chrome", then one that starts with it.
    static func match(_ name: String, in names: [String]) -> String? {
        let wanted = name.lowercased().replacing(/\.app$/, with: "").trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return nil }
        return QuickCommand.installed(wanted, in: names) ?? names.first { $0.lowercased().hasPrefix(wanted) }
    }
}

/// Opens apps, addresses and files.
public struct Opener: Sendable {
    private static let launchLimit: Duration = .seconds(6)
    private static let windowLimit: Duration = .seconds(2)
    private static let pollInterval: Duration = .milliseconds(30)

    private let index: AppIndex
    public init(index: AppIndex) { self.index = index }

    /// Wakes the browser and the system services that open things. macOS puts them to rest after a while, and then the first time takes 0.4 s longer.
    public static func warmUp() async {
        guard let example = URL(string: "https://example.com") else { return }
        async let services: Void = wakeServices(with: example)
        if let browser = NSWorkspace.shared.urlForApplication(toOpen: example),
           let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL == browser }) {
            _ = Element.application(running.processIdentifier).focusedWindow?.title
        }
        await services
    }

    /// Goes all the way to opening a page without opening one: only an app that this site belongs to would be allowed to, and there is none.
    private static func wakeServices(with example: URL) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.requiresUniversalLinks = true
        configuration.promptsUserIfNeeded = false
        _ = try? await NSWorkspace.shared.open(example, configuration: configuration)  // always fails, which is the point
    }

    /// Opens what was asked for and returns the app that shows it.
    @discardableResult
    public func open(_ request: OpenRequest) async throws -> NSRunningApplication {
        let app = try await opening(request)
        Windows.show(app)
        return app
    }

    private func opening(_ request: OpenRequest) async throws -> NSRunningApplication {
        let target = request.target
        if let address = WebAddress.read(target) { return try await openAddress(address, request) }
        if let pane = request.settingsPane, let settings = NSWorkspace.shared.urlForApplication(toOpen: pane) {
            return try await NSWorkspace.shared.open([pane], withApplicationAt: settings, configuration: .init())
        }
        if target.hasPrefix("/") || target.hasPrefix("~") { return try await openFile(URL(filePath: (target as NSString).expandingTildeInPath), request) }
        guard let app = index.url(of: target) else { throw HandsError("No app called \"\(target)\" is installed.") }
        return try await launch(app, request)
    }

    private func openAddress(_ address: URL, _ request: OpenRequest) async throws -> NSRunningApplication {
        let chosen = try request.app.map { name in
            guard let url = index.url(of: name) else { throw HandsError("No app called \"\(name)\" is installed.") }
            return url
        }
        guard let browser = chosen ?? NSWorkspace.shared.urlForApplication(toOpen: address) else { throw HandsError("There is no web browser.") }
        if request.newWindow || request.profile != nil {
            if let chromium = Chromium(app: browser) { return try await chromium.openWindow(address, profile: request.profile) }
            if browser.lastPathComponent == "Safari.app" {
                // The address is percent-encoded by URL, so it cannot contain the quote that would end the string.
                _ = try await Script.run("tell application \"Safari\" to make new document with properties {URL:\"\(address.absoluteString)\"}")
            }
        }
        return try await NSWorkspace.shared.open([address], withApplicationAt: browser, configuration: .init())
    }

    private func openFile(_ file: URL, _ request: OpenRequest) async throws -> NSRunningApplication {
        guard FileManager.default.fileExists(atPath: file.path) else { throw HandsError("There is no file at \(file.path).") }
        if file.pathExtension == "app" { return try await NSWorkspace.shared.openApplication(at: file, configuration: .init()) }
        guard let app = request.app.flatMap(index.url) ?? NSWorkspace.shared.urlForApplication(toOpen: file) else {
            throw HandsError("No app can open \(file.lastPathComponent).")
        }
        return try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init())
    }

    private func launch(_ app: URL, _ request: OpenRequest) async throws -> NSRunningApplication {
        if request.newWindow || request.profile != nil, let chromium = Chromium(app: app) {
            return try await chromium.openWindow(nil, profile: request.profile)
        }
        let wasRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleURL == app && $0.isFinishedLaunching }
        let running = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
        if request.newWindow && wasRunning { try await Input().key(KeyCombo("cmd+n")) }
        return running
    }

    /// Waits for a window that was not there before, or for any window when the app had none to begin with.
    static func newWindow(of app: NSRunningApplication, besides old: Set<Int>, mustBeNew: Bool) async throws -> Element? {
        let deadline = ContinuousClock.now + (old.isEmpty ? launchLimit : windowLimit)
        while ContinuousClock.now < deadline {
            let windows = Windows.onScreen().filter { $0.pid == app.processIdentifier }
            if windows.contains(where: { !old.contains($0.number) }) || (!mustBeNew && !windows.isEmpty) {
                return Element.application(app.processIdentifier).focusedWindow
            }
            try await Task.sleep(for: pollInterval)
        }
        return Element.application(app.processIdentifier).focusedWindow
    }
}

/// Chrome and the browsers built on it, which take the profile and "new window" as start-up arguments.
struct Chromium {
    private static let dataFolders = [
        "Google Chrome.app": "Google/Chrome", "Brave Browser.app": "BraveSoftware/Brave-Browser", "Microsoft Edge.app": "Microsoft Edge",
        "Chromium.app": "Chromium", "Vivaldi.app": "Vivaldi",
    ]
    private let app: URL
    private let dataFolder: String

    init?(app: URL) {
        guard let folder = Self.dataFolders[app.lastPathComponent] else { return nil }
        self.app = app
        dataFolder = folder
    }

    func openWindow(_ address: URL?, profile: String?) async throws -> NSRunningApplication {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true  // the running browser takes over the arguments and the new copy quits by itself
        configuration.arguments = try [profile.map { "--profile-directory=\(try directory(of: $0))" }, "--new-window", address?.absoluteString].compactMap { $0 }
        let started = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        let bundle = Bundle(url: app)?.bundleIdentifier ?? ""
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).min { ($0.launchDate ?? .now) < ($1.launchDate ?? .now) } ?? started
    }

    /// Profiles are shown by name but stored in folders such as "Profile 2".
    private func directory(of profile: String) throws -> String {
        let file = URL.applicationSupportDirectory.appending(path: dataFolder).appending(path: "Local State")
        let state = try JSON.parse(Data(contentsOf: file))
        let profiles = (state["profile"]?["info_cache"]?.object ?? [:]).mapValues { $0["name"]?.string ?? "" }
        let wanted = profile.lowercased()
        guard let match = profiles.first(where: { $0.value.lowercased() == wanted }) ?? profiles.first(where: { $0.value.lowercased().contains(wanted) }) else {
            throw HandsError("There is no browser profile called \"\(profile)\". Profiles: \(profiles.values.sorted().joined(separator: ", ")).")
        }
        return match.key
    }
}
