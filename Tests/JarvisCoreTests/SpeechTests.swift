import Testing
@testable import JarvisCore

@Suite struct EndpointerTests {
    private static let frame = 0.02

    /// Feeds steady levels and returns when each event came, in seconds.
    private func run(_ endpointer: inout Endpointer, _ sections: [(level: Double, seconds: Double)]) -> [(Endpointer.Event, Double)] {
        var time = 0.0
        var events: [(Endpointer.Event, Double)] = []
        for section in sections {
            for _ in 0..<Int((section.seconds / Self.frame).rounded()) {
                time += Self.frame
                if let event = endpointer.hear(level: section.level, for: Self.frame) { events.append((event, time)) }
            }
        }
        return events
    }

    @Test func noticesSpeechAndItsEndQuickly() throws {
        var endpointer = Endpointer()
        let events = run(&endpointer, [(-60, 1), (-25, 1), (-60, 1)])
        #expect(events.map(\.0) == [.began, .ended])
        #expect(events[0].1 < 1.1)
        #expect(events[1].1 > 2.15 && events[1].1 < 2.35)
    }

    @Test func aShortClickIsNotSpeech() {
        var endpointer = Endpointer()
        #expect(run(&endpointer, [(-60, 1), (-20, 0.04), (-60, 1)]).isEmpty)
    }

    @Test func aBreathBetweenWordsDoesNotEndTheSentence() {
        var endpointer = Endpointer()
        let events = run(&endpointer, [(-60, 1), (-25, 0.5), (-60, 0.14), (-25, 0.5), (-60, 1)])
        #expect(events.map(\.0) == [.began, .ended])
    }

    @Test func learnsToIgnoreASteadyFan() {
        var endpointer = Endpointer()
        let events = run(&endpointer, [(-38, 20), (-18, 1), (-38, 1)])
        #expect(events.suffix(2).map(\.0) == [.began, .ended])
        #expect(events.last!.1 < 21.5)
    }
}

@Suite struct SpokenWordsTests {
    @Test(arguments: ["wait", "Wait, wait.", "ruko", "Ruk jao", "stop", "no, not that one", "nahi nahi", "bas", "रुको", "hold on a second"])
    func someWordsStopTheWorkAtOnce(said: String) {
        #expect(SpokenWords.interrupts(said))
    }

    @Test(arguments: ["open the bus stop page", "now scroll", "notes kholo", "basket mein dalo", "waiter ko bulao", ""])
    func ordinarySentencesDoNotStopIt(said: String) {
        #expect(!SpokenWords.interrupts(said))
    }

    @Test func aPlainStopNeedsNoAnswer() {
        #expect(SpokenWords.isOnlyStop("Wait, wait."))
        #expect(SpokenWords.isOnlyStop("ruko ruko"))
        #expect(!SpokenWords.isOnlyStop("no, the other window"))
    }

    @Test(arguments: ["open Chrome and", "Chrome kholo aur", "go to the", "weather dikhao,", "ye wala hata ke"])
    func anUnfinishedSentenceIsGivenMoreTime(said: String) {
        #expect(SpokenWords.isUnfinished(said))
    }

    @Test(arguments: ["open Chrome", "Chrome kholo", "show me the weather."])
    func aFinishedSentenceIsNot(said: String) {
        #expect(!SpokenWords.isUnfinished(said))
    }

    @Test(arguments: ["no", "nahi mat karo", "ruko", "don't", "cancel", "no yes wait", "stop"])
    func aSpokenNoAnswersAQuestion(said: String) {
        #expect(SpokenWords.declines(said))
    }

    @Test(arguments: ["yes", "haan kar do", "what is this", "go ahead"])
    func anythingElseDoesNot(said: String) {
        #expect(!SpokenWords.declines(said))
    }

    @Test func noisesAreNotRequests() {
        #expect(SpokenWords.isNoise("Hmm."))
        #expect(SpokenWords.isNoise("uh um"))
        #expect(SpokenWords.isNoise(" … "))
        #expect(!SpokenWords.isNoise("haan"))
        #expect(!SpokenWords.isNoise("undo"))
    }
}

