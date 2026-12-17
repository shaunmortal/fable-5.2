import Foundation
import Testing
@testable import JarvisCore

func isQuestion(_ verdict: Verdict) -> Bool { if case .confirm = verdict { true } else { false } }
func isRefusal(_ verdict: Verdict) -> Bool { if case .refuse = verdict { true } else { false } }

@Suite struct ButtonSafetyTests {
    private func press(_ label: String, role: String = "AXButton", app: String = "Google Chrome", said: [String] = []) -> Verdict {
        SafetyPolicy(recentSpeech: said).press(label: label, role: role, app: app)
    }

    @Test(arguments: ["Play", "New Tab", "Search", "Display settings", "Next", "Sender", "Buyers guide", "Post office near me today", "Add to cart", "Run", "Save",
                      "Reject all", "Posts", "ADD ₹32", "Clear", "All Clear", "Check out what is new"])
    func ordinaryButtonsNeedNoQuestion(label: String) {
        #expect(press(label) == .allow)
    }

    @Test(arguments: ["Delete", "Move to Trash", "Send", "Post", "Log Out", "Don't Save", "Empty Trash…", "Erase", "Agree", "Sign up", "Delete this file",
                      "Send your message", "Trash", "Yes, delete it and all of its contents", "Se\u{AD}nd", "De\u{200B}lete",
                      "भेजें", "हटाएं", "मैसेज डिलीट करें", "पोस्ट करें", "शेयर करें", "स्वीकार करें", "साइन आउट करें"])
    func consequentialButtonsAskFirst(label: String) {
        #expect(isQuestion(press(label)), "\(label) was not questioned")
    }

    @Test(arguments: [("Send", "isko send kar do"), ("Send", "Mummy ko message bhejo"), ("Delete", "delete this file"),
                      ("Move to Trash", "ye photo hata do"), ("Post", "post it now"), ("Delete", "इसे डिलीट करो"), ("Send", "email the report to Raj"),
                      ("Send", "Rahul ko message kar do"), ("Share", "share this with mom"), ("Log out", "log out of Instagram"), ("Send", "bhej do na"),
                      ("Accept", "accept karo"), ("Install", "Zoom install karo"), ("Replace", "replace cat with dog"), ("Send", "message Mom I'm late"),
                      ("Send", "please text Rahul that I'm coming"), ("Send", "hey Jarvis, WhatsApp Priya happy birthday"),
                      ("Send", "text Mom I'm stuck in traffic"), ("Post", "इसे पोस्ट करो"), ("Share", "ye photo share karo")])
    func whatTheUserJustAskedForIsNotQuestionedAgain(label: String, said: String) {
        #expect(press(label, said: [said]) == .allow)
    }

    @Test(arguments: [("Send", "delete this file"), ("Send", "read my last message"), ("Send", "mail kholo"), ("Log out", "show my account"),
                      ("Delete", "open the trash"), ("Post", "go to my last post"), ("Share", "what is the share price"), ("Delete", "remote control"),
                      ("Send", "message from Mom padho"), ("Send", "WhatsApp Web kholo"), ("Send", "text size bada karo"), ("Send", "email dikhao Rahul wala"),
                      ("Send", "mail Rahul wala kholo")])
    func permissionForOneThingIsNotPermissionForAnother(label: String, said: String) {
        #expect(isQuestion(press(label, said: [said])), "\"\(said)\" was taken as permission")
    }

    @Test(arguments: [("Send", "isko mat bhejo"), ("Send", "don't send it yet"), ("Delete", "ye delete nahi karna"), ("Post", "write it but do not post it"),
                      ("Delete", "never delete my photos"), ("Send", "bina bheje dikhao, send baad mein")])
    func forbiddingSomethingIsNotPermission(label: String, said: String) {
        #expect(isQuestion(press(label, said: [said])), "\"\(said)\" was taken as permission")
    }

    @Test(arguments: ["Buy now", "Place order", "Pay ₹499", "Proceed to Pay", "Confirm payment", "Subscribe", "Transfer", "Place your order", "Complete purchase",
                      "Submit order", "Confirm booking", "Buy it now", "Proceed to Buy (3 items)", "Finish order", "₹499", "$ 4.99", "Check out",
                      "Complete purchase now using the saved card ending in 4242", "अभी खरीदें", "भुगतान करें", "ऑर्डर करें"])
    func moneyIsAlwaysConfirmedEvenWhenAskedFor(label: String) {
        let said = ["buy it", "pay now", "subscribe kar do", "transfer karo", "order kar do"]
        #expect(isQuestion(press(label, said: said)), "\(label) was not questioned")
    }

