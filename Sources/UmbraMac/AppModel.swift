import AppKit
import SwiftTerm
import SwiftUI
import UmbraCore

// SwiftUI has types with these names too.
typealias Tab = UmbraCore.Tab
typealias Axis = UmbraCore.Axis
typealias Layout = UmbraCore.Layout

/// The window's side of the workspace: what's showing, and the terminals' views.
@MainActor final class AppModel: ObservableObject, WorkspaceWindow {
    let workspace: Workspace
    @Published var showsPalette = false { didSet {
        guard showsPalette else { return focusTerminal() }
        // At once: what's typed before the palette is up must never reach the shell.
        if let session = workspace.session, let window = views[session.id]?.window { window.makeFirstResponder(nil) }
    } }
    /// What the island opens at.
    @Published var islandPage = Island.Page.home
    @Published var showsNotes = true
    /// Where Settings is, or was last.
    @Published var settingsPage = SettingsPage.appearance { didSet { if settingsPage != .shortcuts { workspace.shortcuts.cancel() } } }
    @Published var hostSheet: SavedHost?
    @Published var snippetSheet: Snippet?
    @Published var fillSheet: Filling?
    var isMinimized = false
    @Published private var systemIsDark = AppModel.isDark
    var openSettings: () -> Void = {}
    var close: () -> Void = {}
    /// After anything changes.
    var changed: () -> Void = {}
    /// The main window, to the front.
    var bring: () -> Void = {}
    private(set) lazy var dropDown = DropDown(self)
    private var dropKey: HotKey?, dropChoice = DropDownKey.off
    /// Another app has the key you chose.
    private(set) var isDropKeyTaken = false
    private var views: [String: TerminalPane] = [:]
    private var editors: [ObjectIdentifier: TextPane] = [:]
    private var lastFocus = ""
    private var watcher: NSObjectProtocol?
    private(set) lazy var pages = Pages(self)
    private lazy var alerts = Alerts { [weak self] in self?.workspace.go(to: $0) }

