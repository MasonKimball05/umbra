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
        Crash.begin()
        NSSetUncaughtExceptionHandler { Log.add("\($0.name.rawValue): \($0.reason ?? "")") }
        workspace.window = model
        model.openSettings = { [weak self] in self?.showSettings(nil) }
        model.bring = { [weak self] in self?.window.deminiaturize(nil); self?.window.makeKeyAndOrderFront(nil); NSApp.activate() }
        model.close = { [weak self] in self?.hasAgreed = true; self?.window.close() }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = Umbra.name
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
        model.changed = { [weak self] in self?.useShortcuts(); self?.watchKeys() }
        if workspace.settings.icon != .earthshine { Icon.show(workspace.settings.icon); Icon.restore(workspace.settings.icon) }
        model.beginAlerts()
        workspace.begin()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.focusTerminal()
    }

    /// Links from other apps, such as Hop.
    func application(_ app: NSApplication, open links: [URL]) {
        for link in links { workspace.follow(link: link.absoluteString) }
        // The drop-down leaves the window where it is.
        if window != nil, !links.allSatisfy({ Workspace.isDropDown(link: $0.absoluteString) }) { window.makeKeyAndOrderFront(nil); NSApp.activate() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { workspace.end() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { mayQuit() }
    func windowWillClose(_ note: Notification) { if note.object as? NSWindow === window { settingsWindow?.close(); model.pages.closeAll(); model.showDropDown(false) } }
    func applicationDidBecomeActive(_ note: Notification) { workspace.looked() }
    func windowDidMiniaturize(_ note: Notification) { model.isMinimized = true }
    func windowDidDeminiaturize(_ note: Notification) { model.isMinimized = false; workspace.looked() }

    private var hasAgreed = false
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply { mayQuit() ? .terminateNow : .terminateCancel }

    private func mayQuit() -> Bool {
        guard !hasAgreed, let leaving = workspace.leaving else { return true }
        let alert = NSAlert()
        alert.messageText = "Quit \(Umbra.name)?"
        alert.informativeText = leaving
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
            if title == "Help" { NSApp.helpMenu = menu }
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ keys: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = keys
            item.tag = tag
            return item
        }
        /// One whose keys you can change.
        func item(_ one: Shortcut, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: one.menuTitle, action: action, keyEquivalent: "")
            shortcuts.append((one, item))
            return item
        }
        add("Umbra", [
            item("About \(Umbra.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("Check for Updates…", #selector(checkForUpdates)), .separator(),
            item(.settings, #selector(showSettings)), .separator(),
            item("Hide \(Umbra.name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit \(Umbra.name)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("Shell", [
            item(.newTab, #selector(newTab)),
            item(.reopenTab, #selector(reopenTab)),
            item(.splitSide, #selector(splitSide)),
            item(.splitStacked, #selector(splitStacked)), .separator(),
            item(.files, #selector(browseFiles)),
            item(.saveFile, #selector(saveFile)), .separator(),
            item(.webApps, #selector(showWebApps)),
            item(.health, #selector(showHealth)),
            item(.runs, #selector(showRuns)),
            item(.history, #selector(showHistory)), .separator(),
            item(.askHop, #selector(askHop)),
            item(.openInPerihelion, #selector(openInPerihelion)),
            item(.showErrors, #selector(showErrors)), .separator(),
            item(.saveTabs, #selector(saveTabs)),
            item(.newHost, #selector(newHost)), .separator(),
            item(.attachClaude, #selector(attachClaude)),
            item(.shareAI, #selector(toggleAI)),
            item("Set Up Command Marks…", #selector(setUpMarks)), .separator(),
            item(.close, #selector(closeSession)),
            item(.closeTab, #selector(closeTab)),
        ])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(),
            item(.find, #selector(find)),
            item(.findNext, #selector(findNext)), item(.findPrevious, #selector(findPrevious)), .separator(),
            item(.copyLastOutput, #selector(copyLastOutput)),
            item(.clear, #selector(clear)),
        ])
        add("View", [
            item(.palette, #selector(palette)),
            item(.sidebar, #selector(toggleSidebar)),
            item(.notes, #selector(toggleNotes)), .separator(),
            item(.bigger, #selector(bigger)), item(.smaller, #selector(smaller)), item(.actualSize, #selector(actualSize)), .separator(),
            item(.previousCommand, #selector(previousCommand)),
            item(.nextCommand, #selector(nextCommand)), .separator(),
            item("Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        add("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), .separator(),
            item(.allTerminals, #selector(showOverview)),
            item(.nextForYou, #selector(goToNext)),
            item("Drop-Down Terminal", #selector(toggleDropDown)), .separator(),
            item(.nextTab, #selector(nextTab)), item(.previousTab, #selector(previousTab)),
            item(.nextSplit, #selector(nextSplit)), item(.previousSplit, #selector(previousSplit)), .separator(),
        ] + (1...9).map { item($0 == 9 ? "Last Tab" : "Tab \($0)", #selector(goToTab), String($0), tag: $0) })
        add("Help", [
            item("Keyboard Shortcuts…", #selector(showShortcuts)),
            item("Set Up Umbra…", #selector(showSetup)),
            item("What's New", #selector(showNews)), .separator(),
            item("Send Feedback…", #selector(sendFeedback)),
            item("Show Logs", #selector(showLogs)), .separator(),
            item("Back Up Settings…", #selector(backUp)),
            item("Restore from Backup…", #selector(restoreBackup)), .separator(),
            item("Umbra on GitHub", #selector(openGitHub)),
        ])
        useShortcuts()
        return main
    }

    private var shortcuts: [(one: Shortcut, item: NSMenuItem)] = [], drawn: [Keys?] = []
    private func useShortcuts() {
        let now = shortcuts.map { workspace.settings.keys(for: $0.one) }
        guard now != drawn else { return }
        drawn = now
        for (index, keys) in now.enumerated() {
            shortcuts[index].item.keyEquivalent = keys?.equivalent ?? ""
            shortcuts[index].item.keyEquivalentModifierMask = keys?.flags ?? []
        }
    }

    /// While Settings waits for new keys, they mustn't do what they do now.
    private var keyWatcher: Any?
    private func watchKeys() {
        let isPicking = workspace.shortcuts.picking != nil
        if !isPicking, let old = keyWatcher { NSEvent.removeMonitor(old); keyWatcher = nil }
        guard isPicking, keyWatcher == nil else { return }
        keyWatcher = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // On the main thread, always.
            nonisolated(unsafe) let pressed = event
            return MainActor.assumeIsolated { self?.picks(pressed) == true } ? nil : event
        }
    }
    private func picks(_ event: NSEvent) -> Bool {
        let picker = workspace.shortcuts
        guard picker.picking != nil else { return false }
        // You've gone elsewhere.
        guard let settingsWindow, event.window === settingsWindow, settingsWindow.isVisible, model.settingsPage == .shortcuts else { picker.cancel(); return false }
        switch event.keyCode {
        case 53: picker.cancel()
        case 36, 76: return picker.answer()
        // To move between the buttons and press them.
        case 48, 49: return false
        default: if !event.isARepeat { picker.press(Keys(event)) }
        }
        return true
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // The drop-down isn't one of your tabs.
        let session = model.isDropDownInFront ? nil : workspace.session
        switch item.action {
        case #selector(reopenTab): return workspace.canReopen
        case #selector(goToNext): return workspace.nextButton != nil
        case #selector(toggleDropDown): item.state = model.dropDown.isShown ? .on : .off
        case #selector(setUpMarks): return session?.canSetUp == true
        case #selector(copyLastOutput), #selector(previousCommand), #selector(nextCommand), #selector(clear), #selector(splitSide), #selector(splitStacked): return session != nil
        case #selector(find), #selector(findNext), #selector(findPrevious): return session != nil || workspace.document?.isOpen == true
        case #selector(saveFile): return workspace.document?.isEdited == true
        case #selector(toggleSidebar): item.state = workspace.settings.showsSidebar ? .on : .off
        case #selector(toggleNotes): item.state = model.showsNotes ? .on : .off; return workspace.noted != nil
        case #selector(attachClaude): return session != nil
        case #selector(toggleAI): item.title = session?.isShared == true ? "Stop AI Access" : "Share with AIs…"; return session != nil
        case #selector(askHop): item.isHidden = !workspace.apps.contains(.hop); return !item.isHidden && session != nil
        case #selector(showErrors): item.isHidden = !workspace.apps.contains(.perihelion); return workspace.canShowErrors
        case #selector(openInPerihelion): item.isHidden = !workspace.apps.contains(.perihelion); return workspace.canOpenInPerihelion
        default: break
        }
        return true
    }

    @objc func checkForUpdates() { workspace.updater.checkAndTell() }
    @objc func showNews() { model.showNews() }
    @objc func sendFeedback() { model.showFeedback(crashed: false) }
    @objc func showLogs() { workspace.showLogs() }
    @objc func backUp() { workspace.backUp() }
    @objc func restoreBackup() { workspace.restoreBackup() }
    @objc func openGitHub() { model.open("https://github.com/MasonKimball05/umbra") }
    @objc func newTab() { workspace.newTab(); if model.isDropDownInFront { model.comeForward() } else { model.focusTerminal() } }
    @objc func reopenTab() { workspace.reopenTab(); model.comeForward() }
    @objc func showShortcuts() { model.showSettings(.shortcuts) }
    @objc func showSetup() { model.showSetup() }
    @objc func showOverview() { model.showOverview() }
    @objc func showHistory() { model.showHistory() }
    @objc func goToNext() { workspace.goToNext() }
    @objc func toggleDropDown() { if model.dropDown.isShown { model.showDropDown(false) } else { model.showDropDown(true) } }
    @objc func splitSide() { workspace.split(.sideBySide); model.focusTerminal() }
    @objc func splitStacked() { workspace.split(.stacked); model.focusTerminal() }
    @objc func browseFiles() { workspace.openFiles() }
    @objc func saveFile() { workspace.document?.save() }
    @objc func showWebApps() { workspace.showWebApps() }
    @objc func showHealth() { workspace.showHealth() }
    @objc func showRuns() { workspace.showRuns() }
    @objc func askHop() { workspace.askHop() }
    @objc func showErrors() { workspace.showErrors() }
    @objc func openInPerihelion() { workspace.openInPerihelion() }
    @objc func saveTabs() { workspace.saveSet() }
    @objc func newHost() { model.edit(host: nil) }
    @objc func attachClaude() { workspace.showClaude() }
    @objc func toggleAI() { if let session = workspace.session { session.isShared ? session.stopSharing() : workspace.askToShare(session) } }
    @objc func closeSession() { if model.isDropDownInFront { model.showDropDown(false) } else if let key = NSApp.keyWindow, key !== window { key.performClose(nil) } else { workspace.close() } }
    @objc func closeTab() { if model.isDropDownInFront { return model.showDropDown(false) }; workspace.close(tab: workspace.selected) }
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
            let new = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 580), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            new.title = "Umbra Settings"
            new.isReleasedWhenClosed = false
            new.contentView = NSHostingView(rootView: SettingsView().environmentObject(model))
            new.contentMinSize = NSSize(width: 700, height: 420)
            new.center()
            settingsWindow = new
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

private extension Keys {
    static let arrows = ["up": NSUpArrowFunctionKey, "down": NSDownArrowFunctionKey, "left": NSLeftArrowFunctionKey, "right": NSRightArrowFunctionKey, "pageup": NSPageUpFunctionKey, "pagedown": NSPageDownFunctionKey, "home": NSHomeFunctionKey, "end": NSEndFunctionKey]
        .merging((1...12).map { ("f\($0)", NSF1FunctionKey + $0 - 1) }) { $1 }

    /// The key as it is without Shift, and as ⌘ makes it on keyboards for other alphabets.
    init?(_ event: NSEvent) {
        guard let letter = event.characters(byApplyingModifiers: .command)?.unicodeScalars.first else { return nil }
        let flags = event.modifierFlags
        var held = Held()
        for (flag, one) in [(NSEvent.ModifierFlags.control, Held.control), (.option, .alt), (.shift, .shift), (.command, .command)] where flags.contains(flag) { held.insert(one) }
        self.init(held, Self.arrows.first { $0.value == Int(letter.value) }?.key ?? String(letter))
    }
    var equivalent: String { Self.arrows[key].flatMap { UnicodeScalar($0) }.map { String($0) } ?? key }
    var flags: NSEvent.ModifierFlags {
        var all: NSEvent.ModifierFlags = []
        for (one, flag) in [(Held.control, NSEvent.ModifierFlags.control), (.alt, .option), (.shift, .shift), (.command, .command)] where held.contains(one) { all.insert(flag) }
        return all
    }
}

/// Clicking a terminal in a window that isn't in front works at once.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