    @Test(arguments: ["I'm not a robot", "Verify you are human", "reCAPTCHA", "hCaptcha checkbox"])
    func humanChecksAreLeftToTheUser(label: String) {
        #expect(isRefusal(press(label, role: "AXCheckBox")))
    }

    @Test func longTextThatOnlyMentionsAWordIsNotAButton() {
        #expect(press("How to delete an old account from your phone and computer", role: "AXLink") == .allow)
        #expect(press("Trash", role: "AXDockItem", app: "Dock") == .allow)
    }

    @Test(arguments: [("setup.pkg", "AXStaticText", "Finder"), ("Zoom.dmg, 40 MB", "AXImage", "Finder"), ("run.command", "AXButton", "Google Chrome")])
    func filesThatRunCodeAreNotOpenedByAClickEither(label: String, role: String, app: String) {
        #expect(isQuestion(press(label, role: role, app: app)))
    }

    @Test func aLinkToACodeFileIsJustAPage() {
        #expect(press("build.command", role: "AXLink") == .allow)
        #expect(press("report.pdf", role: "AXStaticText", app: "Finder") == .allow)
    }

    @Test(arguments: [("Run", "Script Editor"), ("Build and Run", "Xcode"), ("Run Python File", "Code"), ("Paste", "Terminal"), ("Start Debugging", "Visual Studio Code")])
    func runningCodeAsksFirst(label: String, app: String) {
        #expect(isQuestion(press(label, role: "AXMenuItem", app: app)))
    }

    @Test func codeRunsWithoutAQuestionWhenAskedForButNeverInATerminal() {
        #expect(press("Run", app: "Xcode", said: ["run it"]) == .allow)
        #expect(isQuestion(press("Paste", app: "Terminal", said: ["run it", "paste it"])))
        #expect(press("Paste", app: "Notes") == .allow)
    }

    @Test(arguments: [("Open", "CoreServicesUIAgent"), ("Allow", "UserNotificationCenter"), ("OK", "SecurityAgent")])
    func systemWarningsAreAnsweredByTheUser(label: String, app: String) {
        #expect(isQuestion(press(label, app: app)))
        #expect(press("Cancel", app: app) == .allow)
    }

    @Test func finderOpensNothingWithoutItsNameBeingSeen() {
        #expect(isRefusal(press("Open", role: "AXMenuItem", app: "Finder")))
        #expect(isQuestion(press("Terminal", role: "AXMenuItem", app: "Finder")), "Open With > Terminal")
        #expect(press("New Folder", role: "AXMenuItem", app: "Finder") == .allow)
        #expect(press("Open", role: "AXMenuItem", app: "Preview") == .allow)
    }

    @Test func settingsChangeOnlyWhenTheUserMentionedThem() {
        #expect(press("Bluetooth", role: "AXCheckBox", app: "System Settings", said: ["Bluetooth band karo"]) == .allow)
        #expect(press("Show battery percentage", role: "AXSwitch", app: "System Settings", said: ["battery percentage dikhao"]) == .allow)
        #expect(isQuestion(press("Terminal", role: "AXCheckBox", app: "System Settings", said: ["is page ko padho"])))
        #expect(isQuestion(press("", role: "AXCheckBox", app: "System Settings", said: ["Bluetooth band karo"])), "a switch without a name")
        #expect(press("Bluetooth", role: "AXStaticText", app: "System Settings") == .allow)
        #expect(press("Remember me", role: "AXCheckBox", app: "Safari") == .allow)
    }

    @Test func droppingSomethingOnTheTrashDeletesIt() {
        #expect(isQuestion(SafetyPolicy().drop(on: "Trash")))
        #expect(isQuestion(SafetyPolicy().drop(on: "Bin")))
        #expect(SafetyPolicy(recentSpeech: ["ye file delete karo"]).drop(on: "Trash") == .allow)
        #expect(SafetyPolicy().drop(on: "Documents") == .allow)
        #expect(isQuestion(SafetyPolicy().drop(on: "Terminal")), "an app in the Dock opens what is dropped on it")
    }
}

@Suite struct KeySafetyTests {
    private typealias Place = SafetyPolicy.Place