    init(_ workspace: Workspace) {
        self.workspace = workspace
        watcher = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            // The setting is only written a moment after the message.
            Main.after(0.2) { self?.systemIsDark = AppModel.isDark; self?.restyle() }
        }
    }

    private static var isDark: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }
    var theme: Theme { workspace.settings.theme(systemIsDark: systemIsDark) }

    func view(_ session: Session) -> TerminalPane {
        if let view = views[session.id] { return view }
        let view = TerminalPane(session, workspace)
        view.style(theme, workspace.settings)
        views[session.id] = view
        return view
    }

    func editor(_ document: TextDocument) -> TextPane {
        if let pane = editors[ObjectIdentifier(document)] { return pane }
        let pane = TextPane(document)
        editors[ObjectIdentifier(document)] = pane
        return pane
    }

    private func restyle() { for view in views.values { view.style(theme, workspace.settings) } }

    func focusTerminal() {
        Main.after(0.03) { [weak self] in
            guard let self, !showsPalette else { return }
            if let document = workspace.document, let view = editors[ObjectIdentifier(document)]?.view { view.window?.makeFirstResponder(view); return }
            guard let session = workspace.session, let view = views[session.id], let window = view.window else { return }
            window.makeFirstResponder(view.terminal)
        }
    }

    func workspaceChanged() {
        objectWillChange.send()
        for id in views.keys where workspace.sessions[id] == nil { views.removeValue(forKey: id) }
        let open = Set(workspace.tabs.compactMap { $0.document.map { ObjectIdentifier($0) } })
        for id in editors.keys where !open.contains(id) { editors.removeValue(forKey: id) }
        restyle()
        useDropKey()
        changed()
        let focus = workspace.session?.id ?? workspace.document.map { "\($0.path) \($0.reading)" } ?? ""
        if focus != lastFocus { lastFocus = focus; focusTerminal() }
    }

    func find(_ action: NSFindPanelAction) {
        if let document = workspace.document, let view = editors[ObjectIdentifier(document)]?.view {
            let item = NSMenuItem(), wanted: NSTextFinder.Action = action == .next ? .nextMatch : action == .previous ? .previousMatch : .showFindInterface
            item.tag = wanted.rawValue
            return view.performTextFinderAction(item)
        }
        guard let session = workspace.session, let view = views[session.id] else { return }
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        view.terminal.performFindPanelAction(item)
    }

    /// Keeps the line you're on, as Terminal does.
    func clear() {
        guard let session = workspace.session, let view = views[session.id] else { return }
        view.terminal.feed(text: "\u{1b}[3J")
        session.send(Data([12]))
    }

    func go(_ device: Device) { if device.isMe { workspace.newTab(.local(folder: nil)) } else if device.takesSSH { workspace.open(device) } else { files(device) } }
    func files(_ device: Device) { workspace.openFiles(device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }

    func openIsland(_ page: Island.Page) { islandPage = page; showsPalette = true }
    /// “New tab (⌘T)”, with the keys it's on now.
    func tip(_ words: String, _ one: Shortcut) -> String { workspace.settings.tip(words, one) }
    func showFind() { find(.showFindPanel) }
    func showSettings(_ page: SettingsPage? = nil) { if let page { settingsPage = page }; openSettings() }
    func edit(host: SavedHost?) { hostSheet = host ?? SavedHost(name: "", address: "") }
    func edit(snippet: Snippet?) { snippetSheet = (snippet ?? Snippet(name: "", command: "")).withAsks }
    func fill(_ snippet: Snippet, yes: String, then: @escaping @MainActor (Snippet) -> Void) { fillSheet = Filling(snippet: snippet, yes: yes, then: then) }
    func closeWindow() { close() }
    var isInFront: Bool { !isMinimized && NSApp.isActive }
    func notify(_ notice: Notice) { alerts.show(notice) }
    func forget(notice session: String) { alerts.forget(session) }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    func jump(_ step: Int) { if let session = workspace.session { views[session.id]?.jump(step) } }
    /// From the start, so a press on an alert finds its way here.
    func beginAlerts() { _ = alerts }
    /// Whether the bar beside the island has room for words. An update's button needs some of it.
    func isWordy(_ width: CGFloat) -> Bool { width >= CGFloat(Look.wordyBar) + (workspace.updater.topButton == nil ? 0 : 60) + (workspace.nextButton == nil ? 0 : CGFloat(Look.wordyNext)) }
    func open(_ page: String) {
        guard let there = URL(string: workspace.address(for: page)) else { return }
        // If Eclipse has gone meanwhile, the browser still does.
        if !NSWorkspace.shared.open(there), let page = URL(string: page), page != there { NSWorkspace.shared.open(page) }
    }
    func opens(scheme: String) -> Bool {
        // Only the ones Umbra goes with. Others share a name, such as Loom (Perihelion's old one), and would get your terminal's text.
        guard let app = URL(string: scheme + "://").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)) else { return false }
        return Bundle(url: app)?.bundleIdentifier?.hasPrefix("com.masonkimball.") == true
    }
    func openNotes() { showsNotes = true }
    var selection: String? { workspace.session.flatMap { views[$0.id]?.terminal.getSelection() } }
    func open(folder: String) { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
    func showUpdate() { pages.show(UpdatePage.title, NSSize(width: 540, height: 400), UpdatePage()) }
    func showSetup() { pages.show(SetupPage.title, NSSize(width: 740, height: 560), SetupPage()) }
    func alertPermission(asks: Bool, then: @escaping @MainActor @Sendable (Bool?) -> Void) { alerts.permission(asks: asks, then: then) }
    /// What's wrong, if it can't. Otherwise Umbra quits, and opens again from there.
    func moveToApplications() -> String? {
        do { try Mover.move { place in NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == place.standardizedFileURL } } } catch { return error.localizedDescription }
        // Asks first if something's still running. It moves over whenever you do quit.
        Main.run { NSApp.terminate(nil) }
        return nil
    }
    func showNews() { pages.show(NewsPage.title, NSSize(width: 540, height: 480), NewsPage()) }
    func showFeedback(crashed: Bool) { pages.show(crashed ? FeedbackPage.afterCrash : FeedbackPage.title, NSSize(width: 560, height: 430), FeedbackPage(hasCrashed: crashed, details: workspace.details)) }

    func showClaude() { pages.show(ClaudePage.title, NSSize(width: 560, height: 480), ClaudePage()) }
    func showWebApps() { pages.show(WebAppsPage.title, NSSize(width: 560, height: 520), WebAppsPage()) }
    func showOverview() { pages.show(OverviewPage.title, NSSize(width: 620, height: 500), OverviewPage()); workspace.readBranches() }
    var showsOverview: Bool { pages.isShown(OverviewPage.title) }
    func showHistory() { pages.show(HistoryPage.title, NSSize(width: 720, height: 540), HistoryPage()) }
    func comeForward() { bring(); focusTerminal() }
    func showDropDown(_ isShown: Bool) { if isShown { dropDown.show() } else { dropDown.hide() } }
    var isDropDownInFront: Bool { dropDown.isInFront }
    private func useDropKey() {
        let wanted = workspace.settings.dropDownKey
        guard wanted != dropChoice else { return }
        dropChoice = wanted
        // The old one has to go first.
        dropKey = nil
        dropKey = HotKey(wanted) { [weak self] in self?.dropDown.toggle() }
        isDropKeyTaken = wanted != .off && dropKey == nil
    }
    func showHealth() { pages.show(HealthPage.title, NSSize(width: 600, height: 560), HealthPage()) }
    func showRuns() { pages.show(RunsPage.title, NSSize(width: 900, height: 560), RunsPage()) }
    func askText(_ title: String, _ words: String, _ start: String, then: @escaping @MainActor (String) -> Void) { Ask.text(title, words, start, then: then) }

    func pickFile(saving name: String?, in folder: String, then: @escaping @MainActor (String) -> Void) {
        let panel = name == nil ? NSOpenPanel() : NSSavePanel()
        if let name { panel.nameFieldStringValue = name } else { panel.directoryURL = URL(fileURLWithPath: folder) }
        panel.allowedContentTypes = [.json]
        panel.begin { answer in MainActor.assumeIsolated { if answer == .OK, let file = panel.url { then(file.path) } } }
    }

    func choose(_ title: String, _ words: String, _ buttons: [String], then: @escaping @MainActor (Int) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = words
        for name in buttons { alert.addButton(withTitle: name) }
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        show(alert) { then($0.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue) }
    }

    func tell(_ title: String, _ words: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = words
        show(alert) { _ in }
    }

    func confirm(_ title: String, _ words: String, yes: String, then: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = words
        // Return alone never agrees to something that can't be taken back.
        let agree = alert.addButton(withTitle: yes)
        agree.keyEquivalent = ""
        agree.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        show(alert) { if $0 == .alertFirstButtonReturn { then() } }
    }

    func show(_ alert: NSAlert, _ then: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        // Over the window you're in, or it could be hidden behind it.
        func isOurs(_ window: NSWindow) -> Bool { window.isVisible && (window.title == Umbra.name || pages.has(window)) }
        guard let window = NSApp.orderedWindows.first(where: isOurs) ?? NSApp.windows.first(where: isOurs) else { return then(alert.runModal()) }
        alert.beginSheetModal(for: window) { answer in MainActor.assumeIsolated { then(answer) } }
    }
}

