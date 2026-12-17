import AppKit
import JarvisCore

extension MacHands {
    private static let activationTime: Duration = .milliseconds(60)
    /// How long an app may take to move the focus after a key or a click.
    private static let focusTime: Duration = .milliseconds(50)

    // MARK: - Mouse

    func performMouse(_ action: Action) async throws -> String {
        if case .window(let window) = scope { return try await performMouse(action, behind: window) }
        switch action {
        case .click(let click): try await self.click(click)
        case .drag(let from, let to, let flags): try await drag(from: from, to: to, holding: flags)
        case .move(let place):
            let point = try await currentView().map.toScreen(place)
            await show(point)
            try input.move(to: point)
        case .mouseDown:
            let place = try position()
            try await requireClick(at: place)
            try input.press(at: place)
        case .mouseUp: try await letGo(at: position())
        case .scroll(let scroll): try await self.scroll(scroll)
        case .cursorPosition:
            let spot = try await currentView().map.toImage(cursor ?? Input.pointer)
            return "X=\(Int(spot.x)), Y=\(Int(spot.y))"
        default: break
        }
        return "OK"
    }

    private func position() throws -> CGPoint {
        guard let cursor else { throw HandsError("Say where: the mouse has not been moved anywhere yet.") }
        return cursor
    }

    private func click(_ click: Click) async throws {
        let map = try await currentView().map
        let place = try click.at.map(map.toScreen) ?? position()
        await show(place)
        try await requireClick(at: place)
        try await input.click(click, at: place)
    }

    private func drag(from: CGPoint, to: CGPoint, holding flags: CGEventFlags) async throws {
        let map = try await currentView().map
        let start = try map.toScreen(from), end = try map.toScreen(to)
        await show(start)
        try await require(await judge(dropAt: end))
        try await requireClick(at: start)  // a very short drag is a click
        async let shown: Void = show(end)
        try await input.drag(from: start, to: end, holding: flags)
        await shown
    }

    private func letGo(at place: CGPoint) async throws {
        let isAllowed = await judge(dropAt: place) == .allow
        if !isAllowed { try await input.key(KeyCombo("Escape")) }  // ends the drag without dropping anything
        try input.release(at: place)
        // The user cannot click an answer while the mouse button is held down.
        if !isAllowed { throw HandsError("Nothing was dropped here, because the user has to allow it first. Use left_click_drag, which asks them.") }
    }

    /// Makes sure that a click will reach the window under this point.
    private func clearTheWay(to place: CGPoint) async throws {
        await stage.makeWay(at: place)
        if Windows.isOwn(place) { throw HandsError("Jarvis's own window is there, and only the user may use it. Work around it.") }
        guard let window = Windows.at(place), window.layer == 0,
              window.pid != NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let app = NSRunningApplication(processIdentifier: window.pid) else { return }
        // The first click on a window in the background is often swallowed, so bring it forward first.
        let target = Element.application(window.pid).windows.first { $0.frame == window.frame }
        Windows.bringForward(target, of: app)
        try await Task.sleep(for: Self.activationTime)
    }

    /// Nothing travels on the screen: the user found a cursor on its way slow to watch. Only where Claude is working is kept.
    private func show(_ place: CGPoint) async {
        cursor = place
    }

    private func scroll(_ scroll: Scroll) async throws {
        let view = try await currentView()
        let front = Windows.onScreen().first?.frame ?? view.map.display
        // Without a place from Claude, where it last clicked may be a search box in a toolbar, where the wheel moves nothing.
        let place = try scroll.at.map(view.map.toScreen) ?? Windows.scrollSpot(near: cursor ?? front.middle)
        await show(place)
        await stage.makeWay(at: place)
        try await input.scroll(scroll, at: place)
    }

    // MARK: - Judging clicks

    /// Stops here unless a click at this point is harmless or the user agrees to it. Nothing is in its way then.
    private func requireClick(at place: CGPoint) async throws {
        try await requireLasting {
            try await clearTheWay(to: place)
            return await judge(clickAt: place)
        }
    }