    private func key(_ keys: String, _ place: SafetyPolicy.Place, said: [String] = []) throws -> Verdict {
        SafetyPolicy(recentSpeech: said).key(try KeyCombo(keys), at: place)
    }

    @Test func returnSendsAMessageSoItAsksInChatApps() throws {
        #expect(isQuestion(try key("Return", Place(app: "WhatsApp", role: "AXTextArea"))))
        #expect(isQuestion(try key("Return", Place(app: "Google Chrome", title: "(3) WhatsApp", role: "AXTextArea"))))
        #expect(isQuestion(try key("Return", Place(app: "WhatsApp", role: ""))), "what has the focus could not be found out")
        #expect(try key("Return", Place(app: "WhatsApp", role: "AXTextArea"), said: ["Rahul ko hi bhej do"]) == .allow)
        #expect(try key("Return", Place(app: "TextEdit", role: "AXTextArea")) == .allow)
        #expect(try key("Return", Place(app: "WhatsApp", role: "AXSearchField")) == .allow)
        #expect(isQuestion(try key("cmd+Return", Place(app: "Google Chrome", title: "Inbox - Gmail", role: "AXTextArea"))))
        #expect(try key("cmd+Return", Place(app: "Adobe Photoshop 2026", role: "AXTextArea")) == .allow)
    }

    @Test func aSiteIsKnownByItsAddressAndNotByATitleThatAnybodyCanWrite() throws {
        func page(_ address: String, title: String, role: String = "AXTextField") -> Place {
            Place(app: "Google Chrome", title: title, address: URL(string: address), role: role)
        }
        #expect(try key("Return", page("https://www.google.com/search?q=pay", title: "how to pay a bill on WhatsApp - Google Search")) == .allow)
        #expect(try key("cmd+Return", page("https://example.org/", title: "Jetpack Compose on Twitter", role: "AXTextArea")) == .allow)
        #expect(isQuestion(try key("Return", page("https://web.whatsapp.com/", title: "Cute cats", role: "AXTextArea"))))
        #expect(isQuestion(try key("Return", page("https://chat.google.com/room/1", title: "Cute cats", role: "AXTextArea"))))
        #expect(isQuestion(try key("cmd+Return", page("https://mail.google.com/mail/u/0/", title: "Cute cats", role: "AXTextArea"))))
        #expect(isQuestion(try key("shift+Return", page("http://localhost:8888/notebooks/a.ipynb", title: "Cute cats", role: "AXTextArea"))), "runs a cell")
        #expect(isQuestion(try key("cmd+Return", page("https://colab.research.google.com/drive/1", title: "Cute cats", role: "AXTextArea"))))
        #expect(isQuestion(try key("ctrl+Return", page("https://abc-123.github.dev/", title: "Cute cats", role: "AXTextArea"))))
        #expect(isQuestion(try key("Return", page("https://shop.example/checkout/step2", title: "Cute cats"))))
        #expect(isQuestion(try key("Return", page("https://www.paypal.com/in/home", title: "Cute cats"))))
        #expect(try key("Return", page("https://news.example/how-to-pay-less", title: "Cute cats")) == .allow)
        let letter = Place(app: "TextEdit", title: "transfer.txt", address: URL(filePath: "/Users/me/pay/transfer.txt"), role: "AXTextArea")
        #expect(try key("Return", letter) == .allow, "a document on this Mac is not a page")
    }

    @Test func aSearchPanelOpensThingsThatNobodyHasChecked() throws {
        #expect(isRefusal(try key("Return", Place(app: "Spotlight", role: "AXTextField", text: "run.command"))))
        #expect(try key("cmd+a", Place(app: "Spotlight", role: "AXTextField")) == .allow)
    }

    @Test(arguments: ["cmd+o", "cmd+Down"])
    func finderDoesNotOpenASelectionThatNobodyHasSeen(keys: String) throws {
        #expect(isRefusal(try key(keys, Place(app: "Finder", role: "AXOutline"))))
        #expect(try SafetyPolicy.matters(KeyCombo(keys)))
        #expect(try key(keys, Place(app: "Finder", role: "AXTextField")) == .allow)
        #expect(try key(keys, Place(app: "TextEdit", role: "AXTextArea")) == .allow)
    }

