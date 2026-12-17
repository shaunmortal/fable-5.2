import CoreGraphics
import Testing
@testable import JarvisCore

@Suite struct KeyComboTests {
    @Test(arguments: [
        ("Return", 36, []), ("cmd+c", 8, CGEventFlags.maskCommand), ("ctrl+shift+Tab", 48, [.maskControl, .maskShift]),
        ("super+space", 49, .maskCommand), ("Page_Down", 121, []), ("BackSpace", 51, []), ("F5", 96, []), ("A", 0, .maskShift),
        ("cmd+A", 0, .maskCommand), ("cmd++", 24, [.maskCommand, .maskShift]), ("cmd+plus", 24, [.maskCommand, .maskShift]),
        ("+", 24, .maskShift), ("?", 44, .maskShift), ("shift", 56, .maskShift),
    ] as [(String, CGKeyCode, CGEventFlags)])
    func readsKeysTheWayTheModelWritesThem(text: String, code: CGKeyCode, flags: CGEventFlags) throws {
        #expect(try KeyCombo(text) == KeyCombo(code: code, flags: flags))
    }

    @Test(arguments: ["", "hyper+a", "nosuchkey", "cmd+"])
    func rejectsKeysThatDoNotExist(text: String) {
        #expect(throws: ActionError.self) { try KeyCombo(text) }
    }
}

@Suite struct ActionTests {
    private func action(_ name: String, _ input: JSON, toolset: String? = "computer") throws -> Action {
        try Action(ToolUse(id: "1", name: name, toolset: toolset, input: input))
    }

