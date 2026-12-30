import CGtk
import Foundation
import UmbraCore

/// Every open terminal: what it's doing, and where.
@MainActor final class OverviewPage: Page {
    private unowned let owner: AppWindow
    private let words = label("", "muted"), list = column(2), next: Widget, reopen: Widget
    private var rows: [String: (title: Widget, doing: Widget, place: Widget, branch: Widget, state: Widget)] = [:], drawn = ""

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        next = button(Workspace.nextHelp, "main", "compact") { [unowned owner] in owner.workspace.goToNext() }
        reopen = button("Reopen Closed Tab", "plain", "compact") { [unowned owner] in owner.workspace.reopenTab(); owner.comeForward() }
        super.init("All Terminals", owner, width: 620, height: 500, closed: closed)
        gtk_widget_set_tooltip_text(next, "\(Workspace.nextHelp) (Ctrl+Shift+J)")
        gtk_widget_set_tooltip_text(reopen, "With a new shell (Ctrl+Shift+Z)")
        add(row(8, grows(words), next), to: body)
        add(grows(scrolls(list), down: true), to: body)
        add(row(8, button("Command History", "plain", "compact") { [unowned owner] in owner.showHistory() }, reopen), to: body)
        draw()
    }

    func draw() {
        let workspace = owner.workspace, all = workspace.glances
        gtk_label_set_text(the(words), Workspace.words(all))
        gtk_widget_set_sensitive(next, workspace.nextButton == nil ? 0 : 1)
        gtk_widget_set_sensitive(reopen, workspace.canReopen ? 1 : 0)
        // New rows only when there are other terminals, so a press isn't lost while a time counts up.
        let now = all.map { "\($0.id) \($0.isShared)" }.joined(separator: " ")
        if now != drawn {
            drawn = now
            empty(list)
            rows = [:]
            for one in all {
                let parts = (title: label("", "title"), doing: label(""), place: label("", "muted", "detail"), branch: label("", "muted", "detail"), state: label("", "detail"))
                gtk_label_set_ellipsize(the(parts.state), PANGO_ELLIPSIZE_NONE)
                gtk_label_set_ellipsize(the(parts.place), PANGO_ELLIPSIZE_MIDDLE)
                gtk_widget_set_tooltip_text(parts.branch, "Git branch")
                gtk_widget_set_valign(parts.state, GTK_ALIGN_CENTER)
                let picture = owner.picture(one.isShared ? nil : one.isRemote ? "network-server-symbolic" : "utilities-terminal-symbolic", 16, "accent")
                let open = pads(row(12, picture, grows(column(2, parts.title, parts.doing, row(12, parts.place, parts.branch))), parts.state), 4, 6)
                let id = one.id, press = pressable(open, "flat") { [unowned self] in owner.workspace.go(to: id) }
                gtk_widget_set_tooltip_text(press, "Go to it")
                add(press, to: list)
                rows[one.id] = parts
            }
        }
        for one in all {
            guard let parts = rows[one.id] else { continue }
            gtk_label_set_text(the(parts.title), one.title + (one.isInFront ? " (in front)" : ""))
            gtk_label_set_text(the(parts.doing), one.doing)
            gtk_label_set_text(the(parts.place), one.place)
            gtk_label_set_text(the(parts.branch), one.branch.map { "Branch: \($0)" } ?? "")
            gtk_label_set_text(the(parts.state), one.state.words)
            for name in ["wants", "wants-waiting", "wants-failed", "wants-finished", "muted", "accent"] { gtk_widget_remove_css_class(parts.state, name) }
            for name in one.state.attention.map({ ["wants", "wants-\($0)"] }) ?? [one.state == .working ? "accent" : "muted"] { gtk_widget_add_css_class(parts.state, name) }
        }
    }
}

