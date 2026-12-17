import AppKit
import JarvisCore

extension MacHands {
    /// How long a browser takes to describe a page after being asked to.
    static let webWakeTime: Duration = .milliseconds(450)
    private static let longestText = 12_000
    private static let mostSuggestions = 40

    func performInApps(_ action: Action) async throws -> String {
        switch action {
        case .open(let request): try await open(request)
        case .window(let request): try await change(request)
        case .press(let label, let app): try await press(label, in: app)
        case .menu(let path, let app): try await choose(path, in: app)
        case .read(let app, let find): try await read(app, find: find)
        case .script(let source):
            try await { try await require(await policy().script(source)); return try await Script.run(source) }()
        default: "OK"
        }
    }

    /// The app an action is about. A helper never leaves its own.
    private func app(named name: String?) throws -> NSRunningApplication {
        guard case .window(let window) = scope else { return try Windows.runningApp(named: name) }
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { throw HandsError("\(window.app) has quit.") }
        return app
    }

    // MARK: - Opening and arranging

    private func open(_ wanted: OpenRequest) async throws -> String {
        let windows = Windows.onScreen(), front = Windows.frontApp(), index = await apps()
        var request = wanted
        request.app = wanted.app.map { index.fullName(of: $0) ?? $0 }  // "Term" has to be judged as what it opens
        let start = "\(front?.localizedName ?? "") \(windows.first { $0.pid == front?.processIdentifier }?.title ?? "")"
        try await require(await policy().open(request, from: start))
        let before = Set(windows.map(\.number))
        let app = try await Opener(index: index).open(request)
        let isWindowExpected = request.newWindow || request.profile != nil
        let window = try await Opener.newWindow(of: app, besides: before, mustBeNew: isWindowExpected)
        if let window, request.place != nil || request.display != nil {
            try await place(window, of: app, place: request.place ?? .maximize, frame: nil, display: request.display)
        }
        return window == nil ? "Opened \(app.localizedName ?? request.target). It has no window yet." : "Opened."
    }

    private func change(_ request: WindowRequest) async throws -> String {
        let app = try app(named: request.app)
        let element = Element.application(app.processIdentifier)
        let minimized = request.verb == .restore && request.title == nil ? element.windows.first { $0.flag(kAXMinimizedAttribute) } : nil
        let window = try minimized ?? Windows.window(of: element, titled: request.title)
        if request.verb == .place || request.place != nil || request.frame != nil || request.display != nil {
            try await place(window, of: app, place: request.place, frame: request.frame, display: request.display)
        }
        if request.verb != .place { try await Windows.change(request.verb, window, of: app) }
        return "OK"
    }

    private func place(_ window: Element, of app: NSRunningApplication, place: Placement?, frame: CGRect?, display number: Int?) async throws {
        let displays = await Windows.displays()
        let now = window.frame ?? .zero
        guard let here = displays.first(where: { $0.frame.contains(now.middle) }) ?? displays.first else { throw HandsError("There is no display.") }
        guard let display = number.map({ number in displays.first { $0.number == number } }) ?? here else {
            throw HandsError("There is no display \(number ?? 0). This Mac has \(displays.count).")
        }
        let target: CGRect = if let frame { try await currentView().map.toScreen(frame) }
            else if let place { place.frame(in: display.usable) }
            else { Self.sameSpot(now, from: here.usable, to: display.usable) }
        try await Windows.place(window, of: Element.application(app.processIdentifier), at: target)
        Windows.bringForward(window, of: app)
    }

    /// The same place on another display, shrunk if it would not fit.
    private static func sameSpot(_ frame: CGRect, from: CGRect, to: CGRect) -> CGRect {
        let size = CGSize(width: min(frame.width, to.width), height: min(frame.height, to.height))
        func share(_ value: Double, _ low: Double, _ room: Double) -> Double { room > 0 ? min(max((value - low) / room, 0), 1) : 0 }
        return CGRect(x: to.minX + share(frame.minX, from.minX, from.width - frame.width) * (to.width - size.width),
                      y: to.minY + share(frame.minY, from.minY, from.height - frame.height) * (to.height - size.height),
                      width: size.width, height: size.height).integral
    }

    // MARK: - Pressing by name

