import CGtk
import Foundation
import UmbraCore

/// One terminal on screen. It's kept while its tab is out of sight, so nothing is redrawn or lost.
@MainActor final class TerminalPane {
    let root = column(0), terminal = vte_terminal_new()!
    private let session: Session
    private unowned let owner: AppWindow
    private let banner = row(8)
    private var look = "", bannerNow = "", grid = (0, 0)
    private var gone = false

    init(_ session: Session, _ owner: AppWindow) {
        self.session = session
        self.owner = owner
        g_object_ref_sink(root)
        _ = styled(root, "panel")
        gtk_widget_set_overflow(root, GTK_OVERFLOW_HIDDEN)
        add(styled(banner, "pane-header"), to: root)
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        vte_terminal_set_scrollback_lines(vte, 10000)
        vte_terminal_set_scroll_on_output(vte, 0)
        vte_terminal_set_scroll_on_keystroke(vte, 1)
        vte_terminal_set_mouse_autohide(vte, 1)
        umbra_find_links(vte)
        gtk_widget_add_css_class(terminal, "terminal")
        // The empty layer on top only tells when the size changes, which VTE itself doesn't.
        let layers = grows(gtk_overlay_new()!, down: true), measure = gtk_drawing_area_new()!
        let scroller = scrolls(terminal)
        gtk_scrolled_window_set_propagate_natural_height(the(scroller), 0)
        gtk_widget_set_size_request(scroller, 80, 50)
        gtk_overlay_set_child(the(layers), scroller)
        gtk_overlay_add_overlay(the(layers), measure)
        gtk_widget_set_can_target(measure, 0)
        add(layers, to: root)
        on(measure, "resize") { [weak self] in self?.fitSoon() }
        umbra_on_commit(terminal, { data, text, size in
            guard let text else { return }
            let typed = Data(bytes: text, count: Int(size))
            MainActor.assumeIsolated { Unmanaged<TerminalPane>.fromOpaque(data!).takeUnretainedValue().session.send(typed) }
        }, Unmanaged.passRetained(self).toOpaque())
        on(terminal, "window-title-changed") { [weak self] in
            guard let self, let title = vte_terminal_get_window_title(the(terminal)) else { return }
            self.session.programTitle = String(String(cString: title).prefix(200))
        }
        let focus = gtk_event_controller_focus_new()!
        on(UnsafeMutableRawPointer(focus), "enter") { [weak self] in if let self { self.owner.workspace.focus(self.session.id) } }
        gtk_widget_add_controller(terminal, focus)
        onPress(terminal, control: true) { [weak self] x, y in self?.follow(x, y) }
        onMenu(terminal) { [weak self] in self?.menu() ?? [] }
    }

    func drop() { gone = true; session.output = nil; g_object_unref(root) }

    private func fitSoon() { Main.after(0.01) { [weak self] in self?.fit() } }

    private func fit() {
        guard !gone, gtk_widget_get_mapped(terminal) != 0, gtk_widget_get_width(terminal) > 40 else { return }
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        let now = (Int(vte_terminal_get_column_count(vte)), Int(vte_terminal_get_row_count(vte)))
        guard now != grid else { return }
        grid = now
        if session.output == nil {
            session.output = { [weak self] data in
                guard let self, !gone else { return }
                data.withUnsafeBytes { vte_terminal_feed(the(self.terminal), $0.bindMemory(to: CChar.self).baseAddress, gssize(data.count)) }
            }
        }
        session.appear(columns: now.0, rows: now.1)
    }

    /// Asks where a marked link really goes, since a program can show one address and link to another.
    private func follow(_ x: Double, _ y: Double) {
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        let marked = vte_terminal_check_hyperlink_at(vte, x, y), plain = marked == nil ? vte_terminal_check_match_at(vte, x, y, nil) : nil
        guard let found = marked ?? plain else { return }
        let address = String(cString: found)
        g_free(found)
        guard let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else { return }
        let window: UnsafeMutablePointer<GtkWindow> = the(owner.window)
        if marked != nil { owner.confirm("Open this link?", String(address.prefix(500)), yes: "Open") { umbra_open(window, address) } } else { umbra_open(window, address) }
    }

    private func menu() -> [MenuItem] {
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal), workspace = owner.workspace, session = session
        workspace.focus(session.id)
        var items: [MenuItem] = []
        if vte_terminal_get_has_selection(vte) != 0 { items.append(.item("Copy") { vte_terminal_copy_clipboard_format(vte, VTE_FORMAT_TEXT) }) }
        return items + [
            .item("Paste") { vte_terminal_paste_clipboard(vte) },
            .item("Select All") { vte_terminal_select_all(vte) }, .line,
            .item("Split Side by Side") { workspace.split(.sideBySide) },
            .item("Split Top and Bottom") { workspace.split(.stacked) }, .line,
            .item(session.isShared ? "Stop AI Access" : "Share with AIs…") { session.isShared ? session.stopSharing() : workspace.askToShare(session) },
            .item("Close") { workspace.focus(session.id); workspace.close() },
        ]
    }

    func mark(isFocused: Bool, isAlone: Bool, showsNotes: Bool) {
        let runs = session.isShared && session.mode == .run
        for (name, isOn) in [("focused", isFocused && !isAlone), ("shadow", !isFocused && !isAlone), ("runs", runs)] {
            if isOn { gtk_widget_add_css_class(root, name) } else { gtk_widget_remove_css_class(root, name) }
        }
        let now = "\(session.isShared) \(session.mode) \(isAlone) \(showsNotes) \(session.title)"
        guard now != bannerNow else { return }
        bannerNow = now
        gtk_widget_set_visible(banner, session.isShared || !isAlone ? 1 : 0)
        for (name, isOn) in [("shared", session.isShared), ("runs", runs)] {
            if isOn { gtk_widget_add_css_class(banner, name) } else { gtk_widget_remove_css_class(banner, name) }
        }
        empty(banner)
        guard session.isShared else { return add(grows(label(session.title, "muted")), to: banner) }
        add(label("✦", "ai"), to: banner)
        add(grows(label(runs ? "AIs can read this and run commands" : "AIs can read this", "ai")), to: banner)
        if !showsNotes { add(button("Notes", "flat", "compact") { [weak self] in self?.owner.openNotes() }, to: banner) }
        let stop = button("Stop", "flat", "compact") { [weak self] in self?.session.stopSharing() }
        gtk_widget_set_tooltip_text(stop, "AIs can no longer read it. A command an AI started is interrupted.")
        add(stop, to: banner)
        for child in [stop] { gtk_widget_set_valign(child, GTK_ALIGN_CENTER) }
    }

    func style(_ theme: Theme, _ settings: Preferences) {
        let now = "\(theme.name) \(settings.fontName) \(settings.fontSize)"
        guard now != look else { return }
        look = now
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        let font = pango_font_description_new()
        pango_font_description_set_family(font, settings.fontName.isEmpty ? "monospace" : settings.fontName)
        pango_font_description_set_absolute_size(font, settings.fontSize * Double(PANGO_SCALE))
        vte_terminal_set_font(vte, font)
        pango_font_description_free(font)
        var text = theme.text.native, back = theme.background.native, cursor = theme.accent.native, under = theme.onAccent.native, chosen = theme.selection.native
        vte_terminal_set_colors(vte, &text, &back, theme.ansi.map(\.native), 16)
        vte_terminal_set_color_cursor(vte, &cursor)
        vte_terminal_set_color_cursor_foreground(vte, &under)
        vte_terminal_set_color_highlight(vte, &chosen)
        vte_terminal_set_color_highlight_foreground(vte, &text)
        fitSoon()
    }
}
