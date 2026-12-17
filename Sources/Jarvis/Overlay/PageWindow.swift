import AppKit
import WebKit

/// Something Claude made for the user, such as a game, a quiz or a calculator, laid out like a code editor: the code on the left, the
/// running page on the right and what it prints below. The page cannot reach the internet, go to another page or open a file, so
/// nothing it holds can be sent anywhere. Only the user sees it and uses it; Claude reads what it printed.
final class PageWindow: NSWindow, WKNavigationDelegate, WKScriptMessageHandler {
    private static let size = CGSize(width: 1280, height: 780)
    /// Every address with "//" after its scheme: the web, files, sockets. Left: about:blank, data: and blob:, which stay in the page.
    private static let offline = #"[{"trigger": {"url-filter": "^[a-z][a-z0-9+.-]*://"}, "action": {"type": "block"}}]"#
    /// Where the page says it comes from. Without an address of its own a page sees only "Script error." for its errors. The domain
    /// .invalid never exists, and the rule above blocks it anyway.
    private static let home = URL(string: "https://page.jarvis.invalid/")
    /// A call between browsers looks up the server it names, and the name can carry what the page holds.
    // ponytail: a new about:blank frame may still have these; block frames too if pages ever hold anything worth taking.
    private static let noCalls = WKUserScript(
        source: "for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel']) { delete window[name]; window[name] = undefined }",
        injectionTime: .atDocumentStart, forMainFrameOnly: false)
    /// Passes what the page prints, and its errors, to the console below it.
    private static let printing = WKUserScript(source: """
        (() => {
          const send = (kind, parts) => window.webkit.messageHandlers.console.postMessage(kind + ': ' + parts.map(String).join(' '))
          for (const kind of ['log', 'info', 'warn', 'error']) {
            const own = console[kind].bind(console)
            console[kind] = (...parts) => { send(kind, parts); own(...parts) }
          }
          addEventListener('error', event => send('error', [event.message + ' (line ' + event.lineno + ')']))
          addEventListener('unhandledrejection', event => send('error', [event.reason]))
        })()
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    /// How long the page runs before Claude hears what it printed.
    private static let firstRun: Duration = .seconds(1), longestLoad: Duration = .seconds(5)
    private static let longestLine = 500, mostLines = 200, longestOutput = 4_000
    private static var rules: WKContentRuleList?
    private static var pages: [String: PageWindow] = [:]

    private let web: WKWebView
    private let code = PageWindow.textArea(size: 12)
    private let console = PageWindow.textArea(size: 11)
    private var printed: [String] = []

    /// Returns what the page printed while it started. Nil when the rules that keep it offline cannot be made: it is then not shown.
    static func show(title: String, html: String) async -> String? {
        guard let rules = await offlineRules() else { return nil }
        let window = pages[title] ?? PageWindow(title: title, rules: rules)
        pages[title] = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return await window.run(html)
    }

    private static func offlineRules() async -> WKContentRuleList? {
        if let rules { return rules }
        rules = try? await WKContentRuleListStore.default()?.compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: offline)
        return rules
    }

    private static func textArea(size: CGFloat) -> NSScrollView {
        let area = NSTextView.scrollableTextView()
        guard let text = area.documentView as? NSTextView else { return area }
        text.isEditable = false
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: size, weight: .regular)
        text.textColor = NSColor(white: 0.85, alpha: 1)
        text.backgroundColor = NSColor(white: 0.12, alpha: 1)
        text.textContainerInset = CGSize(width: 8, height: 8)
        return area
    }

    private init(title: String, rules: WKContentRuleList) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(rules)
        configuration.userContentController.addUserScript(Self.noCalls)
        configuration.userContentController.addUserScript(Self.printing)
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        sharingType = Preferences.sharing
        configuration.userContentController.add(self, name: "console")
        web.navigationDelegate = self
        let running = NSSplitView(), whole = NSSplitView()
        running.dividerStyle = .thin
        running.addArrangedSubview(web)
        running.addArrangedSubview(console)
        whole.isVertical = true
        whole.dividerStyle = .thin
        whole.addArrangedSubview(code)
        whole.addArrangedSubview(running)
        contentView = whole
        whole.adjustSubviews()
        whole.setPosition(Self.size.width * 0.38, ofDividerAt: 0)
        running.setPosition(Self.size.height * 0.78, ofDividerAt: 0)
        center()
    }

    private func run(_ html: String) async -> String {
        printed = []
        (console.documentView as? NSTextView)?.string = ""
        (code.documentView as? NSTextView)?.string = html
        web.loadHTMLString(html, baseURL: Self.home)
        let started = ContinuousClock.now
        try? await Task.sleep(for: Self.firstRun)
        while web.isLoading, ContinuousClock.now - started < Self.longestLoad { try? await Task.sleep(for: .milliseconds(100)) }
        return String(printed.joined(separator: "\n").prefix(Self.longestOutput))
    }

    /// A closed page stops at once: no more sound or timers.
    override func close() {
        web.loadHTMLString("", baseURL: nil)
        web.configuration.userContentController.removeScriptMessageHandler(forName: "console")
        Self.pages[title] = nil
        super.close()
    }

    /// Only the page itself, never another one: links, forms and scripts that try to leave it stay where they are.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url
        return url == Self.home || url?.scheme == "about" ? .allow : .cancel
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let line = (message.body as? String).map({ String($0.prefix(Self.longestLine)) }) else { return }
        printed = (printed + [line]).suffix(Self.mostLines)
        (console.documentView as? NSTextView)?.string = printed.joined(separator: "\n")
    }
}