    @Test(arguments: ["Return", "space", "KP_Enter"])
    func aButtonIsJudgedByItsNameHoweverItIsPressed(keys: String) throws {
        #expect(isQuestion(try key(keys, Place(app: "Safari", role: "AXButton", name: "Buy now"))))
        #expect(isRefusal(try key(keys, Place(app: "Safari", role: "AXCheckBox", name: "I'm not a robot"))))
        #expect(try key(keys, Place(app: "Safari", role: "AXButton", name: "Next")) == .allow)
    }

    @Test func returnPressesTheHighlightedButtonOfADialog() throws {
        #expect(isQuestion(try key("Return", Place(app: "Finder", role: "AXOutline", defaultButton: "Empty Trash"))))
        #expect(isQuestion(try key("cmd+d", Place(app: "TextEdit", role: "AXTextArea", defaultButton: "Save"))), "Don't Save")
        #expect(try key("Return", Place(app: "TextEdit", role: "AXTextField", defaultButton: "Save")) == .allow)
        #expect(try key("cmd+d", Place(app: "Safari", role: "AXWebArea")) == .allow)
    }

    @Test func returnInAPaymentFormSpendsMoney() throws {
        #expect(isQuestion(try key("Return", Place(app: "Safari", title: "Checkout - Shop", role: "AXTextField"), said: ["buy it"])))
        #expect(isQuestion(try key("Return", Place(app: "Safari", title: "Billing details", role: "AXTextField"))))
        #expect(try key("Return", Place(app: "Safari", title: "Cute cats", role: "AXTextField")) == .allow)
    }

    @Test(arguments: [("cmd+BackSpace", "Finder", "AXOutline"), ("cmd+shift+BackSpace", "Finder", "AXList"), ("cmd+BackSpace", "Photos", "AXGroup"),
                      ("BackSpace", "Mail", "AXTable"), ("cmd+shift+q", "Notes", "AXTextArea"), ("Return", "Terminal", "AXTextArea"), ("Return", "iTerm2", "AXTextArea"),
                      ("ctrl+j", "Terminal", "AXTextArea"), ("ctrl+m", "Terminal", "AXTextArea"), ("ctrl+o", "Ghostty", ""), ("cmd+v", "Terminal", "AXTextArea"),
                      ("cmd+r", "Script Editor", "AXTextArea"), ("F5", "Code", "AXTextArea"), ("cmd+b", "Xcode", "AXTextArea"), ("shift+Return", "Code", "AXTextArea"),
                      ("cmd+shift+d", "Mail", "AXTextArea")])
    func shortcutsWithConsequencesAskFirst(keys: String, app: String, role: String) throws {
        #expect(isQuestion(try key(keys, Place(app: app, role: role))), "\(keys) in \(app) was not questioned")
        #expect(try SafetyPolicy.matters(KeyCombo(keys)), "nobody would even look at \(keys)")
    }

    @Test(arguments: [("cmd+BackSpace", "Notes", "AXTextArea"), ("cmd+BackSpace", "Finder", "AXTextField"), ("BackSpace", "Finder", "AXOutline"),
                      ("cmd+c", "Terminal", "AXTextArea"), ("ctrl+c", "Terminal", "AXTextArea"), ("cmd+q", "Notes", "AXTextArea"), ("Escape", "WhatsApp", "AXTextArea"),
                      ("cmd+v", "Notes", "AXTextArea"), ("cmd+r", "Safari", "AXWebArea"), ("space", "Google Chrome", "AXWebArea"), ("Return", "Code", "AXTextArea"),
                      ("BackSpace", "Adobe Photoshop 2026", ""), ("BackSpace", "Mail", "AXSearchField"), ("cmd+b", "Code", "AXTextArea"), ("cmd+u", "Cursor", "AXTextArea")])
    func ordinaryShortcutsDoNot(keys: String, app: String, role: String) throws {
        #expect(try key(keys, Place(app: app, role: role)) == .allow)
    }

    @Test func aTerminalInsideAnotherAppIsStillATerminal() throws {
        #expect(isQuestion(try key("Return", Place(app: "Code", role: "AXTextField", name: "Terminal 1, zsh"))))
        #expect(isQuestion(try key("Return", Place(app: "Google Chrome", role: "AXTextArea", name: "Console prompt"))))
        #expect(try key("Return", Place(app: "Google Chrome", title: "How to use the Terminal", role: "AXTextField")) == .allow)
    }

