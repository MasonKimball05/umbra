import CGtk
import Foundation
import UmbraCore

/// A window of its own beside the main one: an update, what's new, or a report.
@MainActor class Page {
    let window = gtk_window_new()!, body = pads(column(14), 20)

    init(_ title: String, _ owner: AppWindow, width: Int, height: Int, closed: @escaping @MainActor () -> Void) {
        gtk_window_set_title(the(window), title)
        gtk_window_set_titlebar(the(window), gtk_header_bar_new())
        gtk_window_set_transient_for(the(window), the(owner.window))
        gtk_window_set_destroy_with_parent(the(window), 1)
        gtk_window_set_default_size(the(window), gint(width), gint(height))
        gtk_window_set_child(the(window), body)
        on(window, "destroy", closed)
        let keys = gtk_shortcut_controller_new()!
        gtk_shortcut_controller_add_shortcut(keys, gtk_shortcut_new(gtk_keyval_trigger_new(guint(GDK_KEY_Escape), GdkModifierType(rawValue: 0)), gtk_named_action_new("window.close")))
        gtk_widget_add_controller(window, keys)
    }
    func present() { gtk_window_present(the(window)) }
    func close() { gtk_window_destroy(the(window)) }

    static func changes(_ lines: [String]) -> Widget {
        let all = column(7)
        for line in lines {
            let dot = label("•", "muted")
            gtk_widget_set_valign(dot, GTK_ALIGN_START)
            add(row(8, dot, grows(label(line, wraps: true))), to: all)
        }
        return all
    }
}

@MainActor final class UpdatePage: Page {
    private unowned let owner: AppWindow
    private let heading = label("", "heading-big"), about = label("", "muted"), list = column(0)
    private let bar = gtk_progress_bar_new()!, title = label(""), detail = label("", "muted", wraps: true), words = label("", wraps: true), buttons = row(8)
    private var drawn = ""

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        super.init("Umbra Update", owner, width: 540, height: 400, closed: closed)
        for part in [column(3, heading, about), grows(scrolls(list), down: true), column(6, bar, title, detail), words, buttons] { add(part, to: body) }
        draw()
    }

    func draw() {
        let updater = owner.workspace.updater
        guard let new = updater.release else { return Main.run { [weak self] in self?.close() } }
        let isComing = if case .downloading = updater.state { true } else { false }
        for part in [bar, title, detail] { gtk_widget_set_visible(part, isComing ? 1 : 0) }
        gtk_progress_bar_set_fraction(the(bar), updater.progress.fraction ?? 0)
        gtk_label_set_text(the(title), updater.progress.title)
        gtk_label_set_text(the(detail), updater.progress.detail)
        // The rest only when it's something else, so a button isn't replaced as you press it.
        let now = "\(updater.state) \(updater.progress.isPaused) \(updater.progress.canPause) \(updater.cost)"
        guard now != drawn else { return }
        drawn = now
        gtk_label_set_text(the(heading), "Umbra \(new.version)")
        gtk_label_set_text(the(about), "You have \(Umbra.version).")
        empty(list)
        add(Self.changes(new.changes), to: list)
        let problem = updater.problem
        var said = "", isBad = false
        switch updater.state {
        case .downloading: break
        case .stopped(_, let why): (said, isBad) = (why, true)
        case .installed: said = "It's installed. Restart Umbra to use it. \(updater.cost)"
        case .installing: said = "It's being installed in its own tab, where Ubuntu may ask for your password."
        default: said = problem ?? "When it's here, a tab opens where Ubuntu asks for your password."
        }
        gtk_label_set_text(the(words), said)
        gtk_widget_set_visible(words, said.isEmpty ? 0 : 1)
        if isBad { gtk_widget_add_css_class(words, "bad") } else { gtk_widget_remove_css_class(words, "bad") }
        empty(buttons)
        let gap = grows(row())
        func put(_ all: Widget...) { for one in all { add(one, to: buttons) } }
        let later = { [unowned self] in button("Later", "plain") { [unowned self] in close() } }
        switch updater.state {
        case .downloading:
            put(gap, button("Cancel Download", "plain") { updater.cancel() })
            if updater.progress.canPause { put(button(updater.progress.isPaused ? "Resume" : "Pause", "plain") { updater.pause() }) }
        case .installing: put(gap, button("Show the Tab", "main") { [unowned self] in updater.show(); close() })
        case .installed: put(gap, later(), button("Restart Now", "main") { updater.restart() })
        default:
            put(button("Skip This Version", "plain") { updater.skip() }, gap, later())
            if problem != nil { put(button("Open Release Page", "main") { [unowned self] in owner.open(new.page) }) } else {
                put(button(isBad ? "Try Again" : "Update", "main") { updater.install() })
            }
        }
    }
}