/// Commands you've run, to find again.
@MainActor final class HistoryPage: Page {
    private unowned let owner: AppWindow
    private let off = column(10), top = row(8), entry = gtk_entry_new()!, choosers = row(8), list = column(0), hint = label("", "muted", "detail", wraps: true), goes = label("", "muted", "detail"), foot = row(8), middle: Widget
    private var device: String?, folder: String?, drawn: [String: String] = [:]

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        middle = grows(scrolls(list), down: true)
        super.init("Command History", owner, width: 720, height: 540, closed: closed)
        for part in [label("Umbra isn't keeping your commands", "title"), label(Workspace.historyWords, "muted", wraps: true)] { add(part, to: off) }
        let start = button("Keep a History", "main", "compact") { [unowned owner] in owner.workspace.settings.keepsHistory = true }
        gtk_widget_set_halign(start, GTK_ALIGN_START)
        add(start, to: off)
        gtk_entry_set_placeholder_text(the(entry), "Search your commands")
        umbra_call(entry, "Search your commands")
        on(entry, "changed") { [unowned self] in draw() }
        for part in [grows(entry), choosers] { add(part, to: top) }
        for part in [off, top, middle, hint, foot] { add(part, to: body) }
        draw()
        gtk_widget_grab_focus(entry)
    }

    private func when(_ part: String, _ now: String, _ draw: () -> Void) { if drawn[part] != now { drawn[part] = now; draw() } }

    func draw() {
        let workspace = owner.workspace, history = workspace.history, isOn = workspace.settings.keepsHistory, shows = isOn || !history.all.isEmpty
        gtk_widget_set_visible(off, isOn ? 0 : 1)
        for part in [top, middle, foot] { gtk_widget_set_visible(part, shows ? 1 : 0) }
        gtk_label_set_text(the(hint), workspace.historyHint ?? "")
        gtk_widget_set_visible(hint, shows && workspace.historyHint != nil ? 1 : 0)
        gtk_label_set_text(the(goes), workspace.runsIn.map { "Run goes to \($0)" } ?? "Go to a terminal to run one")
        guard shows else { return }
        let devices = history.devices, folders = history.folders(on: device)
        when("choosers", "\(devices) \(folders) \(device ?? "-") \(folder ?? "-")") {
            empty(choosers)
            @MainActor func chooser(_ all: String, _ choices: [CommandHistory.Choice], _ chosen: String?, _ pick: @escaping @MainActor (String?) -> Void) {
                let name = choices.first { $0.id == chosen }?.name ?? all
                add(styled(menuButton(name.count > 26 ? "…" + name.suffix(25) : name, [.choice(all, chosen == nil) { pick(nil) }] + choices.map { one in .choice(one.name, one.id == chosen) { pick(one.id) } }), "picker"), to: choosers)
            }
            // Not from inside the menu that's going.
            chooser("Any device", devices, device) { [unowned self] one in Main.run { [weak self] in self?.device = one; self?.folder = nil; self?.draw() } }
            chooser("Any folder", folders, folder) { [unowned self] one in Main.run { [weak self] in self?.folder = one; self?.draw() } }
        }
        let found = history.find(text(of: entry), device: device, folder: folder), canRun = workspace.session != nil
        when("list", "\(canRun) \(history.all.isEmpty) " + found.map { "\($0.id) \($0.words)" }.joined(separator: "\n")) {
            empty(list)
            for one in found {
                let words = grows(column(2, label(one.command, "code"), label(one.words, one.hasFailed ? "bad" : "muted", "detail")))
                gtk_widget_set_tooltip_text(words, one.command)
                let copy = button("Copy", "plain", "compact") { [unowned self] in owner.copy(one.command) }
                let run = button("Run", "plain", "compact") { [unowned self] in owner.workspace.run(one) }
                gtk_widget_set_sensitive(run, canRun && !one.isPartial ? 1 : 0)
                gtk_widget_set_tooltip_text(run, one.isPartial ? "Umbra hid a secret in it, so it can't run as it is" : "Run it in the terminal in front")
                let forget = button("Forget", "plain", "compact") { [unowned self] in owner.workspace.history.remove(one) }
                gtk_widget_set_tooltip_text(forget, "Remove it from the history")
                for part in [copy, run, forget] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
                add(pads(row(6, words, copy, run, forget), 2, 6), to: list)
                add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: list)
            }
            if found.isEmpty { add(pads(label(history.all.isEmpty ? "Nothing yet. Commands you run from now on show here." : "Nothing matches.", "muted"), 12), to: list) }
        }
        when("foot", "\(isOn) \(history.all.isEmpty)") {
            if gtk_widget_get_parent(goes) == nil { add(grows(goes), to: foot) }
            while let last = gtk_widget_get_last_child(foot), last != goes { gtk_box_remove(the(foot), last) }
            if isOn { add(button("Stop Keeping", "plain", "compact") { [unowned owner] in owner.workspace.settings.keepsHistory = false }, to: foot) }
            let clear = button("Clear…", "plain", "compact") { [unowned owner] in owner.workspace.clearHistory() }
            gtk_widget_set_sensitive(clear, history.all.isEmpty ? 0 : 1)
            add(clear, to: foot)
        }
    }
}