    private func judge(clickAt place: CGPoint) async -> Verdict {
        let policy = await policy()
        let (app, names) = await names(at: place)
        return names.lazy.map { policy.press(label: $0.label, role: $0.role, app: app) }.first { $0 != .allow } ?? .allow
    }

    private func judge(dropAt place: CGPoint) async -> Verdict {
        let policy = await policy()
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first  // the Trash is in there
        let inDock = dock.flatMap { Element.application($0.processIdentifier).hit(place)?.name }
        let below = await names(at: place).found.map(\.label)
        return ([inDock].compactMap { $0 } + below).lazy.map(policy.drop).first { $0 != .allow } ?? .allow
    }

    /// The app at a point and the names of what is there, from the innermost element out to the button around it.
    private func names(at place: CGPoint) async -> (app: String, found: [(label: String, role: String)]) {
        let window = if case .window(let window) = scope { window } else { Windows.at(place) }
        guard let window else { return ("", []) }
        let app = Element.application(window.pid)
        if app.wakeWebContent() { try? await Task.sleep(for: Self.webWakeTime) }
        guard var element = app.hit(place) else { return (window.app, []) }
        var found: [(String, String)] = []
        // Web pages can put many layers between a word and the button it is on. The names of other things that far out belong to whole parts of the page.
        let mostLevels = 10, nearbyLevels = 4
        for level in 0..<mostLevels {
            let role = element.role, isPressable = SafetyPolicy.pressableRoles.contains(role)
            if isPressable || level < nearbyLevels, let label = element.label(for: role) ?? (isPressable ? "" : nil) { found.append((label, role)) }
            guard !isPressable, let parent = element.parent else { break }
            element = parent
        }
        return (window.app, found)
    }

    // MARK: - Mouse in a window behind others

    /// Without a mouse, clicks become what they stand for: pressing the button or putting the caret into the field at that spot.
    private func performMouse(_ action: Action, behind window: WindowInfo) async throws -> String {
        let map = try await currentView().map
        switch action {
        case .click(let click):
            let place = try click.at.map(map.toScreen) ?? position()
            cursor = place
            try await requireLasting { await judge(clickAt: place) }
            guard click.count == 1, click.holding.isEmpty, let element = Element.application(window.pid).hit(place), element.press(with: click.button) else {
                throw HandsError("This cannot be clicked while the window is in the background. Use press, menu or the keyboard instead.")
            }
        case .scroll(let scroll):
            // Page keys move the part of the window that has the focus; the mouse wheel cannot reach a window in the background.
            let keys: [Scroll.Direction: String] = [.up: "Page_Up", .down: "Page_Down", .left: "Home", .right: "End"]
            let linesPerPage = 10
            try await input.key(KeyCombo(keys[scroll.direction] ?? "Page_Down"), times: max(1, scroll.amount / linesPerPage))
        case .cursorPosition:
            let spot = map.toImage(cursor ?? map.display.middle)
            return "X=\(Int(spot.x)), Y=\(Int(spot.y))"
        default: throw HandsError("Dragging and pointing are not possible while the window is in the background.")
        }
        return "OK"
    }

    // MARK: - Keyboard

    /// Keys normally go wherever the keyboard is. While that is Jarvis's own text field, they go straight to the app in front instead.
    private func keyboard() async -> Input {
        guard case .screen = scope, await stage.holdsKeyboard, let app = Windows.frontApp() else { return input }
        return Input(route: .app(app.processIdentifier))
    }

    /// Presses keys that the user asked for themselves, so there is nothing to check.
    public func press(_ combo: KeyCombo) async throws {
        try Element.requirePermission()
        try await keyboard().key(combo)
    }

    func performKeys(_ action: Action) async throws -> String {
        let input = await keyboard()
        switch action {
        case .type(let text): try await type(text, with: input)
        case .key(let combo, let times):
            try await requireKey(combo)
            try await input.key(combo)
            for _ in 1..<max(times, 1) {
                if combo.presses { try await requireKey(combo) }  // the press before may have opened a dialog
                try await input.key(combo)
            }
        case .holdKey(let combo, let seconds):
            try await requireKey(combo)
            try await input.hold(combo, for: .seconds(seconds))
        default: break
        }
        return "OK"
    }

