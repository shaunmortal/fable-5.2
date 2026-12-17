import CoreGraphics
import Foundation

public struct Click: Sendable, Equatable {
    public enum Button: Sendable { case left, right, middle }
    public var button: Button
    public var count: Int
    public var at: CGPoint?
    public var holding: CGEventFlags

    public init(button: Button = .left, count: Int = 1, at: CGPoint? = nil, holding: CGEventFlags = []) {
        self.button = button
        self.count = count
        self.at = at
        self.holding = holding
    }
}

public struct Scroll: Sendable, Equatable {
    public enum Direction: String, Sendable, CaseIterable { case up, down, left, right }
    public var direction: Direction
    public var amount: Int
    public var at: CGPoint?
    public var holding: CGEventFlags

    public init(direction: Direction, amount: Int, at: CGPoint? = nil, holding: CGEventFlags = []) {
        self.direction = direction
        self.amount = amount
        self.at = at
        self.holding = holding
    }
}

public struct OpenRequest: Sendable, Equatable {
    public var target: String
    public var app: String?
    public var profile: String?
    public var newWindow: Bool
    public var place: Placement?
    public var display: Int?

    public init(target: String, app: String? = nil, profile: String? = nil, newWindow: Bool = false, place: Placement? = nil, display: Int? = nil) {
        self.target = target
        self.app = app
        self.profile = profile
        self.newWindow = newWindow
        self.place = place
        self.display = display
    }

    /// The pane of System Settings that this asks for, if it does: "x-apple.systempreferences:com.apple.BluetoothSettings". It is only shown, nothing changes.
    public var settingsPane: URL? { target.wholeMatch(of: /x-apple\.systempreferences:[\w.\-]+(?:\?[\w.\-]+)?/) == nil ? nil : URL(string: target) }
}

public struct WindowRequest: Sendable, Equatable {
    public enum Verb: String, Sendable, CaseIterable {
        case place, focus, minimize, restore, fullscreen, close
        case exitFullscreen = "exit_fullscreen", hideApp = "hide_app"
    }
    public var verb: Verb
    public var app: String?
    public var title: String?
    public var place: Placement?
    public var frame: CGRect?
    public var display: Int?

    public init(verb: Verb, app: String? = nil, title: String? = nil, place: Placement? = nil, frame: CGRect? = nil, display: Int? = nil) {
        self.verb = verb
        self.app = app
        self.title = title
        self.place = place
        self.frame = frame
        self.display = display
    }
}

public struct Drawing: Sendable, Equatable {
    public enum Shape: String, Sendable, CaseIterable { case box, circle, arrow, underline }
    public var shape: Shape
    public var region: CGRect
}

public struct BackgroundJob: Sendable, Equatable {
    public var app: String
    public var goal: String
    public var label: String
}

/// One checked request from the model. Nothing reaches the mouse, keyboard or an app before it has passed through here.
public enum Action: Sendable, Equatable {
    case screenshot
    case zoom(CGRect)
    case click(Click)
    case drag(from: CGPoint, to: CGPoint, holding: CGEventFlags)
    case move(CGPoint)
    case mouseDown
    case mouseUp
    case cursorPosition
    case scroll(Scroll)
    case type(String)
    case key(KeyCombo, times: Int)
    case holdKey(KeyCombo, seconds: Double)
    case wait(seconds: Double)
    case task(String)
    case say(String)
    /// Something Claude made for the user, such as a game or a calculator: one HTML page, shown in a window of Jarvis.
    case page(title: String, html: String)
    case open(OpenRequest)
    case window(WindowRequest)
    case press(label: String, app: String?)
    case menu(path: [String], app: String?)
    case read(app: String?, find: String?)
    case draw(Drawing)
    case script(String)
    case remember(String)
    case background(BackgroundJob)

    private static let maxTypedCharacters = 20_000
    private static let maxWait = 300.0
    private static let maxPageCharacters = 400_000, longestPageTitle = 80

    public init(_ use: ToolUse) throws(ActionError) {
        guard use.input["INVALID_JSON"] == nil else { throw ActionError("The input was not valid JSON. Send the call again.") }
        let fields = Fields(use.input)
        self = use.toolset == "computer" ? try Self.computer(use.name, fields) : try Self.custom(use.name, fields)
    }