/// The terminal that comes over other apps. Wayland lets no app choose its window's place or take a key for itself, so Ubuntu does both.
@MainActor final class DropDown {
    let window = gtk_window_new()!
    private unowned let owner: AppWindow
    private let holder = row(0)
    private var shown: String?

    init(_ owner: AppWindow) {
        self.owner = owner
        gtk_window_set_title(the(window), "Drop-Down Terminal")
        gtk_window_set_application(the(window), owner.app)
        gtk_window_set_decorated(the(window), 0)
        var size = GdkRectangle(x: 0, y: 0, width: 1200, height: 800)
        if let screens = gdk_display_get_monitors(gtk_widget_get_display(window)), let first = g_list_model_get_item(screens, 0) { gdk_monitor_get_geometry(OpaquePointer(first), &size); g_object_unref(first) }
        gtk_window_set_default_size(the(window), size.width, max(260, size.height * 45 / 100))
        let hide = button("Hide", "plain", "compact") { [unowned self] in self.hide() }, move = button("Move to a Tab", "plain", "compact") { [unowned owner] in owner.workspace.moveDropDownToTab() }
        gtk_widget_set_tooltip_text(hide, "It goes on running")
        gtk_widget_set_tooltip_text(move, "Keep it in Umbra's window")
        gtk_window_set_child(the(window), styled(column(0, grows(holder, down: true), pads(row(8, grows(label("Drop-Down Terminal", "muted")), move, hide), 10, 6)), "frame"))
        gtk_window_set_hide_on_close(the(window), 1)
        umbra_on_key(window, { data, key, state in MainActor.assumeIsolated { Unmanaged<DropDown>.fromOpaque(data!).takeUnretainedValue().press(key, state) ? 1 : 0 } }, Unmanaged.passUnretained(self).toOpaque())
        on(window, "notify::is-active") { [weak self] in self?.owner.workspace.looked() }
    }

    var isShown: Bool { gtk_widget_get_visible(window) != 0 }
    var isInFront: Bool { isShown && gtk_window_is_active(the(window)) != 0 }

    func show() {
        let session = owner.workspace.dropDownSession(), pane = owner.pane(session)
        if shown != session.id {
            letGo()
            shown = session.id
            add(grows(pane.root, down: true), to: holder)
        }
        gtk_window_present(the(window))
        gtk_widget_grab_focus(pane.terminal)
    }
    /// The terminal may have ended, or moved to a tab.
    func hide() {
        gtk_widget_set_visible(window, 0)
        if owner.workspace.dropDown?.id != shown { letGo() }
    }
    func letGo() { empty(holder); shown = nil }

    private func press(_ key: guint, _ state: guint) -> Bool {
        guard state & GDK_CONTROL_MASK.rawValue != 0, state & GDK_SHIFT_MASK.rawValue != 0, state & GDK_ALT_MASK.rawValue == 0, let session = owner.workspace.dropDown else { return false }
        let terminal = owner.pane(session).terminal
        switch Int32(gdk_keyval_to_lower(key)) {
        case GDK_KEY_c: vte_terminal_copy_clipboard_format(the(terminal), VTE_FORMAT_TEXT)
        case GDK_KEY_v: vte_terminal_paste_clipboard(the(terminal))
        case GDK_KEY_w: hide()
        default: return false
        }
        return true
    }
}
