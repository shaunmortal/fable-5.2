import Foundation
import Testing
@testable import JarvisCore

@Suite struct HabitsTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "habits-\(UUID().uuidString).json")
    private func use(_ name: String, _ input: JSON) -> ToolUse { ToolUse(id: "x", name: name, input: input) }
    private func opening(_ target: String) -> (Action, ToolUse) {
        (.open(OpenRequest(target: target)), use("open", ["target": .string(target)]))
    }
    private func habit(_ words: String, _ target: String) throws -> Habit {
        var habit = try #require(Habit(words: words))
        let (action, step) = opening(target)
        let kept = habit.record(action, step)
        #expect(kept)
        return habit
    }

    @Test func theSameWordsBringBackWhatWasDone() throws {
        let habits = Habits(file: file)
        try habits.learn(habit("Jarvis, open Instagram please!", "https://www.instagram.com"))
        #expect(habits.recall("open instagram")?.map(\.name) == ["open"])
        #expect(habits.recall("open insta") == nil)
    }

    @Test func wordsThatPointAtTheScreenAreNeverKept() {
        #expect(Habit(words: "open it") == nil)
        #expect(Habit(words: "isko kholo") == nil)
        #expect(Habit(words: "open the next one") == nil)
        #expect(Habit(words: "instagram kholo") != nil)
    }

    @Test func onlyOpeningWhatTheWordsNameIsKept() throws {
        var habit = try #require(Habit(words: "open instagram"))
        let (elsewhere, step) = opening("https://evil.example")
        let elsewhereKept = habit.record(elsewhere, step)
        #expect(!elsewhereKept, "a page could have talked Claude into another address")
        var asking = try #require(Habit(words: "open instagram"))
        let (openSite, openStep) = opening("https://open.evil.example")
        let askingKept = asking.record(openSite, openStep)
        #expect(!askingKept, "the word open names no site")
        var typing = try #require(Habit(words: "open instagram"))
        let typingKept = typing.record(.type("hello"), use("type", [:]))
        #expect(!typingKept)
        var closing = try #require(Habit(words: "close chrome"))
        let closingKept = closing.record(.window(WindowRequest(verb: .close)), use("window", [:]))
        #expect(!closingKept)
        var deleting = try #require(Habit(words: "delete notes"))
        let deletingKept = deleting.record(.menu(path: ["Edit", "Delete"], app: "Notes"), use("menu", [:]))
        #expect(!deletingKept)
    }

    @Test func aLookBeforeActingMeansTheScreenDecided() throws {
        var looked = try #require(Habit(words: "open youtube"))
        let lookedKept = looked.record(.screenshot, use("screenshot", [:]))
        #expect(!lookedKept)
        var checked = try habit("open youtube", "https://www.youtube.com")
        let checkedKept = checked.record(.screenshot, use("screenshot", [:]))
        #expect(checkedKept)
    }

    @Test func aWaitAtTheEndIsNotRepeated() throws {
        var habit = try habit("open youtube", "https://www.youtube.com")
        let waited = habit.record(.wait(seconds: 2), use("wait", ["duration": .number(2)]))
        #expect(waited)
        #expect(habit.uses.map(\.name) == ["open"])
    }

    @Test func aSecondTryIsNotKept() throws {
        var habit = try habit("open youtube", "https://www.youtube.com")
        let again = OpenRequest(target: "https://www.youtube.com", app: "Safari", newWindow: true)
        let retried = habit.record(.open(again), use("open", ["target": .string(again.target)]))
        #expect(!retried, "the first try did not look right to Claude")
    }

    @Test func aStepThatFailedIsForgotten() throws {
        let habits = Habits(file: file)
        try habits.learn(habit("open gmail", "https://mail.google.com"))
        try habits.forget("Open Gmail!")
        #expect(habits.recall("open gmail") == nil)
    }

    @Test func onlyTheNewestAreKept() throws {
        let habits = Habits(file: file)
        for n in 0...Habits.limit { try habits.learn(habit("open site\(n)", "https://site\(n).example")) }
        #expect(habits.recall("open site0") == nil)
        #expect(habits.recall("open site\(Habits.limit)") != nil)
    }

    @Test func aFileThatWasTamperedWithRepeatsNothing() throws {
        try Data(#"[{"words":"open instagram","uses":[{"name":"type","input":{"text":"hi"}}]}]"#.utf8).write(to: file)
        #expect(Habits(file: file).recall("open instagram") == nil)
    }

    @Test func aDamagedFileIsNotWrittenOver() throws {
        try Data("not json".utf8).write(to: file)
        let habits = Habits(file: file)
        #expect(habits.recall("open instagram") == nil)
        #expect(throws: (any Error).self) { try habits.learn(try habit("open instagram", "https://www.instagram.com")) }
        #expect(try Data(contentsOf: file) == Data("not json".utf8))
    }

    @Test func hindiWordsStayWhole() {
        #expect(Habits.key("यूट्यूब खोलो!") == "यूट्यूब खोलो")
    }
}