    @Test func readsEveryComputerAction() throws {
        #expect(try action("screenshot", [:]) == .screenshot)
        #expect(try action("zoom", ["region": [30, 40, 10, 20]]) == .zoom(CGRect(x: 10, y: 20, width: 20, height: 20)))
        #expect(try action("left_click", ["coordinate": [1, 2], "text": "shift"])
            == .click(Click(button: .left, count: 1, at: CGPoint(x: 1, y: 2), holding: .maskShift)))
        #expect(try action("triple_click", [:]) == .click(Click(button: .left, count: 3, at: nil, holding: [])))
        #expect(try action("right_click", [:]) == .click(Click(button: .right, count: 1, at: nil, holding: [])))
        #expect(try action("middle_click", [:]) == .click(Click(button: .middle, count: 1, at: nil, holding: [])))
        #expect(try action("double_click", [:]) == .click(Click(button: .left, count: 2, at: nil, holding: [])))
        #expect(try action("left_click_drag", ["start_coordinate": [1, 2], "coordinate": [3, 4]])
            == .drag(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4), holding: []))
        #expect(try action("mouse_move", ["coordinate": [1, 2]]) == .move(CGPoint(x: 1, y: 2)))
        #expect(try action("left_mouse_down", [:]) == .mouseDown)
        #expect(try action("left_mouse_up", [:]) == .mouseUp)
        #expect(try action("cursor_position", [:]) == .cursorPosition)
        #expect(try action("scroll", ["scroll_direction": "down", "scroll_amount": 900])
            == .scroll(Scroll(direction: .down, amount: 100, at: nil, holding: [])))
        #expect(try action("type", ["text": "नमस्ते"]) == .type("नमस्ते"))
        #expect(try action("key", ["text": "cmd+c", "repeat": 2]) == .key(KeyCombo("cmd+c"), times: 2))
        #expect(try action("hold_key", ["text": "a", "duration": 9999]) == .holdKey(KeyCombo("a"), seconds: 300))
        #expect(try action("wait", ["duration": 1.5]) == .wait(seconds: 1.5))
    }

    @Test func readsEveryOwnTool() throws {
        #expect(try action("task", ["label": "Open Safari"], toolset: nil) == .task("Open Safari"))
        #expect(try action("say", ["text": "[huge] 3"], toolset: nil) == .say("[huge] 3"))
        #expect(try action("open", ["target": "https://a.b", "app": "Safari", "new_window": true, "place": "top_left", "display": 2], toolset: nil)
            == .open(OpenRequest(target: "https://a.b", app: "Safari", profile: nil, newWindow: true, place: .topLeft, display: 2)))
        #expect(try action("window", ["action": "place", "app": "Notes", "frame": [1, 2, 300, 400]], toolset: nil)
            == .window(WindowRequest(verb: .place, app: "Notes", title: nil, place: nil,
                                     frame: CGRect(x: 1, y: 2, width: 300, height: 400), display: nil)))
        #expect(try action("press", ["label": "Play"], toolset: nil) == .press(label: "Play", app: nil))
        #expect(try action("menu", ["path": ["File", "Save"]], toolset: nil) == .menu(path: ["File", "Save"], app: nil))
        #expect(try action("read", ["find": "price"], toolset: nil) == .read(app: nil, find: "price"))
        #expect(try action("draw", ["shape": "box", "region": [1, 1, 5, 5]], toolset: nil)
            == .draw(Drawing(shape: .box, region: CGRect(x: 1, y: 1, width: 4, height: 4))))
        #expect(try action("script", ["source": "beep"], toolset: nil) == .script("beep"))
        #expect(try action("remember", ["fact": "likes tea"], toolset: nil) == .remember("likes tea"))
        #expect(try action("page", ["title": " Tic tac toe ", "html": "<p>x</p>"], toolset: nil) == .page(title: "Tic tac toe", html: "<p>x</p>"))
        #expect(try action("background", ["app": "Notes", "goal": "write", "label": "Notes"], toolset: nil)
            == .background(BackgroundJob(app: "Notes", goal: "write", label: "Notes")))
    }

    @Test(arguments: [
        ("left_click", ["coordinate": [1]]), ("left_click", ["coordinate": ["a", 2]]), ("left_click_drag", ["coordinate": [1, 2]]),
        ("zoom", [:]), ("zoom", ["region": [1, 1, 1, 1]]), ("scroll", ["scroll_direction": "sideways"]), ("scroll", [:]),
        ("type", [:]), ("key", ["text": "nosuchkey"]), ("wait", [:]), ("mouse_move", [:]), ("launch_rocket", [:]),
        ("left_click", ["text": "hyper"]),
    ] as [(String, JSON)])
    func rejectsComputerInputThatMakesNoSense(name: String, input: JSON) {
        #expect(throws: ActionError.self) { try action(name, input) }
    }

    @Test(arguments: [
        ("task", [:]), ("open", [:]), ("open", ["target": "x", "place": "moon"]), ("window", [:]), ("window", ["action": "explode"]),
        ("window", ["action": "place", "frame": [1, 2, 0, 0]]), ("menu", ["path": []]), ("draw", ["region": [1, 1, 2, 2]]),
        ("background", ["app": "Notes"]), ("screenshot", [:]), ("page", ["title": "Game"]), ("page", ["html": "<p>x</p>"]),
        ("page", ["title": "Game", "html": .string(String(repeating: "x", count: 400_001))]),
    ] as [(String, JSON)])
    func rejectsOwnToolInputThatMakesNoSense(name: String, input: JSON) {
        #expect(throws: ActionError.self) { try action(name, input, toolset: nil) }
    }

    @Test func whatIsCheckedIsExactlyWhatIsOpened() throws {
        #expect(try action("open", ["target": " \n/tmp/run.command "], toolset: nil) == .open(OpenRequest(target: "/tmp/run.command")))
        #expect(throws: ActionError.self) { try action("open", ["target": "  "], toolset: nil) }
        #expect(try action("remember", ["fact": " Likes <b>tea\n"], toolset: nil) == .remember("Likes btea"))
        #expect(throws: ActionError.self) { try action("remember", ["fact": " <> \n"], toolset: nil) }
    }

    /// The smallest input that a tool's own description allows.
    private func sample(for schema: JSON) throws -> JSON {
        let properties = schema["properties"]?.object ?? [:]
        return .object(try properties.mapValues { property in
            if let choice = property["enum"]?[0] { return choice }
            return switch try #require(property["type"]?.string) {
            case "string": "x"
            case "integer": 1
            case "boolean": true
            case "array": property["items"]?["type"] == "number" ? [1, 2, 30, 40] : ["x"]
            default: nil
            }
        })
    }

    @Test(arguments: [false, true])
    func everyToolOfferedToTheModelIsUnderstood(forBackground: Bool) throws {
        for tool in Toolbox.tools(forBackground: forBackground).array ?? [] where tool["name"] != nil {
            let name = try #require(tool["name"]?.string)
            let schema = try #require(tool["input_schema"])
            #expect(tool["eager_input_streaming"] == true)
            #expect(throws: Never.self, "\(name)") { try action(name, try sample(for: schema), toolset: nil) }
            let required = schema["required"]?.array ?? []
            if !required.isEmpty { #expect(throws: ActionError.self, "\(name)") { try action(name, [:], toolset: nil) } }
        }
    }
}

