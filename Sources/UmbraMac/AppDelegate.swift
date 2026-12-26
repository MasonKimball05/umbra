import AppKit
import SwiftTerm
import SwiftUI
import UmbraCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let workspace = Workspace()
    private(set) lazy var model = AppModel(workspace)
    private var window: NSWindow!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        workspace.window = model
        model.openSettings = { [weak self] in self?.showSettings(nil) }
        model.close = { [weak self] in self?.hasAgreed = true; self?.window.close() }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Umbra"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 400)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = FirstClickView(rootView: MainView().environmentObject(model))
        window.center()
        window.setFrameAutosaveName("Main")
        NSApp.mainMenu = menu()
        if workspace.settings.icon != .earthshine { Icon.show(workspace.settings.icon); Icon.restore(workspace.settings.icon) }
        model.beginAlerts()
        workspace.begin()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.focusTerminal()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { workspace.end() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { mayQuit() }
    func windowWillClose(_ note: Notification) { if note.object as? NSWindow === window { settingsWindow?.close() } }
    func applicationDidBecomeActive(_ note: Notification) { workspace.looked() }
    func windowDidMiniaturize(_ note: Notification) { model.isMinimized = true }
    func windowDidDeminiaturize(_ note: Notification) { model.isMinimized = false; workspace.looked() }

    private var hasAgreed = false
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply { mayQuit() ? .terminateNow : .terminateCancel }

    private func mayQuit() -> Bool {
        let busy = workspace.sessions.values.filter(\.isBusy).count
        guard !hasAgreed, busy > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = "Quit Umbra?"
        alert.informativeText = busy == 1 ? "A terminal is still busy or connected. It will be closed." : "\(busy) terminals are still busy or connected. They will be closed."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        hasAgreed = alert.runModal() == .alertFirstButtonReturn
        return hasAgreed
    }

    // MARK: Menus

    private func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = items
            holder.submenu = menu
            main.addItem(holder)
            if title == "Window" { NSApp.windowsMenu = menu }
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ keys: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = keys
            item.tag = tag
            return item
        }
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        add("Umbra", [
            item("About Umbra", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("Check for Updates…", #selector(checkForUpdates)), .separator(),
            item("Settings…", #selector(showSettings), ","), .separator(),
            item("Hide Umbra", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit Umbra", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Shell", [
            item("New Tab", #selector(newTab), "t"),
            item("Split Side by Side", #selector(splitSide), "d"),
            item("Split Top and Bottom", #selector(splitStacked), "d", [.command, .shift]), .separator(),
            item("Browse Files", #selector(browseFiles), "e", [.command, .shift]),
            item("New Host…", #selector(newHost), "n", [.command, .shift]), .separator(),
            item("Share with AIs…", #selector(toggleAI), "a", [.command, .shift]),
            item("Set Up Command Marks…", #selector(setUpMarks)), .separator(),
            item("Close", #selector(closeSession), "w"),
            item("Close Tab", #selector(closeTab), "w", [.command, .shift]),
        ])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(),
            item("Find…", #selector(find), "f"),
            item("Find Next", #selector(findNext), "g"), item("Find Previous", #selector(findPrevious), "g", [.command, .shift]), .separator(),
            item("Copy Last Output", #selector(copyLastOutput), "c", [.command, .shift]),
            item("Clear", #selector(clear), "k"),
        ])
        add("View", [
            item("Command Palette…", #selector(palette), "p", [.command, .shift]),
            item("Sidebar", #selector(toggleSidebar), "s", [.command, .control]),
            item("Notes", #selector(toggleNotes), "0", [.command, .option]), .separator(),
            item("Bigger", #selector(bigger), "+"), item("Smaller", #selector(smaller), "-"), item("Actual Size", #selector(actualSize), "0"), .separator(),
            item("Previous Command", #selector(previousCommand), String(UnicodeScalar(NSUpArrowFunctionKey)!)),
            item("Next Command", #selector(nextCommand), String(UnicodeScalar(NSDownArrowFunctionKey)!)), .separator(),
            item("Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        add("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), .separator(),
            item("Next Tab", #selector(nextTab), "]", [.command, .shift]), item("Previous Tab", #selector(previousTab), "[", [.command, .shift]),
            item("Next Split", #selector(nextSplit), right, [.command, .option]), item("Previous Split", #selector(previousSplit), left, [.command, .option]), .separator(),
        ] + (1...9).map { item($0 == 9 ? "Last Tab" : "Tab \($0)", #selector(goToTab), String($0), tag: $0) })
        return main
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let session = workspace.session
        switch item.action {
        case #selector(setUpMarks): return session?.canSetUp == true
        case #selector(copyLastOutput), #selector(previousCommand), #selector(nextCommand), #selector(find), #selector(findNext), #selector(findPrevious), #selector(clear), #selector(splitSide), #selector(splitStacked): return session != nil
        case #selector(toggleSidebar): item.state = workspace.settings.showsSidebar ? .on : .off
        case #selector(toggleNotes): item.state = model.showsNotes ? .on : .off; return session?.isShared == true
        case #selector(toggleAI): item.title = session?.isShared == true ? "Stop AI Access" : "Share with AIs…"; return session != nil
        default: break
        }
        return true
    }

    @objc func checkForUpdates() { workspace.updater.checkAndTell() }
    @objc func newTab() { workspace.newTab(); model.focusTerminal() }
    @objc func splitSide() { workspace.split(.sideBySide); model.focusTerminal() }
    @objc func splitStacked() { workspace.split(.stacked); model.focusTerminal() }
    @objc func browseFiles() { workspace.openFiles() }
    @objc func newHost() { model.edit(host: nil) }
    @objc func toggleAI() { if let session = workspace.session { session.isShared ? session.stopSharing() : workspace.askToShare(session) } }
    @objc func closeSession() { if let key = NSApp.keyWindow, key !== window { key.performClose(nil) } else { workspace.close() } }
    @objc func closeTab() { workspace.close(tab: workspace.selected) }
    @objc func palette() { model.showsPalette.toggle() }
    @objc func toggleSidebar() { workspace.settings.showsSidebar.toggle() }
    @objc func toggleNotes() { model.showsNotes.toggle() }
    @objc func bigger() { workspace.settings.fontSize = min(40, workspace.settings.fontSize + 1) }
    @objc func smaller() { workspace.settings.fontSize = max(6, workspace.settings.fontSize - 1) }
    @objc func actualSize() { workspace.settings.fontSize = Preferences().fontSize }
    @objc func nextTab() { workspace.selectNext(1) }
    @objc func previousTab() { workspace.selectNext(-1) }
    @objc func nextSplit() { workspace.focusNext(1) }
    @objc func previousSplit() { workspace.focusNext(-1) }
    @objc func goToTab(_ item: NSMenuItem) { workspace.select(item.tag == 9 ? workspace.tabs.count - 1 : item.tag - 1) }
    @objc func copyLastOutput() { workspace.copyLastOutput() }
    @objc func previousCommand() { workspace.jump(-1) }
    @objc func nextCommand() { workspace.jump(1) }
    @objc func setUpMarks() { if let session = workspace.session { workspace.setUp(session) } }
    @objc func find() { model.find(.showFindPanel) }
    @objc func findNext() { model.find(.next) }
    @objc func findPrevious() { model.find(.previous) }
    @objc func clear() { model.clear() }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            new.title = "Umbra Settings"
            new.isReleasedWhenClosed = false
            new.contentView = NSHostingView(rootView: SettingsView().environmentObject(model))
            new.center()
            settingsWindow = new
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Clicking a terminal in a window that isn't in front works at once.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