    private func press(_ label: String, in name: String?) async throws -> String {
        let app = try app(named: name)
        let element = Element.application(app.processIdentifier)
        let root = try Windows.window(of: element, titled: nil)
        var match = Self.find(label, in: root)
        if match == nil, element.wakeWebContent() {
            try await Task.sleep(for: Self.webWakeTime)
            match = Self.find(label, in: root)
        }
        guard let match else { throw HandsError("Nothing called \"\(label)\" was found in \(app.localizedName ?? "the app"). Click it on the screenshot instead.") }
        let policy = await policy(), spot = match.element.frame?.middle
        if let spot { cursor = spot }
        try await requireLasting {
            [label, match.element.name ?? ""].lazy.map { policy.press(label: $0, role: match.role, app: app.localizedName ?? "") }.first { $0 != .allow } ?? .allow
        }
        if match.element.actions.contains(kAXPressAction), match.element.perform(kAXPressAction) { return "Pressed \"\(match.name ?? label)\"." }
        guard spot != nil else { throw HandsError("\"\(label)\" cannot be pressed.") }
        _ = try await performMouse(.click(Click()))  // where the cursor is now
        return "Clicked \"\(match.name ?? label)\"."
    }

    /// The thing that best fits a name: the exact name before a similar one, something pressable before plain text.
    private static func find(_ label: String, in root: Element) -> Element.Node? {
        let wanted = plain(label)
        var best: (node: Element.Node, score: Int)?
        root.walk { node in
            let score = node.texts.map { text -> Int in
                let text = plain(text)
                return text == wanted ? 6 : text.hasPrefix(wanted) ? 4 : wanted.count > 2 && text.contains(wanted) ? 2 : 0
            }.max() ?? 0
            let total = score == 0 ? 0 : score + (SafetyPolicy.pressableRoles.contains(node.role) ? 1 : 0)
            if total > best?.score ?? 0 { best = (node, total) }
            return total < 7
        }
        return best?.node
    }

    private static func plain(_ text: String) -> String {
        text.lowercased().replacing("…", with: "").replacing("...", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Menus

    private func choose(_ path: [String], in name: String?) async throws -> String {
        let app = try app(named: name)
        guard var level = Element.application(app.processIdentifier).element(kAXMenuBarAttribute) else { throw HandsError("The app has no menu bar.") }
        for (depth, title) in path.enumerated() {
            let items = level.elements(kAXChildrenAttribute).flatMap { $0.role == kAXMenuRole ? $0.elements(kAXChildrenAttribute) : [$0] }
            let wanted = Self.plain(title)
            guard let item = items.first(where: { Self.plain($0.title ?? "") == wanted }) ?? items.first(where: { Self.plain($0.title ?? "").hasPrefix(wanted) }) else {
                let titles = items.compactMap(\.title).prefix(Self.mostSuggestions).joined(separator: ", ")
                throw HandsError("There is no \"\(title)\" in \(depth == 0 ? "the menu bar" : path[depth - 1]). It has: \(titles).")
            }
            level = item
        }
        let title = level.title ?? path[path.count - 1]
        guard level.flag(kAXEnabledAttribute) else { throw HandsError("\"\(title)\" is dimmed right now.") }
        try await require(await policy().press(label: title, role: kAXMenuItemRole, app: app.localizedName ?? ""))
        guard level.perform(kAXPressAction) else { throw HandsError("\"\(title)\" could not be chosen.") }
        return "OK"
    }

    // MARK: - Reading

    private func read(_ name: String?, find: String?) async throws -> String {
        let app = try app(named: name)
        let element = Element.application(app.processIdentifier)
        let root = try Windows.window(of: element, titled: nil)
        if element.wakeWebContent() { try await Task.sleep(for: Self.webWakeTime) }
        var lines: [String] = []
        root.walk(inReadingOrder: true) { node in
            if let line = Self.line(for: node), line != lines.last { lines.append(line) }
            return true
        }
        let wanted = find.map { Self.around($0, in: lines) } ?? lines
        guard !wanted.isEmpty else { throw HandsError(find.map { "\"\($0)\" is not in this window." } ?? "This window has no readable text. Use the screenshot.") }
        let text = wanted.joined(separator: "\n")
        return text.count > Self.longestText ? text.prefix(Self.longestText) + "\n(cut off; use find to look for something)" : text
    }

    private static func line(for node: Element.Node) -> String? {
        guard let text = node.texts.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return switch node.role {
        case "AXStaticText", "AXHeading": text
        case "AXTextField", "AXTextArea", "AXComboBox": "[field] " + node.texts.joined(separator: ": ")
        case "AXLink": "[link] " + text
        case "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton": "[button] " + text
        case "AXImage": "[image] " + text
        default: nil
        }
    }

    private static func around(_ text: String, in lines: [String]) -> [String] {
        let context = 2
        let hits = lines.indices.filter { lines[$0].localizedCaseInsensitiveContains(text) }
        let wanted = Set(hits.flatMap { max(0, $0 - context)...min(lines.count - 1, $0 + context) })
        return wanted.sorted().map { lines[$0] }
    }
}
