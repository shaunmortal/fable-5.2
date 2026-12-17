import AppKit
import JarvisCore
import JarvisMac
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let escape: UInt16 = 53

    private let controller = Controller()
    private let navigation = Navigation()
    private var window: NSWindow?
    private var hotkey: Hotkey?
    private var statusItem: NSStatusItem?
    private var escapeMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        statusItem = makeStatusItem()
        hotkey = Hotkey { [controller] in controller.toggle() }
        controller.onShortcutChange = { [weak self] in self?.useShortcut() }
        useShortcut()
        watchForEscape()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [controller] _ in
            MainActor.assumeIsolated { controller.displaysChanged() }
        }
        // A locked Mac takes no orders from whoever walks past.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [controller] _ in
            MainActor.assumeIsolated { controller.close() }
        }
        #if DEBUG
        // For trying things out: plays a recording to Jarvis instead of listening to the room.
        if let recording = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["hear"] as? String {
            if recording == "call" { return controller.toggleCallAnswers() }  // Q&A: what the Mac plays
            return controller.open(listeningTo: .file(URL(filePath: recording)))
        }
        #endif
        showWindow()
    }

    func applicationWillTerminate(_ notification: Notification) { Element.restWebContent() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if window?.isVisible != true { showWindow() }
        return true
    }

    private func useShortcut() { controller.isShortcutTaken = hotkey?.use(Preferences.shortcut) != true }

    /// Esc stops the work at hand. The app in front still receives the key.
    private func watchForEscape() {
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [controller] event in
            let isOwn = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(ProcessInfo.processInfo.processIdentifier)
            if event.keyCode == Self.escape, !isOwn { controller.stopWork() }
        }
    }

    // MARK: - Window

    @objc private func showWindow() {
        let window = self.window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 980, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Jarvis"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.sharingType = Preferences.sharing
        window.contentViewController = NSHostingController(rootView: HomeView(controller: controller, navigation: navigation))
        window.setContentSize(CGSize(width: 980, height: 660))
        window.center()
        window.setFrameAutosaveName("Jarvis")
        return window
    }

    @objc private func showSettings() {
        navigation.page = .settings
        showWindow()
    }

    @objc private func toggle() { controller.toggle() }
    @objc private func toggleCallAnswers() { controller.toggleCallAnswers() }

    // MARK: - Menus

    private func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { frame in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(Shapes.flower(in: frame.insetBy(dx: 1, dy: 1)))
            context.addPath(Shapes.cursor(in: frame.insetBy(dx: 5.5, dy: 5.5)))
            context.fillPath(using: .evenOdd)
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Jarvis"
        item.button?.image = icon
        let menu = NSMenu()
        menu.addItem(withTitle: "Open or Stop Jarvis", action: #selector(toggle), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Q&A in a Call", action: #selector(toggleCallAnswers), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show Window", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Jarvis", action: #selector(NSApplication.terminate), keyEquivalent: "")
        item.menu = menu
        return item
    }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("Jarvis", [("About Jarvis", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("Settings…", #selector(showSettings), ","),
                       ("Open or Stop Jarvis", #selector(toggle), ""), ("Q&A in a Call", #selector(toggleCallAnswers), ""), ("Hide Jarvis", #selector(NSApplication.hide), "h"),
                       ("Quit Jarvis", #selector(NSApplication.terminate), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut), "x"),
                     ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")])
        add("Window", [("Show Window", #selector(showWindow), "0"), ("Minimize", #selector(NSWindow.performMiniaturize), "m"),
                       ("Close", #selector(NSWindow.performClose), "w")])
        return bar
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// Ticks "Q&A in a Call" while it is on.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleCallAnswers) { item.state = controller.answersCall ? .on : .off }
        return true
    }
}