@Suite struct QuickCommandTests {
    private let apps = ["Safari", "Google Chrome", "Notes", "Visual Studio Code", "Music"]
    private func parse(_ text: String) -> QuickCommand? { QuickCommand(text, apps: apps) }

    @Test(arguments: [
        ("Open Safari.", .open("Safari")), ("Chrome kholo", .open("Google Chrome")), ("please open notes", .open("Notes")),
        ("VS Code khol do", .open("Visual Studio Code")), ("Safari open karo", .open("Safari")), ("launch Chrome", .open("Google Chrome")),
        ("Jarvis open the Notes app", .open("Notes")), ("Open Safari. Open Safari.", .open("Safari")),
        ("minimize", .window(.minimize)), ("Minimise this window", .window(.minimize)), ("isko minimize kar do", .window(.minimize)),
        ("left half", .place(.left)), ("on the left hand side", .place(.left)), ("right hand", .place(.right)), ("move it to the right", .place(.right)), ("right side mein karo", .place(.right)),
        ("make it full screen", .window(.fullscreen)), ("maximize it", .place(.maximize)),
        ("scroll down", .scroll(.down, times: 1)), ("Up. Up. Up.", .scroll(.up, times: 3)), ("thoda neeche karo", .scroll(.down, times: 1)),
        ("undo", .undo), ("undo karo", .undo), ("stop listening", .sleep), ("Jarvis band karo", .sleep),
        ("Chrome kholo na", .open("Google Chrome")),
        ("new tab kholo", .key("cmd+t")), ("go back", .key("cmd+[")), ("refresh karo", .key("cmd+r")),
        ("volume up", .media(.louder, times: 1)), ("awaaz kam karo", .media(.quieter, times: 1)), ("mute", .media(.mute, times: 1)),
        ("pause the video", .media(.playPause, times: 1)), ("video pause karo", .media(.playPause, times: 1)),
    ] as [(String, QuickCommand)])
    func simpleCommandsRunWithoutTheNetwork(said: String, expected: QuickCommand) {
        #expect(parse(said) == expected)
    }

    @Test(arguments: [
        ("Open YouTube", "https://www.youtube.com/"), ("open you tube", "https://www.youtube.com/"),
        ("YouTube kholo", "https://www.youtube.com/"), ("YouTube Kalo", "https://www.youtube.com/"), ("bhai YouTube khol do jaldi", "https://www.youtube.com/"),
        ("यूट्यूब खोलो", "https://www.youtube.com/"), ("go to youtube.com", "https://www.youtube.com/"),
        ("open Gmail", "https://mail.google.com/"), ("WhatsApp kholo", "https://web.whatsapp.com/"),
        ("open example.org", "https://example.org/"), ("Open Google Maps", "https://www.google.com/maps"),
        ("search YouTube for lofi music", "https://www.youtube.com/results?search_query=lofi%20music"),
        ("YouTube pe Arijit Singh search karo", "https://www.youtube.com/results?search_query=arijit%20singh"),
        ("search for Bangalore weather on Google", "https://www.google.com/search?q=bangalore%20weather"),
        ("Google par cats & dogs search karo", "https://www.google.com/search?q=cats%20%26%20dogs"),
    ])
    func sitesAndSearchesOpenWithoutTheNetwork(said: String, address: String) {
        #expect(parse(said) == .visit(address))
    }

    @Test(arguments: ["play Kesariya on YouTube", "YouTube pe Kesariya chalao", "YouTube par Kesariya laga do"])
    func playingSomethingOpensTheResultsAndLeavesTheChoiceToClaude(said: String) {
        #expect(parse(said) == .play("kesariya", "https://www.youtube.com/results?search_query=kesariya"))
        #expect(parse(said)?.finishesRequest == false)
        #expect(parse("open YouTube")?.finishesRequest == true)
    }

