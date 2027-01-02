import CGtk
import UmbraCore

/// The command palette. In the Hop layout it's the open island, with your tabs and places under the search until you type.
@MainActor final class Palette {
    enum Page: Int, CaseIterable { case home, places, snippets }
    let root = column(0), dim = styled(row(), "dim"), entry = gtk_entry_new()!
    private let list = column(1), tools = row(6)
    private let scroller: Widget
    private unowned let owner: AppWindow
    private let layout: Layout
    private var found: [Workspace.Action] = [], rows: [Widget] = []
    private var picked = 0, page = Page.home, shown = ""

    init(_ owner: AppWindow, _ start: Page) {
        page = start
        self.owner = owner
        layout = owner.theme.layout
        scroller = scrolls(pads(list, layout == .hop ? 0 : 6))
        // A short window has it nearer the top, and all of it.
        let top = min(layout == .eclipse ? 110 : 64, owner.height / 10)
        gtk_scrolled_window_set_max_content_height(the(scroller), gint(layout == .hop ? max(140, min(320, owner.height - 230)) : max(120, min(372, owner.height - top - 90))))
        gtk_scrolled_window_set_propagate_natural_height(the(scroller), 1)
        gtk_entry_set_placeholder_text(the(entry), "Search, or type user@host to connect")
        _ = styled(entry, "palette-entry")
        onPress(dim) { [unowned owner] _, _ in owner.hidePalette() }
        if layout == .hop {
            gtk_box_set_spacing(the(root), 10)
            gtk_box_set_spacing(the(list), 8)
            gtk_entry_set_icon_from_icon_name(the(entry), GTK_ENTRY_ICON_PRIMARY, "system-search-symbolic")
            for part in [entry, scroller, tools] { add(part, to: root) }
            gtk_box_set_homogeneous(the(tools), 1)
            gtk_widget_set_size_request(root, gint(Look.island) - 28, -1)
            _ = pads(root, 14)
            gtk_widget_set_margin_top(root, 4)
        } else {
            for part in [entry, gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, scroller] { add(part, to: root) }
            _ = styled(root, "floating")
            gtk_widget_set_size_request(root, layout == .eclipse ? 620 : 580, -1)
            gtk_widget_set_halign(root, GTK_ALIGN_CENTER)
            gtk_widget_set_valign(root, GTK_ALIGN_START)
            gtk_widget_set_margin_top(root, gint(top))
        }
        on(entry, "changed") { [unowned self] in picked = 0; fill() }
        on(entry, "activate") { [unowned self] in run(picked) }
        fill()
    }

    private func keys(_ words: String) -> Widget { let one = label(words, "muted", "detail"); gtk_label_set_ellipsize(the(one), PANGO_ELLIPSIZE_NONE); return one }

    private func fill() {
        let query = text(of: entry)
        if layout == .hop { drawTools(query) }
        guard layout != .hop || !query.isEmpty else { rows = []; found = []; shown = ""; return refresh() }
        shown = ""
        found = Array(owner.workspace.actions(query).prefix(60))
        empty(list)
        rows = found.enumerated().map { index, action in
            let tile = layout == .umbra ? nil : pictureTile(action.kind == .ai ? nil : action.icon, "little", index == picked)
            let item = pressable(row(12, tile, grows(label(action.title)), action.detail.isEmpty ? nil : label(action.detail, "muted", "detail"), action.keys.isEmpty ? nil : keys(action.keys)), "flat", "palette-item") { [unowned self] in run(index) }
            gtk_widget_set_focusable(item, 0)
            add(item, to: list)
            return item
        }
        if found.isEmpty { add(pads(label("Nothing matches “\(query)”.", "muted"), 12), to: list) }
        mark()
    }

    private func pictureTile(_ name: String?, _ size: String, _ isStrong: Bool) -> Widget {
        let inner = grows(owner.picture(name, size == "little" ? 14 : 16, "in-tile"), down: true)
        gtk_widget_set_halign(inner, GTK_ALIGN_CENTER)
        let tile = styled(row(0, inner), "picture", size, name == nil ? "by-ai" : "by-you", isStrong ? "strong" : "soft")
        gtk_widget_set_valign(tile, GTK_ALIGN_CENTER)
        // Or its middle would make it stretch.
        gtk_widget_set_hexpand(tile, 0)
        return tile
    }