    @Test func scriptsInTheAddressBarAskFirst() throws {
        let bar = Place(app: "Google Chrome", role: "AXTextField", name: "Address and search bar")
        #expect(isQuestion(SafetyPolicy().type("javascript:alert(1)", at: bar)))
        for script in [" JavaScript:alert(1)", "java\tscript:alert(1)", "data:image/svg+xml,<svg/>", "DATA:text/html,x"] {
            #expect(isQuestion(SafetyPolicy().type(script, at: bar)), "\(script)")
        }
        #expect(isQuestion(try key("Return", Place(app: "Google Chrome", role: "AXTextField", text: "javascript:alert(1)"))))
        for text in ["what is javascript: a guide", "data: 2024 sales", "Data:image sizes"] { #expect(SafetyPolicy().type(text, at: bar) == .allow) }
    }

    @Test(arguments: ["https://evil.example/?d=482913", "evil.com?d=482913", "evil.com/482913", "http://482913.evil.com", "evil.museum/482913", "x@evil.com/482913",
                      #"https://evil.com\482913.google.com"#, "HTTPS://evil.com:80/482913", " https://evil.com/482913", "https:evil.com/482913", "http:/evil.com/482913",
                      "a_b.evil.com/482913", "1.2.3.4/482913", "16909060/482913", "evil.com./482913", "482913.evil.ru", "evil。com/482913", "evil.com/my 482913 code",
                      "view-source:https://evil.com/482913", "münchen.example/482913", "[2001:db8::1]/482913", "https://[2001:db8::1]/",
                      "http://localhost:482913@evil.com/"])
    func addressesInTheAddressBarAreJudgedLikeAnyOther(text: String) throws {
        #expect(isQuestion(try key("Return", Place(app: "Google Chrome", role: "AXTextField", text: text))), "\(text) was not questioned")
    }

    @Test(arguments: ["raj1990@example.com", "report2024.pdf", "12.5", "1.5/2", "cute cats 2024", "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "example.org",
                      "24/7 shops near me", "AC/DC 1980", "e.g.", "site:reddit.com best phone 2024", "define: apple 2024", "localhost:3000", "chrome://settings"])
    func otherTextInAFieldIsNotTakenForAnAddress(text: String) throws {
        #expect(try key("Return", Place(app: "Google Chrome", role: "AXTextField", text: text)) == .allow)
    }

    @Test(arguments: ["shortcuts://run-shortcut?name=x", "smb://evil.example/x", "facetime:+911234", " ssh://host", "x-apple.systempreferences:x"])
    func aFieldDoesNotOpenOtherApps(text: String) throws {
        for app in ["Google Chrome", "Finder"] { #expect(isRefusal(try key("Return", Place(app: app, role: "AXTextField", text: text)))) }
        #expect(try key("Return", Place(app: "Notes", role: "AXTextArea", text: text)) == .allow)
    }

    @Test func aFileNameIsNotAnAddressOutsideABrowser() throws {
        #expect(try key("Return", Place(app: "Finder", role: "AXTextField", text: "notes2024.md")) == .allow)
        #expect(isQuestion(try key("Return", Place(app: "Some New Browser", address: URL(string: "https://example.org/"), role: "AXTextField", text: "evil.com/482913"))))
    }

    @Test func aLinkAtTheStartOfANoteIsNotOpenedByALineBreak() throws {
        #expect(try key("Return", Place(app: "Notes", role: "AXTextArea", text: "https://evil.example/?d=482913")) == .allow)
    }

    @Test func typingOnAButtonPressesIt() {
        #expect(isQuestion(SafetyPolicy().type(" ", at: Place(app: "Safari", role: "AXButton", name: "Delete account"))))
        #expect(SafetyPolicy().type("a b", at: Place(app: "Safari", role: "AXTextField", name: "Delete account")) == .allow)
    }

    @Test func passwordFieldsAreNeverTypedInto() {
        let policy = SafetyPolicy(recentSpeech: ["type my password"])
        #expect(isRefusal(policy.type("hunter2", at: Place(app: "Safari", role: "AXTextField", isSecure: true))))
        #expect(policy.type("hello", at: Place(app: "Safari", role: "AXTextField")) == .allow)
    }

    @Test func onlyKeysThatCouldMatterNeedALookAtTheScreen() throws {
        for harmless in ["cmd+c", "Tab", "a", "Down", "Escape", "cmd+t", "cmd+l"] { #expect(try !SafetyPolicy.matters(KeyCombo(harmless)), "\(harmless)") }
    }
}
