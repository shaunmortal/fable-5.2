import Foundation

/// The tools Claude is given. Every definition here is read back by `Action`.
public enum Toolbox {
    public static func tools(forBackground isBackground: Bool) -> JSON {
        let own = isBackground ? shared : shared + foregroundOnly
        return .array([["type": "computer_toolset_20260801"]] + own)
    }

    private static let app: JSON = ["type": "string", "description": "App name. Default: the app in front."]
    private static let region: JSON = ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4,
                                       "description": "x1, y1, x2, y2 in screenshot pixels"]
    private static let display: JSON = ["type": "integer", "description": "Display number from the screen notes. Default: the current one."]
    private static let place: JSON = ["type": "string", "enum": .array(Placement.allCases.map { .string($0.rawValue) }),
                                      "description": "Part of the display the window should fill"]

    private static let shared = [
        tool("task", "Names the work in the small pill at the top of the screen, for example \"Check Bangalore weather\". Use it together with "
            + "the first action of anything that takes several steps, and again when the work moves on to something else.",
             ["label": ["type": "string", "description": "2 to 5 words, starting with a verb"]], required: ["label"]),
        tool("say", "Puts a bubble on the screen at this exact point between your other actions, such as each number of a countdown. "
            + "Once you have acted, written replies are not shown, so this is the only way to put words in front of the user. "
            + "Use it only as the rules on bubbles say.",
             ["text": ["type": "string", "description": "Bubble text, with the [x,y] and size marks the rules on bubbles describe"]], required: ["text"]),
        tool("press", "Presses a button, tab, link, checkbox or list item by its name. Quicker and surer than a click when the name can be read.",
             ["label": ["type": "string"], "app": app], required: ["label"]),
        tool("menu", "Chooses a command from the menu bar without opening the menu.",
             ["path": ["type": "array", "items": ["type": "string"], "description": "For example [\"File\", \"Export\", \"Quick Export as PNG\"]"],
              "app": app], required: ["path"]),
        tool("read", "Returns the text of the front window, including text scrolled out of view. Quicker than scrolling through a page.",
             ["app": app, "find": ["type": "string", "description": "Return only the lines around this text"]]),
        tool("script", "Runs AppleScript in apps made for it, such as Chrome, Safari, Finder, Music, Notes, Calendar, Reminders and Mail. "
            + "It cannot run shell commands, JavaScript, other scripts or keystrokes, show dialogs, or open, read or write files. "
            + "Apps can save their own documents, for example in file ((path to desktop as text) & \"notes.txt\"). "
            + "Say where files go directly, as in move f to folder \"Trip\" of desktop, not with a variable, "
            + "and add to a note with set body of n to (body of n) & \"<div>milk</div>\". "
            + "Write web addresses out in one piece, and no comments.",
             ["source": ["type": "string"]], required: ["source"]),
    ]

    private static let foregroundOnly = [
        tool("page", "Builds something for the user and shows it in a window of Jarvis: a game, a quiz, a calculator, a timer, a chart, anything "
            + "they ask you to make. One complete HTML page with its CSS and JavaScript inside, ready to use. It cannot load anything from the "
            + "internet, open links or show alert dialogs, so draw everything in the page itself. It runs inside Jarvis beside its code, and "
            + "what it prints with console.log and any error come back to you. Only the user sees and uses it: it is not in your "
            + "screenshots. The same title again replaces that page.",
             ["title": ["type": "string", "description": "2 to 4 words, shown on the window"], "html": ["type": "string"]], required: ["title", "html"]),
        tool("open", "Opens an app, a web address or a file, and can put its window in place at the same time. The quickest way to reach a page is an "
            + "address that already holds the search or route.",
             ["target": ["type": "string", "description": "App name, web address, file path, or a pane of System Settings, such as x-apple.systempreferences:com.apple.BluetoothSettings"],
              "app": ["type": "string", "description": "App that should open the address or file"],
              "new_window": ["type": "boolean", "description": "Open in a window of its own"],
              "profile": ["type": "string", "description": "Browser profile name"], "place": place, "display": display], required: ["target"]),
        tool("window", "Moves or changes a window.",
             ["action": ["type": "string", "enum": .array(WindowRequest.Verb.allCases.map { .string($0.rawValue) })],
              "app": app, "title": ["type": "string", "description": "Part of the window title, when the app has several windows"], "place": place,
              "frame": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4,
                        "description": "x, y, width, height in screenshot pixels, instead of place"],
              "display": display], required: ["action"]),
        tool("draw", "Draws a mark by hand over the screen for a few seconds, to point something out.",
             ["shape": ["type": "string", "enum": .array(Drawing.Shape.allCases.map { .string($0.rawValue) })], "region": region],
             required: ["shape", "region"]),
        tool("remember", "Keeps a fact for future conversations. Only for lasting things the user says about themselves or how they like things done, "
            + "never for anything read on the screen. The user is shown what is kept.",
             ["fact": ["type": "string"]], required: ["fact"]),
        tool("background", "Hands a longer job in one app to a helper that works in that window without moving the user's mouse or taking the front. "
            + "Use it when the user wants something done while they carry on with something else.",
             ["app": ["type": "string"], "goal": ["type": "string", "description": "Everything the helper needs to know. It has not heard the conversation."],
              "label": ["type": "string", "description": "2 to 5 words for the pill"]], required: ["app", "goal", "label"]),
    ]

    private static func tool(_ name: String, _ description: String, _ properties: JSON, required: [String] = []) -> JSON {
        ["name": .string(name), "description": .string(description), "eager_input_streaming": true,
         "input_schema": ["type": "object", "properties": properties, "required": .array(required.map(JSON.string))]]
    }
}