    /// Types text, and looks again at where it goes whenever a Tab or Return in it may have moved the focus.
    /// ponytail: that look takes 50 ms for every line outside plain text areas. Compare the focused element instead if long texts in web editors feel slow.
    private func type(_ text: String, with input: Input) async throws {
        let policy = await policy(), tab = KeyCombo(code: CGKeyCode(48)), lineBreak = KeyCombo(code: CGKeyCode(36))
        var rest = text.replacing("\r\n", with: "\n")[...]
        var place = try await focus()
        while !rest.isEmpty {
            let part = rest.prefix { $0 != "\t" && !$0.isNewline }
            try await require(policy.type(String(part), at: place))
            try await input.type(part)
            rest.removeFirst(part.count)
            guard let next = rest.popFirst() else { return }
            let combo = next == "\t" ? tab : lineBreak, staysHere = next != "\t" && place.role == "AXTextArea"
            // A line break presses Return, which sends the message in a chat and the form on a page.
            if next != "\t", !staysHere || policy.key(combo, at: place) != .allow { try await requireKey(combo) }
            try await input.key(combo)
            lastInput = .now
            if !staysHere { place = try await focus() }
        }
    }

    private func requireKey(_ combo: KeyCombo) async throws {
        guard SafetyPolicy.matters(combo) else { return }
        let policy = await policy()
        try await requireLasting { policy.key(combo, at: try await focus()) }
        lastInput = .now
    }

    /// Where keys go right now, once the focus had time to follow what happened last.
    private func focus() async throws -> SafetyPolicy.Place {
        let rest = Self.focusTime - (ContinuousClock.now - lastInput)
        if rest > .zero { try await Task.sleep(for: rest) }
        if case .screen = scope, let panel = Windows.searchPanel { return SafetyPolicy.Place(app: panel, role: "AXTextField", isSecure: Input.isPasswordEntryActive) }
        let target = if case .window(let window) = scope { NSRunningApplication(processIdentifier: window.pid) } else { Windows.frontApp() }
        guard let target else { return SafetyPolicy.Place(app: "", isSecure: Input.isPasswordEntryActive) }
        return Element.application(target.processIdentifier).focus(in: target.localizedName ?? "")
    }
}

extension Element {
    private static let fieldRoles: Set = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// The name to judge a click by. What the user typed into a field is not its name.
    fileprivate func label(for role: String) -> String? {
        Self.fieldRoles.contains(role) ? string(kAXTitleAttribute) ?? string(kAXDescriptionAttribute) : name
    }

    /// Where keys go in this app.
    fileprivate func focus(in app: String) -> SafetyPolicy.Place {
        let window = focusedWindow, control = focused
        let role = control.map { $0.string(kAXSubroleAttribute) == kAXSearchFieldSubrole ? "AXSearchField" : $0.role } ?? ""
        let dialog = control?.element(kAXTopLevelUIElementAttribute) ?? window
        return SafetyPolicy.Place(app: app, title: window?.title ?? "", address: window?.string(kAXDocumentAttribute).flatMap(URL.init(string:)),
                                  role: role, name: control?.label(for: role) ?? "",
                                  text: Self.fieldRoles.contains(role) ? control?.string(kAXValueAttribute) ?? "" : "",
                                  isSecure: Input.isPasswordEntryActive || control?.isSecure == true, defaultButton: dialog?.element(kAXDefaultButtonAttribute)?.name)
    }

    /// Does what a click here would do, without a mouse. Returns false when this spot offers nothing of the kind.
    fileprivate func press(with button: Click.Button) -> Bool {
        if button == .left, Self.fieldRoles.contains(role) { return set(kAXFocusedAttribute, kCFBooleanTrue) }
        let action = button == .right ? kAXShowMenuAction : kAXPressAction
        let mostLevels = 4
        var element = self
        for _ in 0..<mostLevels {
            if element.actions.contains(action) { return element.perform(action) }
            guard let parent = element.parent else { return false }
            element = parent
        }
        return false
    }
}