    /// The island's pages show what's happening now, so they're drawn again when it changes.
    func refresh() {
        guard layout == .hop, text(of: entry).isEmpty else { return }
        let workspace = owner.workspace, done: @MainActor () -> Void = { [unowned owner] in owner.hidePalette() }
        let now = switch page {
        case .home: "home \(workspace.canReopen)" + workspace.tabs.indices.map { "\(owner.look($0)) \(workspace.status(workspace.tabs[$0]))" }.joined() + "\(workspace.sets)"
        case .places: "places \(workspace.devices) \(workspace.hosts) \(workspace.webApps.savedNow) \(workspace.troubles)"
        case .snippets: "snippets \(workspace.snippets)"
        }
        guard now != shown else { return }
        shown = now
        empty(list)
        switch page {
        case .home:
            let doors = row(8), settings = workspace.settings
            @MainActor func door(_ title: String, _ help: String, isOn: Bool = true, _ run: @escaping @MainActor () -> Void) {
                let one = button(title, "door", run: run)
                gtk_widget_set_tooltip_text(one, help)
                gtk_widget_set_focus_on_click(one, 0)
                gtk_widget_set_sensitive(one, isOn ? 1 : 0)
                add(one, to: doors)
            }
            door("All Terminals", settings.tip("What each is doing, and where", .allTerminals)) { [unowned owner] in done(); owner.showOverview() }
            door("Command History", settings.tip("Find a command and run it again", .history)) { [unowned owner] in done(); owner.showHistory() }
            door("Reopen Closed Tab", settings.tip("With a new shell", .reopenTab), isOn: workspace.canReopen) { done(); workspace.reopenTab() }
            add(doors, to: list)
            for index in workspace.tabs.indices {
                let look = owner.look(index), status = workspace.status(workspace.tabs[index])
                let title = label(look.title, "title")
                gtk_label_set_max_width_chars(the(title), 30)
                let words = grows(column(5, row(8, title, grows(label(status.words, "muted", "detail")))))
                gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
                if let part = status.progress { let bar = gtk_progress_bar_new()!; gtk_progress_bar_set_fraction(the(bar), part); add(bar, to: words) }
                let open = grows(pressable(row(12, pictureTile(look.icon, "large", look.isSelected), words), "flat", "card-open") { [unowned self] in workspace.select(index); done(); _ = self })
                let close = styled(icon("window-close-symbolic", "Close tab") { workspace.close(tab: index) }, "small")
                gtk_widget_set_valign(close, GTK_ALIGN_CENTER)
                let card = styled(row(0, open, close), "card")
                onMenu(card) { [unowned owner] in owner.tabMenu(index) }
                add(card, to: list)
            }
            let inside = column(0)
            owner.drawPlaces(inside, devices: false, hosts: false, web: false, snippets: false, isRoomy: true, used: done)
            add(inside, to: list)
        case .places, .snippets:
            let inside = column(0)
            owner.drawPlaces(inside, devices: page == .places, hosts: page == .places, web: page == .places, snippets: page == .snippets, sets: false, isRoomy: true, used: done)
            add(inside, to: list)
        }
    }

    private func drawTools(_ query: String) {
        empty(tools)
        func tool(_ name: String, _ title: String, _ goes: Page?, _ run: @escaping @MainActor () -> Void) {
            let words = label(title, "detail")
            gtk_label_set_xalign(the(words), 0.5)
            let inside = column(5, owner.picture(name, 17, "in-tool"), words)
            gtk_widget_set_valign(inside, GTK_ALIGN_CENTER)
            let one = pressable(inside, "flat", "tool", goes == page && query.isEmpty ? "on" : "off", run: run)
            gtk_widget_set_focus_on_click(one, 0)
            add(one, to: tools)
        }
        func turn(_ to: Page) -> @MainActor () -> Void { { [unowned self] in page = to; if query.isEmpty { fill() } else { set(entry, "") }; gtk_widget_grab_focus(entry) } }
        tool("view-paged-symbolic", "Open Tabs", .home, turn(.home))
        tool("network-server-symbolic", "Devices", .places, turn(.places))
        tool("insert-text-symbolic", "Snippets", .snippets, turn(.snippets))
        tool("folder-symbolic", "Files", nil) { [unowned owner] in owner.workspace.openFiles(); owner.hidePalette() }
        tool("emblem-system-symbolic", "Settings", nil) { [unowned owner] in owner.hidePalette(); owner.showSettings() }
    }

    private func mark() {
        for (index, item) in rows.enumerated() { if index == picked { gtk_widget_add_css_class(item, "picked") } else { gtk_widget_remove_css_class(item, "picked") } }
        guard rows.indices.contains(picked) else { return }
        let adjustment = gtk_scrolled_window_get_vadjustment(the(scroller)), height = layout == .umbra ? 31.0 : 41.0
        gtk_adjustment_clamp_page(adjustment, Double(picked) * height, Double(picked + 1) * height + 12)
    }

    /// Whether the key was for the list.
    func press(_ key: Int32) -> Bool {
        switch key {
        case GDK_KEY_Down: picked = max(0, min(rows.count - 1, picked + 1)); mark()
        case GDK_KEY_Up: picked = max(0, picked - 1); mark()
        case GDK_KEY_Escape: owner.hidePalette()
        default: return false
        }
        return true
    }

    private func run(_ index: Int) {
        guard found.indices.contains(index) else { return }
        let action = found[index]
        owner.hidePalette()
        action.run()
    }
}

extension Workspace.Action {
    private static let own = ["New Tab": "list-add", "Split Side by Side": "view-dual", "Split Top and Bottom": "view-dual", "Find in Terminal": "system-search", "Close Terminal": "window-close", "New Host": "network-server", "New Snippet": "document-new", "Settings": "emblem-system", "Hide Sidebar": "sidebar-show", "Show Sidebar": "sidebar-show"]
    var icon: String {
        let name = switch kind {
        case .command: Self.own[title] ?? "system-run"
        case .tab: "utilities-terminal"; case .host: "network-server"; case .files: "folder"; case .snippet: "insert-text"; case .look: "applications-graphics"; case .ai: "starred"; case .web: "web-browser"; case .tabs: "view-paged"
        }
        return name + "-symbolic"
    }
}