    /// Word for word what the recogniser wrote when Indian voices said "undo", "wapas karo", "awaaz badhao" and the like.
    @Test(arguments: [
        ("Undo that", QuickCommand.undo), ("Andu", .putBack), ("Andu karo", .putBack), ("Ando karo", .putBack),
        ("Vapas karo", .putBack), ("Vapas kar Do", .putBack), ("Vapas lao", .putBack), ("wapas kar do", .putBack),
        ("Pehle Jaisa karo", .putBack), ("Pele Jaisa karo", .putBack), ("Play Jaisa karo", .putBack),
        ("Chota karo", .window(.minimize)), ("Chhota karo", .window(.minimize)), ("Kisco left me karo", .place(.left)),
        ("Ne scroll karo", .scroll(.down, times: 1)), ("Neeche scroll karo", .scroll(.down, times: 1)), ("scroll karo", .scroll(.down, times: 1)),
        ("Vapas jao", .key("cmd+[")), ("wapas jao", .key("cmd+[")),
        ("Awaz badhao", .media(.louder, times: 1)), ("Was badhao", .media(.louder, times: 1)),
        ("Awaz Kam karo", .media(.quieter, times: 1)), ("Va Kam karo", .media(.quieter, times: 1)),
    ])
    func whatTheRecogniserMakesOfHinglishIsUnderstood(written: String, command: QuickCommand) {
        #expect(parse(written) == command)
    }

    /// They may come from "undo", "new tab", "upar" and "tab band karo", but people say them for other reasons, too, and water taps are closed as well.
    @Test(arguments: ["Under", "Anup karo", "Newton", "New time", "Super", "Cooper", "Close time", "Tap Band karo", "Paise wapas karo", "Kal wapas lao", "wapas do", "wapas de do", "kaam karo", "Video kam karo",
                      "wapas", "scroll"])  // more may follow: "wapas ... jao", "scroll ... upar"
    func wordsWithAMeaningOfTheirOwnAreLeftAlone(written: String) {
        #expect(parse(written) == nil)
    }

    @Test(arguments: [("left half", true), ("minimize", true), ("full screen", true), ("undo", false), ("wapas karo", false), ("open YouTube", false), ("scroll down", false)])
    func commandsAboutWindowsAreKnown(said: String, arranges: Bool) {
        #expect(parse(said)?.arranges == arranges)
    }

    @Test func anInstalledAppWinsOverTheWebsite() {
        #expect(QuickCommand("open WhatsApp", apps: ["WhatsApp"]) == .open("WhatsApp"))
        #expect(QuickCommand("WhatsApp kholo", apps: ["\u{200E}WhatsApp"]) == .open("\u{200E}WhatsApp"))
    }

    @Test func aSiteAskedForByItsNameWinsOverAnAppThatOnlySoundsSimilar() {
        #expect(QuickCommand("open YouTube", apps: ["YouTube Music"]) == .visit("https://www.youtube.com/"))
        #expect(QuickCommand("open YouTube Music", apps: ["YouTube Music"]) == .open("YouTube Music"))
        #expect(QuickCommand("open Google", apps: ["Google Chrome"]) == .visit("https://www.google.com/"))
    }

    @Test func anAmbiguousNameIsLeftToClaude() {
        #expect(QuickCommand("open Studio", apps: ["Android Studio", "Visual Studio"]) == nil)
    }

    @Test(arguments: [
        "open Chrome and search for weather", "open the door", "Photoshop kholo", "scroll down to the comments", "left",
        "what's up", "undo the last three edits", "minimize Chrome and open Notes", "open safari settings", "",
        "open YouTube and play Kesariya", "YouTube", "don't open YouTube", "YouTube mat kholo", "pause", "search for shoes",
        "open the second result", "javascript:alert(1) kholo", "open report.pdf", "move the window down", "move it up", "WhatsApp call", "Mummy ko WhatsApp call",
    ])
    func anythingElseGoesToClaude(said: String) {
        #expect(parse(said) == nil)
    }

    @Test func decidingTakesNoNoticeableTime() {
        let clock = ContinuousClock()
        let many = (0..<400).map { "Some Application \($0)" }
        let spent = clock.measure { for _ in 0..<100 { _ = QuickCommand("YouTube pe Arijit Singh search karo", apps: many) } }
        #expect(spent < .milliseconds(500), "100 decisions took \(spent)")
    }
}