    private static func computer(_ name: String, _ fields: Fields) throws(ActionError) -> Action {
        switch name {
        case "screenshot": return .screenshot
        case "zoom": return .zoom(try fields.region("region"))
        case "left_click": return .click(try click(fields))
        case "right_click": return .click(try click(fields, button: .right))
        case "middle_click": return .click(try click(fields, button: .middle))
        case "double_click": return .click(try click(fields, count: 2))
        case "triple_click": return .click(try click(fields, count: 3))
        case "left_click_drag":
            guard let from = try fields.point("start_coordinate"), let to = try fields.point("coordinate") else {
                throw ActionError("A drag needs start_coordinate and coordinate.")
            }
            return .drag(from: from, to: to, holding: try fields.modifiers())
        case "mouse_move":
            guard let point = try fields.point("coordinate") else { throw ActionError("coordinate is missing.") }
            return .move(point)
        case "left_mouse_down": return .mouseDown
        case "left_mouse_up": return .mouseUp
        case "cursor_position": return .cursorPosition
        case "scroll": return .scroll(try scroll(fields))
        case "type": return .type(try typed(fields))
        case "key": return .key(try KeyCombo(try fields.text("text")), times: min(max(fields.int("repeat") ?? 1, 1), 100))
        case "hold_key": return .holdKey(try KeyCombo(try fields.text("text")), seconds: try seconds(fields))
        case "wait": return .wait(seconds: try seconds(fields))
        default: throw ActionError("There is no computer action called \(name).")
        }
    }

    private static func custom(_ name: String, _ fields: Fields) throws(ActionError) -> Action {
        switch name {
        case "task": return .task(String(try fields.text("label").prefix(60)))
        case "say": return .say(try fields.text("text"))
        case "page":
            let html = try fields.text("html")
            guard html.count <= maxPageCharacters else { throw ActionError("The page is too long. Make it smaller.") }
            return .page(title: String(try fields.trimmed("title").prefix(longestPageTitle)), html: html)
        case "open":
            return .open(OpenRequest(
                target: try fields.trimmed("target"), app: fields.optionalText("app"), profile: fields.optionalText("profile"),
                newWindow: fields.bool("new_window"), place: try fields.choice("place"), display: fields.int("display")))
        case "window":
            guard let verb: WindowRequest.Verb = try fields.choice("action") else { throw ActionError("action is missing.") }
            return .window(WindowRequest(
                verb: verb, app: fields.optionalText("app"), title: fields.optionalText("title"),
                place: try fields.choice("place"), frame: try fields.frame("frame"), display: fields.int("display")))
        case "press": return .press(label: try fields.text("label"), app: fields.optionalText("app"))
        case "menu":
            let path = fields.texts("path")
            guard !path.isEmpty else { throw ActionError("path must list the menu names, for example [\"File\", \"Save\"].") }
            return .menu(path: path, app: fields.optionalText("app"))
        case "read": return .read(app: fields.optionalText("app"), find: fields.optionalText("find"))
        case "draw":
            guard let shape: Drawing.Shape = try fields.choice("shape") else { throw ActionError("shape is missing.") }
            return .draw(Drawing(shape: shape, region: try fields.region("region")))
        case "script": return .script(try fields.text("source"))
        case "remember":
            let fact = Memory.line(try fields.text("fact"))
            guard !fact.isEmpty else { throw ActionError("There is nothing in this fact to remember.") }
            return .remember(fact)
        case "background":
            return .background(BackgroundJob(
                app: try fields.text("app"), goal: try fields.text("goal"), label: try fields.text("label")))
        default: throw ActionError("There is no tool called \(name).")
        }
    }

    private static func click(_ fields: Fields, button: Click.Button = .left, count: Int = 1) throws(ActionError) -> Click {
        Click(button: button, count: count, at: try fields.point("coordinate"), holding: try fields.modifiers())
    }

    private static func scroll(_ fields: Fields) throws(ActionError) -> Scroll {
        guard let direction: Scroll.Direction = try fields.choice("scroll_direction") else {
            throw ActionError("scroll_direction is missing.")
        }
        return Scroll(direction: direction, amount: min(max(fields.int("scroll_amount") ?? 3, 1), 100),
                      at: try fields.point("coordinate"), holding: try fields.modifiers())
    }