/// One terminal on screen. It outlives the views round it, so switching tabs or splitting never redraws the shell.
final class TerminalPane: NSView, TerminalViewDelegate {
    let terminal: TerminalView
    let margin = CommandMargin()
    var refits = 0
    let session: Session
    weak var workspace: Workspace?
    private var grid = (80, 25)
    private var styled = ""

    init(_ session: Session, _ workspace: Workspace) {
        self.session = session
        self.workspace = workspace
        let linked = LinkedTerminal(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        terminal = linked
        super.init(frame: .zero)
        terminal.terminalDelegate = self
        linked.clicked = { [weak self] in self?.openFile(at: $0) }
        linked.isFile = { [weak session, weak workspace] in if let session { workspace?.isFile($0, of: session) == true } else { false } }
        terminal.changeScrollback(10000)
        addSubview(terminal)
        margin.pane = self
        addSubview(margin)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let room = NSRect(x: CommandMargin.width, y: 6, width: bounds.width - CommandMargin.width - 8, height: bounds.height - 12)
        // A view being moved between tabs has no size for a moment; the shell shouldn't hear of it.
        guard room.width > 40, room.height > 30 else { return }
        if terminal.frame != room { terminal.frame = room }
        let side = NSRect(x: 0, y: 0, width: CommandMargin.width, height: bounds.height)
        if margin.frame != side { margin.frame = side }
        // Only now: what it printed while out of sight would wrap to the wrong width.
        if session.output == nil {
            session.marked = { [weak self] in self?.heed($0) }
            session.output = { [weak self] data in
                self?.terminal.feed(byteArray: [UInt8](data)[...])
                self?.margin.needsDisplay = true
            }
        }
        session.appear(columns: grid.0, rows: grid.1)
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(terminal) }

    func style(_ theme: Theme, _ settings: Preferences) {
        let now = "\(theme.name) \(settings.fontName) \(settings.fontSize)"
        guard now != styled else { return }
        styled = now
        let size = CGFloat(settings.fontSize)
        terminal.font = (settings.fontName.isEmpty ? nil : NSFont(name: settings.fontName, size: size)) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        terminal.nativeBackgroundColor = theme.background.native
        terminal.nativeForegroundColor = theme.text.native
        terminal.caretColor = theme.accent.native
        terminal.selectedTextBackgroundColor = theme.selection.native
        terminal.selectedTextForegroundColor = theme.text.native
        terminal.installColors(theme.ansi.map { SwiftTerm.Color(red8: UInt16($0.red), green8: UInt16($0.green), blue8: UInt16($0.blue)) })
        terminal.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        (margin.good, margin.bad) = (theme.ansi[2].native, theme.ansi[1].native)
        margin.needsDisplay = true
        layer?.backgroundColor = theme.background.native.cgColor
        // The terminal draws on the screen's own beat, which stops while the window is covered.
        Main.after(0) { [terminal] in
            terminal.needsDisplay = true
            terminal.display()
        }
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) { session.send(Data(data)) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { grid = (newCols, newRows); refit(); if superview != nil, bounds.width > 66 { session.appear(columns: newCols, rows: newRows) } }
    func setTerminalTitle(source: TerminalView, title: String) { session.programTitle = String(title.prefix(200)) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) { margin.needsDisplay = true }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {}
    func notification(source: TerminalView, title: String, body: String) {}
    // Elsewhere, it's an alert.
    func bell(source: TerminalView) { if workspace?.window?.isInFront == true, window != nil { NSSound.beep() } }

    /// A program, even one on another computer, may put text on the clipboard, as in other terminals, but never read it.
    func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    func clipboardRead(source: TerminalView) -> Data? { nil }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        requestOpenLink(source: source, request: TerminalLinkRequest(link: link, params: params, isExplicit: true))
    }

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard let url = URL(string: request.link), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else { return }
        // A program can show one address and link to another, so say where it really goes.
        if request.isExplicit {
            workspace?.window?.confirm("Open this link?", String(request.link.prefix(500)), yes: "Open") { [weak workspace] in workspace?.window?.open(url.absoluteString) }
        } else { workspace?.window?.open(url.absoluteString) }
    }
}

/// Also opens files by their names, with ⌘ held as for web links.
final class LinkedTerminal: TerminalView {
    var clicked: (NSPoint) -> Void = { _ in }, isFile: (String) -> Bool = { _ in false }
    private var pressed: NSPoint?

    override func mouseDown(with event: NSEvent) {
        pressed = event.modifierFlags.contains(.command) && event.clickCount == 1 ? event.locationInWindow : nil
        super.mouseDown(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        defer { pressed = nil }
        guard let pressed, hypot(pressed.x - event.locationInWindow.x, pressed.y - event.locationInWindow.y) < 4 else { return }
        clicked(event.locationInWindow)
    }
    /// The hand shows only over what a click opens.
    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        if let scheme = URL(string: link)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) { return super.pointerShowsHand(overLink: link, isExplicit: isExplicit) }
        return !isExplicit && isFile(link)
    }
}

extension RGB {
    var native: NSColor { NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }
    var color: SwiftUI.Color { SwiftUI.Color(nsColor: native) }
}