@MainActor final class NewsPage: Page {
    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        super.init("What's New in Umbra", owner, width: 540, height: 480, closed: closed)
        let all = column(20)
        if News.everything.isEmpty { add(label("This copy of Umbra came without its list of changes.", wraps: true), to: all) }
        for one in News.everything {
            add(column(9, row(8, label(one.version, "heading-big"), one.version == Umbra.version ? label("You have this one", "accent") : nil), Self.changes(one.changes)), to: all)
        }
        add(grows(scrolls(all), down: true), to: body)
        add(row(0, grows(row()), button("Close", "main") { [unowned self] in close() }), to: body)
    }
}

@MainActor final class FeedbackPage: Page {
    let hasCrashed: Bool

    init(_ owner: AppWindow, crashed: Bool, closed: @escaping @MainActor () -> Void) {
        hasCrashed = crashed
        super.init(crashed ? "Report a Crash" : "Send Feedback", owner, width: 580, height: 440, closed: closed)
        let details = owner.workspace.details
        let view = gtk_text_view_new()!, buffer = gtk_text_view_get_buffer(the(view))
        gtk_text_view_set_wrap_mode(the(view), GTK_WRAP_WORD_CHAR)
        gtk_text_view_set_accepts_tab(the(view), 0)
        umbra_call(view, "Your report")
        let box = styled(scrolls(pads(view, 6)), "field")
        gtk_widget_set_size_request(box, -1, 90)
        let shown = styled(scrolls(pads(label(details, "code", "detail", wraps: true, selectable: true), 8)), "command")
        gtk_widget_set_size_request(shown, -1, 130)
        gtk_widget_set_visible(shown, 0)
        let includes = gtk_check_button_new_with_label("Include technical details: versions, and recent errors and crashes")!
        gtk_check_button_set_active(the(includes), 1)
        var see: Widget!
        see = button("See Details", "plain", "compact") {
            let isOpen = gtk_widget_get_visible(shown) != 0
            gtk_widget_set_visible(shown, isOpen ? 0 : 1)
            gtk_button_set_label(the(see), isOpen ? "See Details" : "Hide Details")
        }
        let look = see!
        on(includes, "toggled") {
            let isOn = gtk_check_button_get_active(the(includes))
            gtk_widget_set_sensitive(look, isOn)
            if isOn == 0 { gtk_widget_set_visible(shown, 0); gtk_button_set_label(the(look), "See Details") }
        }
        func written() -> (title: String, body: String) {
            var from = GtkTextIter(), to = GtkTextIter()
            gtk_text_buffer_get_bounds(buffer, &from, &to)
            let words = gtk_text_buffer_get_text(buffer, &from, &to, 0), said = words.map { String(cString: $0) } ?? ""
            g_free(words)
            return (Feedback.title(said, crashed: crashed), Feedback.report(said, gtk_check_button_get_active(the(includes)) != 0 ? details : nil))
        }
        let copied = label("Copied", "muted")
        gtk_widget_set_visible(copied, 0)
        let copy = button("Copy Report", "plain") { [unowned self] in
            let all = written()
            copyText(all.title + "\n\n" + all.body, from: window)
            gtk_widget_set_visible(copied, 1)
            Main.after(2) { [weak self] in if self != nil { gtk_widget_set_visible(copied, 0) } }
        }
        let issue = button("Open GitHub Issue", "main") { [unowned owner] in let all = written(); owner.open(Feedback.issue(all.title, all.body)) }
        for part in [label(crashed ? "What were you doing when Umbra quit?" : "What went wrong, or what would you like?", "title"), grows(box, down: true), row(8, grows(includes), look), shown,
                     label("Umbra sends nothing itself. GitHub opens in your browser with this filled in, and you post it there, where anyone can read it. Nothing from your terminals is in the details.", "muted", "detail", wraps: true),
                     row(8, grows(row()), copied, copy, issue)] { add(part, to: body) }
        gtk_widget_grab_focus(view)
    }
}