    private static func typed(_ fields: Fields) throws(ActionError) -> String {
        let text = try fields.text("text")
        guard text.count <= maxTypedCharacters else { throw ActionError("That is more than \(maxTypedCharacters) characters.") }
        return text
    }

    private static func seconds(_ fields: Fields) throws(ActionError) -> Double {
        guard let value = fields.number("duration"), value >= 0 else { throw ActionError("duration is missing.") }
        return min(value, maxWait)
    }
}

extension Action {
    /// True when the screen may look different afterwards, so the model needs to see it again.
    var changesScreen: Bool {
        switch self {
        case .screenshot, .zoom, .cursorPosition, .task, .say, .draw, .remember, .read, .background: false
        default: true
        }
    }

    /// How long the screen usually needs to catch up before a picture of it is worth taking.
    // ponytail: fixed times per action; compare two small frames if apps turn out to need more or less.
    var settlingTime: Duration {
        switch self {
        case .open: .milliseconds(700)
        case .window, .click, .drag, .press, .menu, .script, .page: .milliseconds(250)
        case .key, .mouseUp, .scroll: .milliseconds(180)
        case .type, .holdKey, .move, .mouseDown: .milliseconds(90)
        default: .zero
        }
    }
}

/// Reads typed values out of a tool input and says plainly what is wrong when one does not fit.
private struct Fields {
    private let input: JSON
    init(_ input: JSON) { self.input = input }

    func optionalText(_ key: String) -> String? {
        guard let value = input[key]?.string, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    func text(_ key: String) throws(ActionError) -> String {
        guard let value = input[key]?.string, !value.isEmpty else { throw ActionError("\(key) is missing.") }
        return value
    }

    /// Without spaces around it. What is checked must be exactly what is used.
    func trimmed(_ key: String) throws(ActionError) -> String {
        let value = try text(key).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ActionError("\(key) is missing.") }
        return value
    }

    func texts(_ key: String) -> [String] { input[key]?.array?.compactMap(\.string) ?? [] }
    func int(_ key: String) -> Int? { input[key]?.int }
    func number(_ key: String) -> Double? { input[key]?.double }
    func bool(_ key: String) -> Bool { input[key]?.bool ?? false }

    func numbers(_ key: String, count: Int) throws(ActionError) -> [Double]? {
        guard let value = input[key], value != .null else { return nil }
        let numbers = value.array?.compactMap(\.double) ?? []
        guard numbers.count == count, value.array?.count == count else {
            throw ActionError("\(key) must be a list of \(count) numbers.")
        }
        return numbers
    }

    func point(_ key: String) throws(ActionError) -> CGPoint? {
        try numbers(key, count: 2).map { CGPoint(x: $0[0], y: $0[1]) }
    }

    /// Two corners, in either order.
    func region(_ key: String) throws(ActionError) -> CGRect {
        guard let value = try numbers(key, count: 4) else { throw ActionError("\(key) is missing.") }
        let rect = CGRect(x: value[0], y: value[1], width: value[2] - value[0], height: value[3] - value[1]).standardized
        guard rect.width >= 1, rect.height >= 1 else { throw ActionError("\(key) is empty.") }
        return rect
    }

    /// A corner and a size.
    func frame(_ key: String) throws(ActionError) -> CGRect? {
        guard let value = try numbers(key, count: 4) else { return nil }
        guard value[2] >= 1, value[3] >= 1 else { throw ActionError("\(key) must be x, y, width, height.") }
        return CGRect(x: value[0], y: value[1], width: value[2], height: value[3])
    }

    func choice<Choice: RawRepresentable & CaseIterable>(_ key: String) throws(ActionError) -> Choice? where Choice.RawValue == String {
        guard let raw = optionalText(key) else { return nil }
        guard let choice = Choice(rawValue: raw) else {
            throw ActionError("\(key) must be one of: \(Choice.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return choice
    }

    /// Keys to hold during a click or scroll, such as "shift" or "ctrl+shift".
    func modifiers() throws(ActionError) -> CGEventFlags {
        guard let keys = optionalText("text") else { return [] }
        return try KeyCombo.modifiers(keys.split(separator: "+").map(String.init))
    }
}
