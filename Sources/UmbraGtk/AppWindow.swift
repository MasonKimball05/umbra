import CGtk
import Foundation
import UmbraCore

/// The window's side of the workspace. Each part is redrawn only when what it shows has changed, so a click or a half-typed word isn't lost.
@MainActor final class AppWindow: WorkspaceWindow {
    let app: UnsafeMutablePointer<GtkApplication>
    let workspace = Workspace()
    let window: Widget
    private let tabs = row(2), sideTabs = column(2), railTabs = column(6), chips = row(2), sidebar = column(0), eclipsePlaces = column(0), eclipseSets = column(0), tiles = gtk_grid_new()!, railPlaces = column(6), notes = column(0), middle = gtk_stack_new()!, body = row(Look.gap)
    private let sidebarHolder: Widget, notesHolder: Widget, overlay = gtk_overlay_new()!
    private let css = gtk_css_provider_new()!
    private var drawn: [String: String] = [:]
    private var pages: [Int: (shape: String, page: Widget)] = [:]
    private var panes: [String: TerminalPane] = [:]
    private var files: [Int: FilesView] = [:]
    private var editors: [Int: EditorView] = [:]
    private var palette: Palette?
    private var finder: Widget?, findsInFile = false
    private var showsNotes = true { didSet { workspaceChanged() } }
    /// Steps opened to read in full.
    private var opened: Set<String> = []
    private var shareButtons: [Widget] = [], splitButtons: [Widget] = [], sendButtons: [Widget] = [], updateButtons: [(button: Widget, words: Widget)] = [], nextButtons: [(button: Widget, words: Widget)] = [], shortNexts: [Widget] = []
    private var tips: [(widget: Widget, words: String, one: Shortcut)] = [], paletteLabels: [Widget] = []
    /// A frame for each layout, round the same terminals.
    private let umbraSide: Widget, eclipseSide: Widget, rail: Widget, umbraTop: Widget, hopTop: Widget, railToggle: Widget
    /// What the hidden sidebar held, and words that go when there's no room for them.
    private let doors: Widget, doorToggle: Widget
    private var tallFeet: [Widget] = [], shortFeet: [Widget] = []
    private var realWidth: Int?, realHeight: Int?
    private var hopWords: [Widget] = [], topWords: [Widget] = []
    private let chipScroller: Widget, hopLeft: Widget, hopRight: Widget
    /// Hop's: hanging from the top edge. Its lower part is there only while it's open.
    private let island = styled(column(0), "island")
    private var lastFocus = ""
    private var agreed = false
    /// Closed: its parts no longer exist, though a shell ending or a timer may still have news for it.
    private var isGone = false
    private var settingsWindow: SettingsWindow?
    /// Where Settings is, or was last.
    var settingsPage = SettingsPage.appearance
    private let updateBar: UpdateStatus
    private var updatePage: UpdatePage?, newsPage: NewsPage?, feedbackPage: FeedbackPage?, webPage: WebAppsPage?, claudePage: ClaudePage?, runsPage: RunsPage?, healthPage: HealthPage?, overviewPage: OverviewPage?, historyPage: HistoryPage?, setupPage: SetupPage?, dropDown: DropDown?

    var theme: Theme { workspace.settings.theme(systemIsDark: umbra_is_dark() != 0) }

