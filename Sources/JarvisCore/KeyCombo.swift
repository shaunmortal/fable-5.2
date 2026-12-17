import CoreGraphics

/// Something the model asked for that cannot be done as written. The text goes back to the model.
public struct ActionError: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// A key press such as "Return", "cmd+shift+4" or "a".
public struct KeyCombo: Sendable, Equatable {
    public let code: CGKeyCode
    public let flags: CGEventFlags

    public init(code: CGKeyCode, flags: CGEventFlags = []) {
        self.code = code
        self.flags = flags
    }

    public init(_ text: String) throws(ActionError) {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if text == "+" || text.hasSuffix("++") { parts = parts.dropLast(2) + ["plus"] }  // "cmd++" means the plus key
        guard let key = parts.last, !key.isEmpty else { throw ActionError("There is no key in \"\(text)\".") }
        let flags = try Self.modifiers(Array(parts.dropLast()))
        if let alone = Self.modifierFlags[key.lowercased()] {
            guard let code = Self.modifierCodes[key.lowercased()] else { throw ActionError("Unknown key \"\(key)\".") }
            self.init(code: code, flags: flags.union(alone))
            return
        }
        let isCapital = flags.isEmpty && key.count == 1 && key != key.lowercased()
        let name = key.lowercased()
        if let shifted = Self.shifted[name], let code = Self.codes[shifted] {
            self.init(code: code, flags: flags.union(.maskShift))
        } else if let code = Self.codes[name] {
            self.init(code: code, flags: isCapital ? .maskShift : flags)
        } else {
            throw ActionError("Unknown key \"\(key)\".")
        }
    }

    public static func modifiers(_ names: [String]) throws(ActionError) -> CGEventFlags {
        var flags: CGEventFlags = []
        for name in names {
            guard let flag = modifierFlags[name.lowercased()] else { throw ActionError("Unknown modifier key \"\(name)\".") }
            flags.formUnion(flag)
        }
        return flags
    }

    public var isReturn: Bool { code == 36 || code == 76 }

    private static let modifierFlags: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "super": .maskCommand, "meta": .maskCommand, "win": .maskCommand,
        "ctrl": .maskControl, "control": .maskControl, "alt": .maskAlternate, "option": .maskAlternate,
        "opt": .maskAlternate, "shift": .maskShift, "fn": .maskSecondaryFn,
    ]
    private static let modifierCodes: [String: CGKeyCode] = [
        "cmd": 55, "command": 55, "super": 55, "meta": 55, "win": 55, "shift": 56, "alt": 58, "option": 58, "opt": 58,
        "ctrl": 59, "control": 59, "fn": 63,
    ]

    // ponytail: positions of a US keyboard; other layouts need a lookup through UCKeyTranslate.
    private static let characters: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "space": 49, "equal": 24, "minus": 27, "comma": 43, "period": 47, "slash": 44, "backslash": 42, "semicolon": 41,
        "apostrophe": 39, "quote": 39, "bracketleft": 33, "bracketright": 30, "grave": 50,
    ]
    private static let codes = characters.merging([
        "return": 36, "enter": 36, "kp_enter": 76, "tab": 48, "backspace": 51, "delete": 117, "forwarddelete": 117,
        "escape": 53, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "arrowleft": 123, "arrowright": 124,
        "arrowdown": 125, "arrowup": 126, "home": 115, "end": 119, "pageup": 116, "page_up": 116, "prior": 116,
        "pagedown": 121, "page_down": 121, "next": 121, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
    ]) { $1 }
    /// Characters reached by holding Shift on another key.
    private static let shifted: [String: String] = [
        "plus": "=", "+": "=", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9",
        ")": "0", "_": "-", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
        "underscore": "-", "question": "/", "exclam": "1", "at": "2",
    ]
}