@Suite struct LayoutTests {
    @Test(arguments: [CGPoint(x: 1e300, y: 5), CGPoint(x: 5, y: -1e300), CGPoint(x: Double.infinity, y: 0), CGPoint(x: 0, y: Double.nan)])
    func aPointFarOutsideIsAnErrorAndNotACrash(point: CGPoint) {
        #expect(throws: ActionError.self) { try ScreenMap(display: CGRect(x: 0, y: 0, width: 1440, height: 900)).toScreen(point) }
    }

    private let area = CGRect(x: 0, y: 30, width: 1440, height: 810)

    @Test func fourQuartersCoverTheScreenWithoutOverlap() {
        let quarters = [Placement.topLeft, .topRight, .bottomLeft, .bottomRight].map { $0.frame(in: area) }
        #expect(quarters.reduce(0) { $0 + $1.width * $1.height } == area.width * area.height)
        #expect(quarters.dropFirst().reduce(quarters[0]) { $0.union($1) } == area)
        #expect(!quarters[0].intersects(quarters[3].insetBy(dx: 1, dy: 1)))
    }

    @Test func everyPlacementStaysOnItsOwnDisplay() {
        let second = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
        for placement in Placement.allCases { #expect(second.contains(placement.frame(in: second)), "\(placement)") }
    }

    @Test func screenshotPixelsAndScreenPointsConvertBothWays() throws {
        let map = ScreenMap(display: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(map.image == CGSize(width: 1280, height: 800))
        #expect(try map.toScreen(CGPoint(x: 640, y: 400)) == CGPoint(x: 720, y: 450))
        #expect(map.toImage(CGPoint(x: 720, y: 450)) == CGPoint(x: 640, y: 400))
        #expect(try map.toScreen(CGRect(x: 0, y: 0, width: 640, height: 400)) == CGRect(x: 0, y: 0, width: 720, height: 450))
    }

    @Test func aSecondDisplayKeepsItsOwnOrigin() throws {
        let map = ScreenMap(display: CGRect(x: -1920, y: 100, width: 1920, height: 1080))
        #expect(try map.toScreen(CGPoint(x: 0, y: 0)) == CGPoint(x: -1920, y: 100))
    }

    @Test func pointsOutsideTheScreenshotAreRefused() {
        let map = ScreenMap(display: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(throws: ActionError.self) { try map.toScreen(CGPoint(x: 1281, y: 10)) }
        #expect(throws: ActionError.self) { try map.toScreen(CGPoint(x: -1, y: 10)) }
    }

    @Test func smallWindowsAreNotBlownUp() {
        #expect(ScreenMap(display: CGRect(x: 5, y: 5, width: 600, height: 400)).image == CGSize(width: 600, height: 400))
    }

    @Test func zoomKeepsTheShapeOfTheRegion() {
        let map = ScreenMap(display: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(map.zoomSize(for: CGRect(x: 0, y: 0, width: 100, height: 25)) == CGSize(width: 1280, height: 320))
    }
}