    init(_ app: UnsafeMutablePointer<GtkApplication>) {
        self.app = app
        window = gtk_application_window_new(app)!
        sidebarHolder = column(0)
        notesHolder = styled(notes, "panel")
        gtk_widget_set_overflow(notes, GTK_OVERFLOW_HIDDEN)
        gtk_widget_set_size_request(notesHolder, gint(Look.notes), -1)
        for side in [sidebarHolder, notesHolder] { gtk_widget_set_hexpand(side, 0) }
        gtk_window_set_title(the(window), "Umbra")
        gtk_window_set_default_size(the(window), 1120, 720)
        gtk_window_set_icon_name(the(window), "com.masonkimball.Umbra")
        gtk_style_context_add_provider_for_display(gtk_widget_get_display(window), OpaquePointer(css), 800)

        var act: (@MainActor (AppWindow) -> Void) -> Void = { _ in }
        var splits: [Widget] = [], shares: [Widget] = [], sends: [Widget] = [], updates: [(button: Widget, words: Widget)] = [], nexts: [(button: Widget, words: Widget)] = []
        func image(_ name: String) -> Widget { gtk_image_new_from_icon_name(name)! }
        // Those whose help names keys, which can change.
        var tips: [(widget: Widget, words: String, one: Shortcut)] = [], paletteLabels: [Widget] = []
        func icon(_ name: String, _ help: String, _ one: Shortcut, run: @escaping @MainActor () -> Void) -> Widget { let button = umbra.icon(name, help, run: run); tips.append((button, help, one)); return button }
        func worded(_ picture: Widget, _ title: String, _ help: String, _ one: Shortcut, run: @escaping @MainActor (Widget) -> Void) -> (button: Widget, words: Widget) { let all = umbra.worded(picture, title, help, run: run); tips.append((all.button, help, one)); return all }
        func worded(_ picture: Widget, _ title: String, _ help: String, run: @escaping @MainActor (Widget) -> Void) -> (button: Widget, words: Widget) { umbra.worded(picture, title, help, run: run) }
        func paletteKeys(_ classes: String...) -> Widget { let one = label(""); for name in classes { gtk_widget_add_css_class(one, name) }; paletteLabels.append(one); return one }
        /// Splitting and sharing, for the terminal you're in. Returns their words.
        func terminalButtons(_ box: Widget) -> [Widget] {
            let split = worded(image("view-dual-symbolic"), "Split", "Split: two terminals side by side", .splitSide) { _ in act { $0.workspace.split(.sideBySide) } }
            let share = worded(label("✦"), "Attach Claude", "Let a Claude session read this terminal and suggest commands", .attachClaude) { _ in act { $0.workspace.showClaude() } }
            for part in [split.button, share.button] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER); gtk_widget_set_halign(part, GTK_ALIGN_CENTER); add(part, to: box) }
            splits.append(split.button)
            shares.append(share.button)
            return [split.words, share.words]
        }
        /// To Hop and Perihelion, if they're here.
        func sendButton() -> (button: Widget, words: Widget) {
            let send = worded(image("mail-forward-symbolic"), "Send To", "Send what you've selected, or the last output, to another app") { button in act { me in openMenu(button, me.workspace.sending.map { one in .item(one.title) { one.run() } }) } }
            gtk_widget_set_valign(send.button, GTK_ALIGN_CENTER)
            gtk_widget_set_halign(send.button, GTK_ALIGN_START)
            sends.append(send.button)
            return send
        }
        func hide(_ words: [Widget]) { for one in words { gtk_widget_set_visible(one, 0) } }
        func filesButton() -> (button: Widget, words: Widget) { worded(image("folder-symbolic"), "Files", "Copy files between your devices", .files) { _ in act { $0.workspace.openFiles() } } }
        func webButton() -> (button: Widget, words: Widget) { worded(image("web-browser-symbolic"), "Web Apps", "Open what runs on your other devices in your browser", .webApps) { _ in act { $0.workspace.showWebApps() } } }
        func themeButton() -> (button: Widget, words: Widget) { worded(image("applications-graphics-symbolic"), "Theme", "Change the colors") { button in act { openMenu(button, $0.themeMenu()) } } }
        func settingsWorded() -> (button: Widget, words: Widget) { worded(image("emblem-system-symbolic"), "Settings", "Settings", .settings) { _ in act { $0.showSettings() } } }
        /// There only when there's a new Umbra.
        func updateButton() -> Widget {
            let one = worded(image("software-update-available-symbolic"), "Update", "A new version of Umbra") { _ in act { $0.workspace.updater.show() } }
            _ = styled(one.button, "update")
            gtk_widget_set_halign(gtk_widget_get_first_child(one.button), GTK_ALIGN_CENTER)
            gtk_widget_set_visible(one.button, 0)
            updates.append(one)
            return one.button
        }
        /// There only when a terminal wants you.
        func nextButton() -> Widget {
            let one = worded(image("preferences-system-notifications-symbolic"), "Next for You", Workspace.nextHelp, .nextForYou) { _ in act { $0.workspace.goToNext() } }
            _ = styled(one.button, "next")
            gtk_widget_set_halign(gtk_widget_get_first_child(one.button), GTK_ALIGN_CENTER)
            gtk_widget_set_visible(one.button, 0)
            nexts.append(one)
            return one.button
        }
        func allButton() -> (button: Widget, words: Widget) { worded(image("view-list-symbolic"), "All Terminals", "What each is doing, and where", .allTerminals) { _ in act { $0.showOverview() } } }
        func historyButton() -> (button: Widget, words: Widget) { worded(image("document-open-recent-symbolic"), "Command History", "Find a command and run it again", .history) { _ in act { $0.showHistory() } } }
        /// At the foot of a sidebar, and always in sight: a new Umbra, and a terminal that wants you.
        func news() -> Widget { pads(column(0, pads(updateButton(), 0, 3), pads(nextButton(), 0, 3)), 10, 0) }
        /// The foot of a sidebar. In a short window it scrolls with the rest, so there's one for each place.
        func foot() -> Widget {
            let all = column(0, styled(pads(row(), 8, 6), "rule"))
            for one in [allButton(), historyButton(), filesButton(), webButton(), themeButton(), settingsWorded()] { add(styled(one.button, "side-row", "foot"), to: all) }
            gtk_widget_set_margin_start(all, 6); gtk_widget_set_margin_end(all, 6); gtk_widget_set_margin_bottom(all, 8)
            return all
        }
        func moves(_ child: Widget) -> Widget { let handle = gtk_window_handle_new()!; gtk_window_handle_set_child(the(handle), child); return handle }
        func settingsButton() -> Widget { icon("emblem-system-symbolic", "Settings", .settings) { act { $0.showSettings() } } }
        func toggle(_ help: String) -> Widget { icon("sidebar-show-symbolic", help, .sidebar) { act { $0.workspace.settings.showsSidebar.toggle() } } }
        func center(_ box: Widget) { var child = gtk_widget_get_first_child(box); while let one = child { gtk_widget_set_valign(one, GTK_ALIGN_CENTER); child = gtk_widget_get_next_sibling(one) } }
        let tabScroller = styled(scrolls(tabs, across: true), "fades")
        gtk_scrolled_window_set_propagate_natural_width(the(tabScroller), 1)

        // No title bar: the tabs are the top, and its empty parts move the window.
        let none = row()
        gtk_widget_set_visible(none, 0)
        gtk_window_set_titlebar(the(window), none)
        doorToggle = toggle("Show the sidebar")
        doors = row(2, doorToggle, icon("system-search-symbolic", "Search or connect", .palette) { act { $0.showPalette() } }, icon("folder-symbolic", "Browse files", .files) { act { $0.workspace.openFiles() } }, settingsButton(), icon("view-list-symbolic", "All terminals", .allTerminals) { act { $0.showOverview() } }, updateButton(), nextButton())
        gtk_widget_set_margin_start(doors, 6)
        let topActions = row(2)
        topWords = terminalButtons(topActions)
        let topSend = sendButton()
        add(topSend.button, to: topActions)
        topWords.append(topSend.words)
        let top = styled(row(2, doors, tabScroller, icon("list-add-symbolic", "New tab", .newTab) { act { $0.workspace.newTab() } }, grows(row()), topActions, gtk_window_controls_new(GTK_PACK_END)!), "top")
        gtk_widget_set_size_request(top, -1, gint(Look.topBar))
        for part in [tabs, tabScroller] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
        center(top)
        umbraTop = moves(top)

        let search = pressable(row(7, gtk_image_new_from_icon_name("system-search-symbolic"), grows(label("Search or connect")), paletteKeys("detail")), "search") { act { $0.showPalette() } }
        gtk_widget_set_focus_on_click(search, 0)
        let sideToggle = toggle("Hide the sidebar")
        gtk_widget_set_valign(sideToggle, GTK_ALIGN_CENTER)
        tallFeet.append(foot()); shortFeet.append(foot())
        umbraSide = column(0, moves(pads(row(4, gtk_window_controls_new(GTK_PACK_START), grows(search), sideToggle), 10, 7)), grows(scrolls(column(0, pads(sidebar, 6, 0), shortFeet[0])), across: false, down: true), news(), tallFeet[0])

        // Eclipse: everything down the side, or only its icons.
        let controls = row(0, gtk_window_controls_new(GTK_PACK_START), gtk_window_controls_new(GTK_PACK_END))
        let sideHead = pads(row(2, controls, grows(row()), toggle("Show only icons")), 8, 0)
        gtk_widget_set_size_request(sideHead, -1, gint(Look.topBar))
        center(sideHead)
        let where_ = pads(pressable(row(8, image("system-search-symbolic"), grows(label("Search or connect")), paletteKeys("muted", "detail")), "address") { act { $0.showPalette() } }, 10, 0)
        tips.append((where_, "Search or connect", .palette))
        gtk_widget_set_focus_on_click(where_, 0)
        gtk_grid_set_column_homogeneous(the(tiles), 1); gtk_grid_set_column_spacing(the(tiles), 6); gtk_grid_set_row_spacing(the(tiles), 6)
        gtk_widget_set_margin_top(tiles, 10)
        for side in [gtk_widget_set_margin_start, gtk_widget_set_margin_end] { side(tiles, 4) }
        let newTab = pressable(row(10, gtk_image_new_from_icon_name("list-add-symbolic"), label("New Tab")), "flat", "side-row") { act { $0.workspace.newTab() } }
        tips.append((newTab, "New tab", .newTab))
        gtk_widget_set_focus_on_click(newTab, 0)
        let health = pressable(row(10, gtk_image_new_from_icon_name("power-profile-performance-symbolic"), label("Device Health")), "flat", "side-row") { act { $0.workspace.showHealth() } }
        gtk_widget_set_margin_top(health, 4)
        tips.append((health, "Disks, memory, updates and more", .health))
        let down = pads(column(0, tiles, health, styled(pads(row(), 8, 10), "rule"), newTab, sideTabs, eclipsePlaces, eclipseSets), 6, 0)
        /// What you can do with the terminal you're in, then everything else.
        func eclipseFoot() -> Widget {
            let actions = pads(row(2), 8, 4)
            _ = terminalButtons(actions)
            return column(0, actions, pads(sendButton().button, 8, 0), foot())
        }
        tallFeet.append(eclipseFoot()); shortFeet.append(eclipseFoot())
        eclipseSide = column(0, moves(sideHead), where_, grows(styled(scrolls(column(0, down, shortFeet[1])), "more"), across: false, down: true), news(), tallFeet[1])
        let railHead = styled(row(0, gtk_window_controls_new(GTK_PACK_START), gtk_window_controls_new(GTK_PACK_END)), "tight")
        gtk_widget_set_size_request(railHead, -1, gint(Look.topBar))
        gtk_widget_set_halign(railHead, GTK_ALIGN_CENTER)
        center(railHead)
        railToggle = toggle("Show the whole sidebar")
        let railRule = styled(pads(row(), 0, 6), "rule")
        gtk_widget_set_size_request(railRule, 34, -1)
        let railMiddle = column(6, railTabs, icon("list-add-symbolic", "New tab", .newTab) { act { $0.workspace.newTab() } }, railRule, railPlaces)
        let railActions = column(6), railTheme = themeButton()
        add(updateButton(), to: railActions)
        add(nextButton(), to: railActions)
        add(icon("view-list-symbolic", "All terminals", .allTerminals) { act { $0.showOverview() } }, to: railActions)
        let railWords = terminalButtons(railActions), railSend = sendButton()
        gtk_widget_set_halign(railSend.button, GTK_ALIGN_CENTER)
        add(railSend.button, to: railActions)
        hide(railWords + [railSend.words, railTheme.words, updates.last!.words])
        let railNext = nexts.last!.words
        rail = column(6, moves(railHead), icon("system-search-symbolic", "Search or connect", .palette) { act { $0.showPalette() } }, grows(scrolls(railMiddle), across: false, down: true), railActions, icon("folder-symbolic", "Browse files", .files) { act { $0.workspace.openFiles() } }, railTheme.button, settingsButton(), railToggle)
        gtk_widget_set_margin_bottom(rail, 8)
        for box in [rail, railMiddle] { var child = gtk_widget_get_first_child(box); while let one = child { if one != railMiddle, gtk_widget_get_hexpand(one) == 0, g_type_check_instance_is_a(UnsafeMutableRawPointer(one).assumingMemoryBound(to: GTypeInstance.self), gtk_scrolled_window_get_type()) == 0 { gtk_widget_set_halign(one, GTK_ALIGN_CENTER) }; child = gtk_widget_get_next_sibling(one) } }
        for side in [umbraSide, eclipseSide, rail] { add(grows(side, across: false, down: true), to: sidebarHolder) }

        // Hop: what the island doesn't show, on either side of it.
        let left = row(0), right = row(0)
        for (one, box) in [
            (worded(image("network-server-symbolic"), "Devices", "Open a terminal or files on another computer") { _ in act { $0.showPalette(.places) } }, left), (filesButton(), left),
            (worded(image("insert-text-symbolic"), "Snippets", "Commands you use often") { _ in act { $0.showPalette(.snippets) } }, left),
        ] { add(one.button, to: box); hopWords.append(one.words) }
        // On this side, which has the most room.
        add(updateButton(), to: left)
        add(nextButton(), to: left)
        let actions = terminalButtons(right)
        // Splitting is in the tab's menu, by name.
        let unused = splits.removeLast()
        tips.removeAll { $0.widget == unused }
        gtk_box_remove(the(right), unused)
        hopWords.append(actions[1])
        for one in [sendButton(), themeButton(), settingsWorded()] { add(one.button, to: right); hopWords.append(one.words) }
        hopLeft = row(2, gtk_window_controls_new(GTK_PACK_START), left)
        hopRight = row(2, right, gtk_window_controls_new(GTK_PACK_END))
        center(hopLeft); center(hopRight)
        let hop = pads(row(2, hopLeft, grows(row()), hopRight), 8, 0)
        gtk_widget_set_size_request(hop, -1, 48)
        center(hop)
        hopTop = moves(hop)
        chipScroller = styled(scrolls(chips, across: true), "fades", "dark-fades")
        gtk_scrolled_window_set_propagate_natural_width(the(chipScroller), 1)
        let islandTop = styled(row(4, chipScroller, grows(row()), icon("list-add-symbolic", "New tab", .newTab) { act { $0.workspace.newTab(); $0.hidePalette() } }, icon("system-search-symbolic", "Search or connect", .palette) { act { $0.showPalette() } }), "island-top")
        center(islandTop)
        add(islandTop, to: island)
        gtk_widget_set_halign(island, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(island, GTK_ALIGN_START)
        gtk_widget_set_overflow(island, GTK_OVERFLOW_HIDDEN)

        _ = grows(middle, down: true)
        for part in [middle, notesHolder] { add(part, to: body) }
        gtk_widget_set_margin_end(body, gint(Look.gap))
        gtk_widget_set_margin_bottom(body, gint(Look.gap))
        updateBar = UpdateStatus(workspace.updater, isBar: true)
        gtk_widget_set_visible(updateBar.widget, 0)
        for side in [gtk_widget_set_margin_start, gtk_widget_set_margin_end, gtk_widget_set_margin_bottom] { side(updateBar.widget, gint(Look.gap)) }
        gtk_overlay_set_child(the(overlay), column(0, grows(row(0, styled(sidebarHolder, "side"), grows(column(0, umbraTop, styled(hopTop, "top"), grows(body, down: true)))), down: true), updateBar.widget))
        gtk_overlay_add_overlay(the(overlay), island)
        (self.tips, self.paletteLabels) = (tips, paletteLabels)
        shareButtons = shares
        splitButtons = splits
        sendButtons = sends
        updateButtons = updates
        nextButtons = nexts
        shortNexts = [railNext, nexts.last!.words]
        gtk_window_set_child(the(window), styled(overlay, "frame"))
        act = { [unowned self] in $0(self) }
        on(window, "notify::default-width") { [weak self] in self?.resized(nil) }
        // The default size stays as it was in a maximized or tiled window. This fills the window unseen, and is told each size it really gets.
        let ruler = gtk_drawing_area_new()!
        gtk_widget_set_can_target(ruler, 0)
        gtk_overlay_add_overlay(the(overlay), ruler)
        on(ruler, "resize") { [weak self] in Main.after(0) { [weak self] in if let self, !isGone { resized(Int(gtk_widget_get_width(window))) } } }

        umbra_on_key(window, { data, key, state in MainActor.assumeIsolated { Unmanaged<AppWindow>.fromOpaque(data!).takeUnretainedValue().press(key, state) ? 1 : 0 } }, Unmanaged.passUnretained(self).toOpaque())
        g_signal_connect_close(window, self)
        umbra_on_dark({ data in MainActor.assumeIsolated { Unmanaged<AppWindow>.fromOpaque(data!).takeUnretainedValue().workspaceChanged() } }, Unmanaged.passUnretained(self).toOpaque())
        umbra_on_notice(app, { data, about, _ in
            let session = String(cString: about!)
            MainActor.assumeIsolated {
                let window = Unmanaged<AppWindow>.fromOpaque(data!).takeUnretainedValue()
                window.workspace.go(to: session)
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        on(window, "notify::is-active") { [weak self] in if let self, !isGone { workspace.looked() } }
        workspace.window = self
        workspace.begin()
        workspaceChanged()
        gtk_window_present(the(window))
    }

    var isInFront: Bool { !isGone && umbra_in_front() != 0 }
    func notify(_ notice: Notice) { umbra_notify(app, notice.session, notice.title, notice.words) }
    func forget(notice session: String) { umbra_forget(app, session) }
    func copy(_ text: String) { copyText(text, from: window) }
    func jump(_ step: Int) { if let session = workspace.session { panes[session.id]?.jump(step) } }

    func present() { gtk_window_present(the(window)) }

    // MARK: Drawing

    /// Runs `draw` only when `now` differs from what's there.
    private func when(_ part: String, _ now: String, _ draw: () -> Void) {
        guard drawn[part] != now else { return }
        drawn[part] = now
        draw()
    }

    func workspaceChanged() {
        guard !isGone else { return }
        when("theme", "\(theme.layout) \(theme.name) \(workspace.settings.fontName) \(workspace.settings.fontSize)") { gtk_css_provider_load_from_string(css, styles(theme, workspace.settings)) }
        let settings = workspace.settings
        when("keys", Shortcut.here.map { settings.keys(for: $0)?.title ?? "" }.joined(separator: " ")) {
            for tip in tips { gtk_widget_set_tooltip_text(tip.widget, settings.tip(tip.words, tip.one)) }
            for one in editors.values { one.tips(settings) }
            drawn["notes"] = nil
            for one in paletteLabels { gtk_label_set_text(the(one), settings.keys(for: .palette)?.title ?? "") }
        }
        // Before the tabs, which take the room that's left.
        let updater = workspace.updater
        when("update", "\(updater.state) \(updater.topButton ?? "")") {
            for one in updateButtons {
                gtk_widget_set_visible(one.button, updater.topButton == nil ? 0 : 1)
                gtk_label_set_text(the(one.words), updater.topButton ?? "")
                gtk_widget_set_tooltip_text(one.button, updater.words)
                umbra_call(one.button, updater.topButton ?? "Update")
            }
        }
        let next = workspace.nextButton
        when("next", next ?? "") {
            for one in nextButtons {
                gtk_widget_set_visible(one.button, next == nil ? 0 : 1)
                if !shortNexts.contains(one.words) { gtk_label_set_text(the(one.words), next ?? "") }
                umbra_call(one.button, next ?? "Next for You")
            }
        }
        gtk_widget_set_visible(updateBar.widget, updater.showsBar ? 1 : 0)
        if updater.showsBar { updateBar.draw(width: width) }
        drawMiddle()
        placeSides()
        drawTabs()
        when("sidebar", "\(theme.layout) \(workspace.isTailscaleOn) \(workspace.devices) \(workspace.hosts) \(workspace.snippets) \(workspace.sets) \(workspace.webApps.savedNow) \(workspace.troubles)") { drawSidebar() }
        for one in splitButtons { gtk_widget_set_visible(one, workspace.session == nil ? 0 : 1) }
        for one in sendButtons { gtk_widget_set_visible(one, workspace.sending.isEmpty ? 0 : 1) }
        for one in shareButtons { gtk_widget_set_visible(one, workspace.session?.canShare == true ? 1 : 0) }
        palette?.refresh()
        if let noted = workspace.noted { when("notes", "\(noted.id) \(noted.isShared) \(noted.attachedWords ?? "") \(noted.suggestedBy ?? "") \(noted.mode) \(noted.notes) \(noted.title) \(opened)") { drawNotes(noted) } }
        for pane in panes.values { pane.style(theme, workspace.settings) }
        for (id, pane) in panes where workspace.sessions[id] == nil { pane.drop(); panes[id] = nil }
        files.values.forEach { $0.draw() }
        editors.values.forEach { $0.draw() }
        settingsWindow?.draw()
        updatePage?.draw()
        webPage?.draw()
        claudePage?.draw()
        runsPage?.draw()
        healthPage?.draw()
        overviewPage?.draw()
        historyPage?.draw()
        setupPage?.draw()
        let focus = workspace.session?.id ?? workspace.document.map { "\($0.path) \($0.place.name)" } ?? ""
        if finder != nil, findsInFile != (editor != nil) { hideFind() }
        if focus != lastFocus { lastFocus = focus; focusTerminal() }
    }

    /// The window's own width, or the one it's about to have.
    private var width: Int {
        if let realWidth { return realWidth }
        var width: gint = 0
        gtk_window_get_default_size(the(window), &width, nil)
        return Int(width)
    }
    var height: Int {
        let real = Int(gtk_widget_get_height(window))
        if real > 0 { return real }
        var height: gint = 0
        gtk_window_get_default_size(the(window), nil, &height)
        return Int(height)
    }
    private func resized(_ real: Int?) {
        guard !isGone, real == nil || real! > 0 && (real != realWidth || height != realHeight) else { return }
        realWidth = real
        realHeight = height
        placeSides()
        drawTabs()
        if workspace.updater.showsBar { updateBar.draw(width: width) }
    }
    /// The room for tabs on the island, between the buttons beside it.
    private var islandRoom: Int { max(60, width - wide(hopLeft) - wide(hopRight) - 124) }
    private func wide(_ part: Widget) -> Int { var natural: gint = 0; gtk_widget_measure(part, GTK_ORIENTATION_HORIZONTAL, -1, nil, &natural, nil, nil); return Int(natural) }
    /// In the middle of what's free, since the window's own buttons are on one side. Open, it's in the middle of the window.
    private func placeIsland() {
        let lean = palette == nil ? wide(hopRight) - wide(hopLeft) : 0
        gtk_widget_set_margin_end(island, gint(max(0, lean))); gtk_widget_set_margin_start(island, gint(max(0, -lean)))
        gtk_scrolled_window_set_max_content_width(the(chipScroller), gint(palette == nil ? islandRoom : 450))
    }

    /// Every theme, one press away.
    private func themeMenu() -> [MenuItem] {
        func some(_ isDark: Bool) -> [MenuItem] { Theme.all.filter { $0.isDark == isDark }.map { one in .choice(one.name, one.name == theme.name) { [unowned self] in workspace.use(one) } } }
        return [.item("Layout and Icon…") { [unowned self] in showSettings(.layout) }, .heading("Dark")] + some(true) + [.heading("Light")] + some(false)
    }

    /// Narrow windows keep the terminal usable: the sidebar gives way to the notes.
    private func placeSides() {
        let hasNotes = workspace.noted != nil && showsNotes, whole = width
        let layout = theme.layout
        let hasRoom = whole - layout.sidebar - (hasNotes ? Look.notes : 0) >= Look.leastTerminal, shows = workspace.settings.showsSidebar && hasRoom
        func show(_ part: Widget, _ now: Bool) { gtk_widget_set_visible(part, now ? 1 : 0) }
        show(notesHolder, hasNotes)
        show(sidebarHolder, layout == .eclipse || layout == .umbra && shows)
        show(umbraSide, layout == .umbra)
        show(eclipseSide, layout == .eclipse && shows)
        show(rail, layout == .eclipse && !shows)
        show(railToggle, hasRoom)
        show(umbraTop, layout == .umbra)
        show(hopTop, layout == .hop)
        show(doors, !shows)
        let isShort = height < Look.tallSide
        for one in tallFeet { show(one, !isShort) }
        for one in shortFeet { show(one, isShort) }
        show(doorToggle, hasRoom)
        for one in hopWords { show(one, whole >= Look.wordyBar + (workspace.updater.topButton == nil ? 0 : 40) + (workspace.nextButton == nil ? 0 : Look.wordyNext)) }
        // Where there's no room for words, how many there are.
        for (index, one) in shortNexts.enumerated() { gtk_label_set_text(the(one), index == 1 && whole >= Look.leastNext ? workspace.nextButton ?? "" : "\(workspace.nextCount)") }
        for one in topWords { show(one, whole >= 900) }
        if layout == .hop { placeIsland() }
        show(island, layout == .hop)
        gtk_widget_set_size_request(sidebarHolder, gint(layout == .eclipse && !shows ? Look.rail : layout.sidebar), -1)
        let edge = gint(layout == .hop ? Look.gap + 2 : Look.gap)
        gtk_widget_set_margin_start(body, layout == .hop || layout == .umbra && !shows ? edge : 0)
        gtk_widget_set_margin_end(body, edge)
        gtk_widget_set_margin_bottom(body, edge)
        gtk_widget_set_margin_top(body, layout == .eclipse ? edge : 0)
    }

    func openNotes() { showsNotes = true }

    func focusTerminal() {
        Main.after(0.02) { [weak self] in
            guard let self, !isGone, palette == nil else { return }
            if let editor { gtk_widget_grab_focus(editor.view); return }
            guard let session = workspace.session, let pane = panes[session.id] else { return }
            gtk_widget_grab_focus(pane.terminal)
        }
    }

    /// The text file in front.
    private var editor: EditorView? { workspace.tab.flatMap { editors[$0.id] } }

    /// What a tab is called and pictured by, in every layout.
    func look(_ index: Int) -> (title: String, icon: String?, isShared: Bool, isSelected: Bool) {
        let tab = workspace.tabs[index], isShared = (tab.split?.sessions ?? []).contains { workspace.sessions[$0]?.isShared == true }
        return (workspace.title(tab), isShared ? nil : tab.document != nil ? "text-x-generic-symbolic" : tab.files != nil ? "folder-symbolic" : workspace.sessions[tab.focused]?.isRemote == true ? "network-server-symbolic" : "utilities-terminal-symbolic", isShared, index == workspace.selected)
    }

    /// An AI's mark where there's no icon.
    func picture(_ name: String?, _ size: Int, _ kind: String) -> Widget {
        guard let name else { let mark = label("✦", "ai", "mark-\(size)"); gtk_label_set_xalign(the(mark), 0.5); gtk_label_set_ellipsize(the(mark), PANGO_ELLIPSIZE_NONE); return mark }
        let image = styled(gtk_image_new_from_icon_name(name)!, kind)
        gtk_image_set_pixel_size(the(image), gint(size))
        return image
    }

    func tabMenu(_ index: Int) -> [MenuItem] {
        let tab = workspace.tabs[index]
        var items: [MenuItem] = []
        if let session = workspace.sessions[tab.focused] {
            items = [
                .item("Rename…") { [unowned self] in askText("Rename tab", "Leave it empty to go back to its own name.", session.customTitle) { session.customTitle = $0.trimmingCharacters(in: .whitespaces) } },
                .item("Attach a Claude Session…") { [unowned self] in workspace.showClaude(session) },
                .item(session.isShared ? "Stop AI Access" : "Share with AIs…") { [unowned self] in session.isShared ? session.stopSharing() : workspace.askToShare(session) }, .line,
                .item("Split Side by Side") { [unowned self] in workspace.select(index); workspace.split(.sideBySide) },
                .item("Split Top and Bottom") { [unowned self] in workspace.select(index); workspace.split(.stacked) }, .line,
            ]
            if session.canRelink { items.insert(.item("Relink Claude") { [unowned self] in workspace.relink(session) }, at: 2) }
            // They're about the terminal in front.
            if index == workspace.selected, !workspace.sending.isEmpty { items += workspace.sending.map { one in .item(one.title) { one.run() } } + [.line] }
        }
        let (back, on) = theme.layout == .eclipse ? ("Move Up", "Move Down") : ("Move Left", "Move Right")
        if index > 0 { items.append(.item(back) { [unowned self] in workspace.move(from: index, to: index - 1) }) }
        if index < workspace.tabs.count - 1 { items.append(.item(on) { [unowned self] in workspace.move(from: index, to: index + 1) }) }
        items.append(.item("Close Tab") { [unowned self] in workspace.close(tab: index) })
        items.append(.line)
        if workspace.canReopen { items.append(.item("Reopen Closed Tab") { [unowned self] in workspace.reopenTab() }) }
        return items + [.item("All Terminals…") { [unowned self] in showOverview() }]
    }

    private func drawTabs() {
        let layout = theme.layout, all = workspace.tabs.indices.map(look), parts = workspace.tabs.map { workspace.status($0).progress }
        // On the island every tab says its name while there's room.
        let count = workspace.tabs.count, isNamed = count * 112 <= islandRoom, longest = min(26, max(6, (islandRoom / max(1, count) - 92) / 8))
        when("tabs", "\(layout) \(workspace.selected) \(layout == .hop ? "\(isNamed) \(longest)" : "") " + zip(workspace.tabs, all).map { "\($0.id) \($1.title) \($1.isShared) \(workspace.attention($0)?.words ?? "")" }.joined(separator: "\n") + (layout == .hop ? "\(parts)" : "")) {
            for box in [tabs, sideTabs, railTabs, chips] { empty(box) }
            for (index, look) in all.enumerated() {
                let wants = workspace.attention(workspace.tabs[index])
                /// Why it wants you: in words, or as a dot where there's no room.
                @MainActor func mark(isShort: Bool = false) -> Widget? {
                    guard let wants else { return nil }
                    let one = styled(isShort ? row() : label(wants.words), isShort ? "wants-dot" : "wants", "wants-\(wants)")
                    if !isShort { gtk_label_set_ellipsize(the(one), PANGO_ELLIPSIZE_NONE) }
                    gtk_widget_set_valign(one, GTK_ALIGN_CENTER)
                    return one
                }
                @MainActor func opens(_ child: Widget, _ classes: String...) -> Widget {
                    let open = pressable(child, "flat") { [unowned self] in workspace.select(index); focusTerminal() }
                    for name in classes { gtk_widget_add_css_class(open, name) }
                    gtk_widget_set_focus_on_click(open, 0)
                    gtk_widget_set_tooltip_text(open, look.title + (wants.map { ": \($0.words)" } ?? "") + (look.isShared ? ": an AI can read this terminal" : ""))
                    umbra_call(open, look.title + (look.isShared ? ", shared with AIs" : "") + (wants.map { ", \($0.words)" } ?? ""))
                    return open
                }
                @MainActor func words(_ most: Int, _ least: Int) -> Widget {
                    let words = label(look.title)
                    gtk_label_set_max_width_chars(the(words), gint(most))
                    gtk_label_set_width_chars(the(words), gint(min(look.title.count, least)))
                    // A short name is never cut.
                    gtk_label_set_ellipsize(the(words), look.title.count <= least ? PANGO_ELLIPSIZE_NONE : PANGO_ELLIPSIZE_MIDDLE)
                    return words
                }
                @MainActor func options() -> Widget? {
                    guard look.isSelected else { return nil }
                    let more = worded(gtk_image_new_from_icon_name("pan-down-symbolic")!, "Tab options", "Rename, split, share or move this tab") { [unowned self] in openMenu($0, tabMenu(index)) }
                    gtk_widget_set_visible(more.words, 0)
                    gtk_widget_set_valign(more.button, GTK_ALIGN_CENTER)
                    return styled(more.button, "small", "options")
                }
                @MainActor func close() -> Widget { let one = styled(icon("window-close-symbolic", "Close this tab") { [unowned self] in workspace.close(tab: index) }, "small"); gtk_widget_set_valign(one, GTK_ALIGN_CENTER); return one }
                @MainActor func put(_ whole: Widget, _ box: Widget) { gtk_widget_add_css_class(whole, look.isSelected ? "chosen" : "other"); onMenu(whole) { [unowned self] in tabMenu(index) }; add(whole, to: box); if look.isSelected { bringIntoView(whole) } }
                let kind = look.isSelected ? "accent" : "muted"
                switch layout {
                case .umbra: put(styled(row(0, opens(row(6, picture(look.icon, 13, kind), words(24, 16), mark()), "tab-name"), options(), close()), "tab"), tabs)
                case .eclipse:
                    put(styled(row(0, grows(opens(row(12, picture(look.icon, 15, kind), grows(words(20, 4)), mark()), "tab-name")), options(), close()), "tab", "tall"), sideTabs)
                    put(styled(row(0, opens(wants == nil ? picture(look.icon, 16, kind) : row(3, picture(look.icon, 16, kind), mark(isShort: true)), "rail-tab")), "tab", "narrow"), railTabs)
                case .hop:
                    let part = parts[index].map { part in let one = label("\(Int(part * 100))%", "ai", "detail"); gtk_label_set_ellipsize(the(one), PANGO_ELLIPSIZE_NONE); return one }
                    let hasName = isNamed || look.isSelected, name = hasName ? words(longest, min(look.title.count, longest)) : nil
                    if let name { gtk_label_set_ellipsize(the(name), PANGO_ELLIPSIZE_END) }
                    put(styled(row(0, opens(row(7, picture(look.icon, 14, kind), name, mark(isShort: !hasName), part), "chip-open"), options(), hasName ? close() : nil), "chip", hasName ? "named" : "bare"), chips)
                }
            }
        }
    }

    /// Tabs that don't all fit scroll to the one you're in.
    private func bringIntoView(_ tab: Widget) {
        g_object_ref(tab)
        Main.after(0.05) {
            if gtk_widget_get_mapped(tab) == 1, let view = gtk_widget_get_ancestor(tab, gtk_viewport_get_type()) { gtk_viewport_scroll_to(the(view), tab, nil) }
            g_object_unref(tab)
        }
    }

    private func drawMiddle() {
        for (id, page) in pages where !workspace.tabs.contains(where: { $0.id == id }) {
            takeApart(page.page)
            gtk_stack_remove(the(middle), page.page)
            pages[id] = nil
            files[id] = nil
            editors[id] = nil
        }
        guard let tab = workspace.tab else { return }
        let shape = tab.split.map { "\($0)" } ?? "whole"
        if pages[tab.id]?.shape != shape {
            if let old = pages[tab.id] { takeApart(old.page); gtk_stack_remove(the(middle), old.page) }
            let page = row(0)
            if let document = tab.document {
                let view = EditorView(document)
                view.tips(workspace.settings)
                editors[tab.id] = view
                add(grows(view.root, down: true), to: page)
            } else if let browser = tab.files {
                let view = FilesView(browser, self)
                files[tab.id] = view
                add(grows(view.root, down: true), to: page)
            } else if let split = tab.split { add(grows(build(split), down: true), to: page) }
            gtk_stack_add_child(the(middle), page)
            pages[tab.id] = (shape, page)
        }
        gtk_stack_set_visible_child(the(middle), pages[tab.id]!.page)
        let sessions = tab.split?.sessions ?? []
        for id in sessions { panes[id]?.mark(isFocused: tab.focused == id, isAlone: sessions.count == 1, showsNotes: showsNotes) }
    }

    func pane(_ session: Session) -> TerminalPane {
        let pane = panes[session.id] ?? TerminalPane(session, self)
        panes[session.id] = pane
        pane.style(theme, workspace.settings)
        return pane
    }

    private func build(_ split: Split) -> Widget {
        switch split {
        case .one(let id):
            guard let session = workspace.sessions[id] else { return row() }
            return pane(session).root
        case .two(let axis, let a, let b):
            let paned = gtk_paned_new(axis == .sideBySide ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL)!
            gtk_paned_set_start_child(the(paned), grows(build(a), down: true))
            gtk_paned_set_end_child(the(paned), grows(build(b), down: true))
            gtk_paned_set_wide_handle(the(paned), 1)
            for set in [gtk_paned_set_shrink_start_child, gtk_paned_set_shrink_end_child] { set(the(paned), 0) }
            return paned
        }
    }

    /// Lets go of the terminals inside before the splits round them are thrown away.
    private func takeApart(_ widget: Widget) {
        if panes.values.contains(where: { $0.root == widget }) { return }
        if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), gtk_paned_get_type()) != 0 {
            for (get, set) in [(gtk_paned_get_start_child, gtk_paned_set_start_child), (gtk_paned_get_end_child, gtk_paned_set_end_child)] {
                if let child = get(the(widget)) { takeApart(child); set(the(widget), nil) }
            }
        } else if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), gtk_box_get_type()) != 0 {
            while let child = gtk_widget_get_first_child(widget) { takeApart(child); gtk_box_remove(the(widget), child) }
        }
    }

    // MARK: Sidebar

    private func drawSidebar() {
        for box in [sidebar, eclipsePlaces, eclipseSets, railPlaces, tiles] { while let child = gtk_widget_get_first_child(box) { gtk_widget_unparent(child) } }
        switch theme.layout {
        case .umbra: drawPlaces(sidebar)
        case .eclipse:
            drawPlaces(eclipsePlaces, devices: false, sets: false)
            drawPlaces(eclipseSets, devices: false, hosts: false, web: false, snippets: false)
            for (index, device) in workspace.devices.enumerated() {
                let trouble = workspace.trouble(device), lit = trouble != nil ? "warning" : device.isOnline ? "accent" : "muted"
                func tile(_ child: Widget, _ size: String) -> Widget {
                    gtk_widget_set_valign(child, GTK_ALIGN_CENTER)
                    let one = gtk_button_new()!, held = UInt(bitPattern: one)
                    gtk_button_set_child(the(one), child)
                    _ = styled(one, "device", size)
                    on(one, "clicked") { [unowned self] in openMenu(Widget(bitPattern: held)!, deviceMenu(device)) }
                    gtk_widget_set_focus_on_click(one, 0)
                    umbra_call(one, device.name)
                    gtk_widget_set_tooltip_text(one, "\(device.name): \(device.isMe ? "this \(device.kind)" : device.isOnline ? device.kind : "\(device.kind), offline")" + (trouble.map { ". \($0)" } ?? ""))
                    onMenu(one) { [unowned self] in deviceMenu(device) }
                    return one
                }
                let name = label(device.name, device.isOnline ? "lit" : "muted", "tiny")
                gtk_label_set_xalign(the(name), 0.5)
                gtk_label_set_max_width_chars(the(name), 9)
                gtk_grid_attach(the(tiles), tile(column(5, picture(Self.deviceIcon(device), 18, lit), name), "wide"), gint(index % 3), gint(index / 3), 1, 1)
                add(tile(picture(Self.deviceIcon(device), 16, lit), "narrow"), to: railPlaces)
            }
            if !workspace.isTailscaleOn { gtk_grid_attach(the(tiles), label("Turn on Tailscale to see your devices here.", "muted", "detail", wraps: true), 0, 0, 3, 1) }
        case .hop: break
        }
    }

    static func deviceIcon(_ device: Device) -> String { ["iOS", "android"].contains(device.system) ? "phone-symbolic" : device.system == "linux" ? "network-server-symbolic" : "computer-symbolic" }

    func browse(_ device: Device) { workspace.openFiles(device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }
    func go(_ device: Device) { if device.isMe { workspace.newTab(.local(folder: nil)) } else if device.takesSSH { workspace.open(device) } else { browse(device) } }
    private func deviceMenu(_ device: Device) -> [MenuItem] {
        var items: [MenuItem] = []
        if device.isMe { items.append(.item("New Terminal") { [unowned self] in workspace.newTab(.local(folder: nil)) }) } else {
            if device.takesSSH { items.append(.item("Open Terminal") { [unowned self] in workspace.open(device) }) }
            items.append(.item(device.takesSSH ? "Browse Files" : "Send Files…") { [unowned self] in browse(device) })
            if let machine = workspace.machine(device) { items.append(.item("Web Apps…") { [unowned self] in workspace.showWebApps(machine) }) }
        }
        if device.isMe || workspace.machine(device) != nil { items.append(.item("Device Health…") { [unowned self] in workspace.showHealth() }) }
        return items + [.item("Copy Address") { [unowned self] in copyText(device.address, from: window) }]
    }

    /// Something a place can do, on a button of its own.
    typealias Door = (title: String, help: String, run: @MainActor () -> Void)

    /// Your devices, saved hosts, web apps, snippets and workspaces. Each layout shows them in its own place. `used` is called once something there has been.
    func drawPlaces(_ sidebar: Widget, devices: Bool = true, hosts: Bool = true, web: Bool = true, snippets: Bool = true, sets: Bool = true, isRoomy: Bool = false, used: @escaping @MainActor () -> Void = {}) {
        func heading(_ title: String, adds: String = "+ Add", _ new: (@MainActor () -> Void)? = nil) {
            let head = row(0, grows(label(title, "heading")), new.map { run in styled(button(adds, "flat", "door", run: run), "bare") })
            gtk_widget_set_margin_start(head, 10); gtk_widget_set_margin_end(head, 4)
            gtk_widget_set_margin_top(head, 14); gtk_widget_set_margin_bottom(head, 4)
            add(head, to: sidebar)
        }
        func note(_ text: String) { add(pads(label(text, "muted", wraps: true), 10, 3), to: sidebar) }
        func item(_ picture: String, _ title: String, _ detail: String, trouble: String? = nil, isLit: Bool = true, sides: [Door], _ run: @escaping @MainActor () -> Void, menu: @escaping @MainActor () -> [MenuItem]) {
            let image = styled(gtk_image_new_from_icon_name(picture)!, isLit ? "accent" : "muted")
            let words = column(0, label(title, isLit ? "lit" : "muted"), label(trouble ?? detail, trouble == nil ? "muted" : "warning", "detail"))
            gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
            let open = grows(pressable(row(10, image, words), "flat", "side-open", run: run))
            gtk_widget_set_focus_on_click(open, 0)
            let whole = styled(row(5, open), "side-item")
            // Roomy lists say what pressing the name does, too.
            for door in (isRoomy ? sides : sides.filter { $0.title != "Terminal" }) {
                let one = button(door.title, "door", run: door.run)
                gtk_widget_set_tooltip_text(one, door.help)
                gtk_widget_set_focus_on_click(one, 0)
                umbra_call(one, "\(door.title): \(title)")
                gtk_widget_set_valign(one, GTK_ALIGN_CENTER)
                add(one, to: whole)
            }
            onMenu(whole, menu)
            add(whole, to: sidebar)
        }
        if devices {
            heading("Your devices", adds: "Health") { [unowned self] in used(); workspace.showHealth() }
            if !workspace.isTailscaleOn { note("Turn on Tailscale to see your devices here.") }
            for device in workspace.devices {
                let words = device.isMe ? "This \(device.kind)" : device.isOnline ? device.kind : "\(device.kind), offline"
                let browses: @MainActor () -> Void = { [unowned self] in browse(device); used() }
                let opens: @MainActor () -> Void = { [unowned self] in go(device); used() }
                var sides: [Door] = device.isMe || device.takesSSH ? [("Terminal", "Open a terminal on it", opens)] : []
                if !device.isMe { sides.append(device.takesSSH ? ("Files", "Browse its files", browses) : ("Send", "Send it files", browses)) }
                if isRoomy, let machine = workspace.machine(device) { sides.append(webDoor(machine)) }
                item(Self.deviceIcon(device), device.name, words, trouble: workspace.trouble(device), isLit: device.isOnline, sides: sides, { [unowned self] in go(device); used() }) { [unowned self] in deviceMenu(device) }
            }
        }
        if hosts { drawHosts() }
        if web { drawWeb() }
        if snippets { drawSnippets() }
        if sets { drawSets() }
        func webDoor(_ machine: Machine) -> Door { ("Web", "Open its web apps in your browser", { [unowned self] in workspace.showWebApps(machine); used() }) }
        func drawSets() {
            heading("Workspaces", adds: "+ Save Tabs") { [unowned self] in used(); workspace.saveSet() }
            if workspace.sets.isEmpty { note("Save the tabs you have open, to open them together again.") }
            for set in workspace.sets {
                let open: @MainActor () -> Void = { [unowned self] in workspace.open(set); used() }
                item("view-paged-symbolic", set.name, set.words, sides: [("Open", "Open these tabs beside the ones you have", open)], open) { [
                    .item("Open", open),
                    .item("Replace with Open Tabs…") { [unowned self] in workspace.replace(set) },
                    .item("Rename…") { [unowned self] in workspace.rename(set) }, .line,
                    .item("Delete…") { [unowned self] in workspace.delete(set) },
                ] }
            }
        }
        func drawWeb() {
            let apps = workspace.webApps
            heading("Web apps") { [unowned self] in used(); workspace.showWebApps() }
            if apps.saved.isEmpty { note("Save pages your devices serve, to open them in one press.") }
            for one in apps.saved {
                let tunnel = apps.tunnel(one), open: @MainActor () -> Void = { apps.open(one); used() }
                var sides: [Door] = []
                if let tunnel { sides.append(("Close", "Close the connection. The app itself goes on there.", { apps.stop(tunnel) })) } else if isRoomy { sides.append(("Open", "Open it in your browser", open)) }
                item("web-browser-symbolic", one.name, apps.words(one), sides: sides, open) { [
                    .item("Open") { apps.open(one) },
                    tunnel.map { tunnel in .item("Close") { apps.stop(tunnel) } } ?? .line,
                    .item("Rename…") { [unowned self] in workspace.rename(one) }, .line,
                    .item("Remove…") { [unowned self] in workspace.delete(one) },
                ] }
            }
        }
        func drawHosts() {
        heading("Hosts") { [unowned self] in edit(host: nil) }
        if workspace.hosts.isEmpty { note("Save other computers you connect to.") }
        for host in workspace.hosts {
            let browse: @MainActor () -> Void = { [unowned self] in workspace.openFiles(.device(SSHTarget(host), name: host.name)); used() }
            var sides: [Door] = [("Terminal", "Open a terminal on it", { [unowned self] in workspace.open(host); used() }), ("Files", "Browse its files", browse)]
            if isRoomy { sides.append(webDoor(workspace.machine(host))) }
            item("network-server-symbolic", host.name, SSHTarget(host).label, trouble: workspace.trouble(host), sides: sides, { [unowned self] in workspace.open(host); used() }) { [
                .item("Open Terminal") { [unowned self] in workspace.open(host) },
                .item("Browse Files", browse),
                .item("Web Apps…") { [unowned self] in workspace.showWebApps(workspace.machine(host)) },
                .item("Device Health…") { [unowned self] in workspace.showHealth() },
                .item("Edit…") { [unowned self] in edit(host: host) }, .line,
                .item("Delete…") { [unowned self] in confirm("Delete “\(host.name)”?", "Only the saved entry goes. Nothing changes on that computer.", yes: "Delete") { [unowned self] in workspace.delete(host) } },
            ] }
        }
        }
        func drawSnippets() {
        heading("Snippets") { [unowned self] in edit(snippet: nil) }
        if workspace.snippets.isEmpty { note("Keep commands you use often.") }
        for snippet in workspace.snippets {
            var sides: [Door] = [("Edit", "Change this snippet", { [unowned self] in edit(snippet: snippet) })]
            if isRoomy { sides.insert(("Run on…", "Run it on several devices at once", { [unowned self] in workspace.showRuns(snippet); used() }), at: 0) }
            item(snippet.runs ? "media-playback-start-symbolic" : "insert-text-symbolic", snippet.name, snippet.command.replacingOccurrences(of: "\n", with: " ⏎ "), sides: sides, { [unowned self] in workspace.use(snippet); focusTerminal(); used() }) { [
                .item("Run on Several Devices…") { [unowned self] in workspace.showRuns(snippet) },
                .item("Edit…") { [unowned self] in edit(snippet: snippet) },
                .item("Delete…") { [unowned self] in confirm("Delete “\(snippet.name)”?", "This can't be undone.", yes: "Delete") { [unowned self] in workspace.delete(snippet) } },
            ] }
        }
        // A roomy list has it on every row.
        if !isRoomy, !workspace.snippets.isEmpty {
            let runs: @MainActor () -> Void = { [unowned self] in workspace.showRuns(); used() }
            item("view-dual-symbolic", "Run on Several Devices", "See each result side by side", sides: [], runs) { [.item("Open", runs)] }
        }
        }
    }

    // MARK: Notes

    /// `Code` in its own font, and nothing else: an AI's words can't make links here.
    private func written(_ text: String) -> String {
        let parts = text.components(separatedBy: "`")
        return parts.enumerated().map { index, part in
            index % 2 == 1 ? index < parts.count - 1 ? "<tt>\(escaped(part))</tt>" : "`" + escaped(part) : escaped(part)
        }.joined()
    }

    private func drawNotes(_ session: Session) {
        empty(notes)
        let now = session.notes, current = now.steps.first { $0.status == .running }?.id ?? now.steps.first { $0.status == .todo }?.id
        func mode(_ title: String, _ mode: AIMode) -> Widget {
            let part = grows(button(title, mode == .run ? "run" : "recommend") { [unowned self] in
                guard mode != session.mode else { return }
                guard mode == .run else { session.mode = .recommend; return }
                confirm("Let AIs run commands in “\(session.title)”?", "They can run anything you could here, without asking first. Umbra still shows every command in the notes. Switch back or press Stop at any time.", yes: "Allow") { session.mode = .run }
            })
            gtk_widget_set_focus_on_click(part, 0)
            return session.mode == mode ? styled(part, "on") : part
        }
        let modes = styled(row(2, mode("Recommend", .recommend), mode("Run", .run)), "modes")
        gtk_box_set_homogeneous(the(modes), 1)
        let relink = button("Relink", "plain", "compact") { [unowned self] in workspace.relink(session) }, detach = button("Detach", "plain", "compact") { session.stopSharing() }
        gtk_widget_set_sensitive(relink, session.canRelink ? 1 : 0)
        gtk_widget_set_tooltip_text(relink, "Connect to it again and tell it how to use this terminal, if something's wrong")
        gtk_widget_set_tooltip_text(detach, "Forget this Claude session here")
        let hide = icon("sidebar-show-right-symbolic", workspace.settings.tip("Hide the notes", .notes)) { [unowned self] in showsNotes = false }
        add(pads(column(10,
            row(6, grows(label(session.suggestedBy != nil ? "From another app" : now.author.isEmpty ? session.openedBy ?? "Notes" : "Notes from \(now.author)", "title")), hide),
            session.isShared ? modes : nil,
            session.attachedWords.map { label($0, wraps: true) },
            session.attachedWords == nil ? nil : row(8, session.attached?.told == .failed ? button("Tell It Again", "plain", "compact") { [unowned self] in workspace.tellAgain(session) } : nil, relink, session.attached == nil ? detach : nil),
            session.suggestedSource.map { label($0, wraps: true) },
            label(session.notesWords, "muted", "detail", wraps: true)), 14, 9), to: notes)
        add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: notes)
        let list = pads(column(0), 14)
        if now.summary.isEmpty && now.steps.isEmpty { add(label(session.emptyNotes, "muted", wraps: true), to: list) }
        if !now.summary.isEmpty {
            let summary = label(written(now.summary), wraps: true, selectable: true, markup: true)
            gtk_widget_set_margin_bottom(summary, 16)
            add(summary, to: list)
        }
        for (index, step) in now.steps.enumerated() { add(line(step, session, isNow: step.id == current, isLast: index == now.steps.count - 1), to: list) }
        add(grows(scrolls(list), down: true), to: notes)
    }

    /// One step on the path, which is lit as far as you've come.
    private func line(_ step: Step, _ session: Session, isNow: Bool, isLast: Bool) -> Widget {
        let isBehind = ![.todo, .running].contains(step.status), key = session.id + step.id
        let (look, says): (String, String) = switch step.status {
        case .todo: isNow ? ("now", "Next") : ("later", "Later")
        case .running: ("now", "Running")
        case .ran: ((step.code ?? 0) == 0 ? "ran" : "gave-code", step.ranWords)
        case .done: ("done", "Done")
        case .failed: ("failed", "Failed")
        case .skipped: ("skipped", "Skipped")
        }
        let mark = styled(row(0, ["done", "failed"].contains(look) ? grows(gtk_image_new_from_icon_name(look == "done" ? "object-select-symbolic" : "window-close-symbolic")!) : nil), "mark", look)
        gtk_widget_set_halign(mark, GTK_ALIGN_CENTER)
        gtk_widget_set_tooltip_text(mark, says)
        let rail = column(3, mark)
        gtk_widget_set_size_request(rail, 16, -1)
        if !isLast {
            let path = grows(styled(row(), "path", isBehind ? "lit" : "ahead"), across: false, down: true)
            gtk_widget_set_halign(path, GTK_ALIGN_CENTER)
            add(path, to: rail)
        }
        let content: Widget
        if isNow || opened.contains(key) {
            let running = step.status == .running
            let run = running ? styled(label(step.byAI ? "Running, started by the AI" : "Running", "detail"), "ai") : button(isBehind ? "Run Again" : "Run", isNow ? "main" : "plain", "compact") { [unowned self] in self.run(step, session) }
            content = column(7,
                styled(label(step.command, "code", wraps: true, selectable: true), "command"),
                step.risk.map { label("⚠ \($0)", "warning", "detail") },
                step.why.isEmpty ? nil : label(written(step.why), "muted", "detail", wraps: true, selectable: true, markup: true),
                row(6, run, button("Copy", "plain", "compact") { [unowned self] in copyText(step.command, from: window) }, grows(row()),
                    step.status == .todo ? button("Skip", "flat", "compact") { session.setStatus(step: step.id, .skipped) } : nil))
        } else {
            let command = label(step.command.replacingOccurrences(of: "\n", with: " ⏎ "), "code", isBehind ? "muted" : "lit", step.status == .skipped ? "struck" : "plain")
            let why = step.why.isEmpty ? nil : label(written(step.why), "muted", "detail", wraps: true, markup: true)
            content = pressable(column(2, row(6, command, step.risk != nil && !isBehind ? label("⚠", "warning") : nil), why), "flat", "step") { [unowned self] in opened.insert(key); workspaceChanged() }
            gtk_widget_set_tooltip_text(content, "Show this step")
        }
        if !isLast { gtk_widget_set_margin_bottom(content, 16) }
        // Said here, or the parts that stretch inside would stretch the whole list.
        for (part, across) in [(rail, 0), (content, 1)] { gtk_widget_set_hexpand(part, gint(across)); gtk_widget_set_vexpand(part, 0) }
        let whole = row(10, rail, content)
        gtk_widget_set_vexpand(whole, 0)
        return whole
    }

    private func run(_ step: Step, _ session: Session) {
        do { try session.run(step: step.id) } catch Session.RunProblem.busy {
            confirm("Another program is running", "“\(step.command)” would be typed into it, not run by your shell.", yes: "Type It Anyway") { try? session.run(step: step.id, anyway: true) }
        } catch { tell("Umbra couldn't run that", error.localizedDescription) }
        focusTerminal()
    }

    // MARK: Palette and find

    func showPalette(_ page: Palette.Page = .home) {
        if palette != nil { return hidePalette() }
        let new = Palette(self, page)
        palette = new
        gtk_overlay_add_overlay(the(overlay), new.dim)
        if theme.layout == .hop {
            // Over the dimmed window, not under it.
            g_object_ref(island)
            gtk_overlay_remove_overlay(the(overlay), island)
            gtk_overlay_add_overlay(the(overlay), island)
            g_object_unref(island)
            add(new.root, to: island)
            gtk_widget_add_css_class(island, "open")
            placeIsland()
        } else { gtk_overlay_add_overlay(the(overlay), new.root) }
        gtk_widget_grab_focus(new.entry)
    }

    func hidePalette() {
        guard let old = palette else { return }
        palette = nil
        gtk_widget_remove_css_class(island, "open")
        placeIsland()
        Main.after(0) { [weak self] in
            guard let self, !isGone else { return }
            if gtk_widget_get_parent(old.root) == island { gtk_box_remove(the(island), old.root) } else { gtk_overlay_remove_overlay(the(overlay), old.root) }
            gtk_overlay_remove_overlay(the(overlay), old.dim)
            focusTerminal()
        }
    }

    func showFind() {
        guard workspace.session != nil || workspace.document?.isOpen == true else { return }
        if finder != nil { return hideFind() }
        let entry = gtk_search_entry_new()!
        func go(_ back: Bool, typing: Bool = false) {
            if let editor { return editor.find(text(of: entry), back: back, typing: typing) }
            guard let pane = workspace.session.flatMap({ panes[$0.id] }) else { return }
            if umbra_search(the(pane.terminal), text(of: entry)) != 0 { _ = back ? vte_terminal_search_find_previous(the(pane.terminal)) : vte_terminal_search_find_next(the(pane.terminal)) }
        }
        // In a terminal the latest is what matters. In a file, what comes next.
        let goes = editor == nil
        on(entry, "search-changed") { go(goes, typing: true) }
        on(entry, "activate") { go(goes) }
        on(entry, "previous-match") { go(true) }
        on(entry, "next-match") { go(false) }
        on(entry, "stop-search") { [unowned self] in hideFind() }
        let bar = styled(row(4, entry, icon("go-up-symbolic", goes ? "Earlier (Return)" : "Earlier") { go(true) }, icon("go-down-symbolic", goes ? "Later" : "Later (Return)") { go(false) }, icon("window-close-symbolic", "Close (Escape)") { [unowned self] in hideFind() }), "floating", "finder")
        gtk_widget_set_halign(bar, GTK_ALIGN_END)
        gtk_widget_set_valign(bar, GTK_ALIGN_START)
        gtk_overlay_add_overlay(the(overlay), pads(bar, 18, Look.topBar + (goes ? 8 : 62)))
        gtk_widget_grab_focus(entry)
        (finder, findsInFile) = (bar, !goes)
    }

    private func hideFind() {
        guard let old = finder else { return }
        finder = nil
        Main.after(0) { [weak self] in if let self, !isGone { gtk_overlay_remove_overlay(the(overlay), old); focusTerminal() } }
    }

    // MARK: Keys

    /// Whether it was for Umbra. Otherwise the terminal gets it.
    private func press(_ key: guint, _ state: guint) -> Bool {
        if palette != nil { return palette!.press(Int32(gdk_keyval_to_lower(key))) }
        guard let keys = Keys(key, state) else { return false }
        let pane = workspace.session.flatMap { panes[$0.id] }.flatMap { gtk_window_get_focus(the(window)) == $0.terminal ? $0 : nil }
        switch (keys.held, keys.key) {
        case ([.control, .shift], "c"): guard let pane else { return false }; vte_terminal_copy_clipboard_format(the(pane.terminal), VTE_FORMAT_TEXT); return true
        case ([.control, .shift], "v"): guard let pane else { return false }; vte_terminal_paste_clipboard(the(pane.terminal)); return true
        case (.control, "f"): guard editor != nil else { return false }; showFind(); return true
        case (.alt, _):
            if let number = Int(keys.key), number > 0 { workspace.select(number == 9 ? workspace.tabs.count - 1 : number - 1); return true }
        default: break
        }
        return workspace.settings.shortcut(on: keys).map { run($0, in: pane) } ?? false
    }

    /// `pane` is the terminal you're typing in, if you are. false when there's nothing to do it to.
    private func run(_ one: Shortcut, in pane: TerminalPane?) -> Bool {
        switch one {
        case .newTab: workspace.newTab()
        case .reopenTab: workspace.reopenTab()
        case .splitSide: workspace.split(.sideBySide)
        case .splitStacked: workspace.split(.stacked)
        case .close: workspace.close()
        case .closeTab: workspace.close(tab: workspace.selected)
        case .nextTab: workspace.selectNext(1)
        case .previousTab: workspace.selectNext(-1)
        case .nextSplit: guard pane != nil else { return false }; workspace.focusNext(1)
        case .previousSplit: guard pane != nil else { return false }; workspace.focusNext(-1)
        case .find: showFind()
        case .findNext, .findPrevious: return false
        case .previousCommand: guard pane != nil else { return false }; workspace.jump(-1)
        case .nextCommand: guard pane != nil else { return false }; workspace.jump(1)
        case .copyLastOutput: guard pane != nil else { return false }; workspace.copyLastOutput()
        case .clear: guard let pane else { return false }; vte_terminal_reset(the(pane.terminal), 0, 1); workspace.session?.send(Data([12]))
        case .palette: showPalette()
        case .allTerminals: showOverview()
        case .nextForYou: workspace.goToNext()
        case .history: showHistory()
        case .files: workspace.openFiles()
        case .saveFile: guard editor != nil else { return false }; workspace.document?.save()
        case .webApps: workspace.showWebApps()
        case .runs: workspace.showRuns()
        case .health: workspace.showHealth()
        case .newHost: edit(host: nil)
        case .saveTabs: workspace.saveSet()
        case .attachClaude: workspace.showClaude()
        case .shareAI: if let session = workspace.session { session.isShared ? session.stopSharing() : workspace.askToShare(session) }
        case .askHop: guard workspace.apps.contains(.hop) else { return false }; workspace.askHop()
        case .openInPerihelion: guard workspace.canOpenInPerihelion else { return false }; workspace.openInPerihelion()
        case .showErrors: guard workspace.canShowErrors else { return false }; workspace.showErrors()
        case .sidebar: workspace.settings.showsSidebar.toggle()
        case .notes: showsNotes.toggle()
        case .bigger: size(1)
        case .smaller: size(-1)
        case .actualSize: workspace.settings.fontSize = Preferences().fontSize
        case .settings: showSettings()
        }
        return true
    }

    private func size(_ step: Double) { workspace.settings.fontSize = min(40, max(6, workspace.settings.fontSize + step)) }

    // MARK: Asked by the workspace

    func showSettings(_ page: SettingsPage? = nil) {
        if let page { settingsPage = page }
        if settingsWindow == nil { settingsWindow = SettingsWindow(self) { [weak self] in self?.settingsWindow = nil } } else { settingsWindow?.show(settingsPage); settingsWindow?.present() }
    }
    func edit(host: SavedHost?) { HostEditor.show(self, host) }
    func edit(snippet: Snippet?) { SnippetEditor.show(self, snippet) }
    func fill(_ snippet: Snippet, yes: String, then: @escaping @MainActor (Snippet) -> Void) { FillDialog.show(self, snippet, yes, then) }
    private var openPages: [Page] { ([updatePage, newsPage, feedbackPage, webPage, claudePage, runsPage, overviewPage, historyPage, setupPage] as [Page?]).compactMap { $0 } }
    /// The window you're in, or a question could be hidden behind it.
    private var front: Widget { openPages.first { gtk_window_is_active(the($0.window)) != 0 }?.window ?? window }
    func tell(_ title: String, _ words: String) { ask(front, title, words, ["OK"]) { _ in } }
    func confirm(_ title: String, _ words: String, yes: String, then: @escaping @MainActor () -> Void) { ask(front, title, words, [yes, "Cancel"]) { if $0 == 0 { then() } } }
    func choose(_ title: String, _ words: String, _ buttons: [String], then: @escaping @MainActor (Int) -> Void) { ask(front, title, words, buttons, then) }
    func open(_ page: String) { umbra_open(the(window), workspace.address(for: page)) }
    func opens(scheme: String) -> Bool { umbra_takes(scheme) != 0 }
    var selection: String? { workspace.session.flatMap { panes[$0.id]?.selection } }
    func open(folder: String) { umbra_open_folder(the(window), folder) }
    func showUpdate() { if updatePage == nil { updatePage = UpdatePage(self) { [weak self] in self?.updatePage = nil } }; updatePage?.present() }
    func showSetup() { if setupPage == nil { setupPage = SetupPage(self) { [weak self] in self?.setupPage = nil } }; setupPage?.present() }
    func showNews() { if newsPage == nil { newsPage = NewsPage(self) { [weak self] in self?.newsPage = nil } }; newsPage?.present() }
    func showFeedback(crashed: Bool) {
        // About a crash, one that says so.
        if feedbackPage != nil, feedbackPage?.hasCrashed != crashed { feedbackPage?.close() }
        if feedbackPage == nil { feedbackPage = FeedbackPage(self, crashed: crashed) { [weak self] in self?.feedbackPage = nil } }
        feedbackPage?.present()
    }

    func showClaude() { if claudePage == nil { claudePage = ClaudePage(self) { [weak self] in self?.claudePage = nil } }; claudePage?.present() }
    func showWebApps() { if webPage == nil { webPage = WebAppsPage(self) { [weak self] in self?.webPage = nil } }; webPage?.present() }
    func showOverview() { if overviewPage == nil { overviewPage = OverviewPage(self) { [weak self] in self?.overviewPage = nil } }; overviewPage?.present(); workspace.readBranches() }
    var showsOverview: Bool { overviewPage != nil }
    func showHistory() { if historyPage == nil { historyPage = HistoryPage(self) { [weak self] in self?.historyPage = nil } }; historyPage?.present() }
    func comeForward() { present(); focusTerminal() }
    func showDropDown(_ isShown: Bool) {
        guard isShown else { dropDown?.hide(); return }
        if dropDown == nil { dropDown = DropDown(self) }
        dropDown?.show()
    }
    var isDropDownInFront: Bool { dropDown?.isInFront == true }
    func showHealth() { if healthPage == nil { healthPage = HealthPage(self) { [weak self] in self?.healthPage = nil } }; healthPage?.present() }
    func showRuns() { if runsPage == nil { runsPage = RunsPage(self) { [weak self] in self?.runsPage = nil } }; runsPage?.present() }

    func pickFile(saving name: String?, in folder: String, then: @escaping @MainActor (String) -> Void) {
        final class Answer { let run: @MainActor (String) -> Void; init(_ run: @escaping @MainActor (String) -> Void) { self.run = run } }
        umbra_pick(the(window), name == nil ? "Restore from Backup" : "Back Up Settings", name, folder, { data, path, _ in
            let path = path.map { String(cString: $0) } ?? "", answer = Unmanaged<Answer>.fromOpaque(data!).takeRetainedValue()
            MainActor.assumeIsolated { if !path.isEmpty { answer.run(path) } }
        }, Unmanaged.passRetained(Answer(then)).toOpaque())
    }
    func closeWindow() { agreed = true; gtk_window_close(the(window)) }

    func askText(_ title: String, _ words: String, _ start: String, then: @escaping @MainActor (String) -> Void) {
        let entry = gtk_entry_new()!
        set(entry, start)
        dialog(title, [words.isEmpty ? nil : label(words, "muted", wraps: true), entry], yes: "OK") { then(text(of: entry)); return nil }
        gtk_widget_grab_focus(entry)
    }

    /// A small window with Cancel and one other button. `save` answers with what's wrong, or nil when done.
    func dialog(_ title: String, _ parts: [Widget?], yes: String, save: @escaping @MainActor () -> String?) {
        let box = gtk_window_new()!
        gtk_window_set_title(the(box), title)
        gtk_window_set_titlebar(the(box), gtk_header_bar_new())
        gtk_window_set_transient_for(the(box), the(front))
        gtk_window_set_modal(the(box), 1)
        gtk_window_set_resizable(the(box), 0)
        let problem = label("", "bad", wraps: true)
        gtk_widget_set_visible(problem, 0)
        let accept = button(yes, "main") {
            guard let wrong = save() else { return gtk_window_destroy(the(box)) }
            gtk_label_set_text(the(problem), wrong)
            gtk_widget_set_visible(problem, 1)
        }
        let all = pads(column(12), 20)
        gtk_widget_set_size_request(all, 420, -1)
        for part in parts { if let part { add(part, to: all) } }
        add(problem, to: all)
        add(row(8, grows(row()), button("Cancel", "plain") { gtk_window_destroy(the(box)) }, accept), to: all)
        gtk_window_set_child(the(box), all)
        gtk_window_set_default_widget(the(box), accept)
        func enter(_ widget: Widget) {
            if g_type_check_instance_is_a(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self), gtk_entry_get_type()) != 0 { gtk_entry_set_activates_default(the(widget), 1) }
            var child = gtk_widget_get_first_child(widget)
            while let one = child { enter(one); child = gtk_widget_get_next_sibling(one) }
        }
        enter(all)
        let keys = gtk_shortcut_controller_new()!
        gtk_shortcut_controller_add_shortcut(keys, gtk_shortcut_new(gtk_keyval_trigger_new(guint(GDK_KEY_Escape), GdkModifierType(rawValue: 0)), gtk_named_action_new("window.close")))
        gtk_widget_add_controller(box, keys)
        gtk_window_present(the(box))
    }

    /// Nothing is drawn after this. The workspace itself ends when the app does, which saves the tabs.
    private func letGo() {
        guard !isGone else { return }
        isGone = true
        workspace.window = nil
        for page in openPages { page.close() }
        // Or it would keep the app open without its window.
        if let dropDown { dropDown.letGo(); gtk_window_destroy(the(dropDown.window)) }
        dropDown = nil
        for pane in panes.values { pane.drop() }
        panes = [:]
    }

    fileprivate func mayClose() -> Bool {
        guard !agreed, let leaving = workspace.leaving else { letGo(); return true }
        confirm("Close Umbra?", leaving, yes: "Close") { [unowned self] in closeWindow() }
        return false
    }
}

/// The window's close button asks first when something is running.
@MainActor private func g_signal_connect_close(_ window: Widget, _ owner: AppWindow) {
    let ask: @convention(c) (gpointer?, gpointer?) -> gboolean = { _, data in
        MainActor.assumeIsolated { Unmanaged<AppWindow>.fromOpaque(data!).takeUnretainedValue().mayClose() ? 0 : 1 }
    }
    g_signal_connect_data(window, "close-request", unsafeBitCast(ask, to: GCallback.self), Unmanaged.passUnretained(owner).toOpaque(), nil, GConnectFlags(rawValue: 0))
}
