import CGtk
import Foundation
import UmbraCore

/// One terminal on screen. It's kept while its tab is out of sight, so nothing is redrawn or lost.
@MainActor final class TerminalPane: TerminalRows {
    let root = column(0), terminal = vte_terminal_new()!
    private let session: Session
    private unowned let owner: AppWindow
    private let banner = row(8)
    private var look = "", bannerNow = "", grid = (0, 0)
    private var gone = false
    private let margin = gtk_drawing_area_new()!
    private let marks = CommandMarks()
    private var good = RGB(0), bad = RGB(0)
    /// Output waits behind a marker until VTE has reached it, so the line it's on is known.
    private enum Piece { case output(Data), mark(CommandMark?) }
    private var waiting: [Piece] = [], isReaching = false, reaching: CommandMark?, reaches = 0
    /// Questions VTE hasn't answered yet.
    private var owed = 0
    /// VTE counts lines from the first there ever was, but scrolls from the oldest it still has. This is that one's number.
    private var oldest = 0, answer: Data?, hasMoved = false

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
        umbra_find_links(vte, !session.isRemote && owner.workspace.apps.contains(.perihelion) ? 1 : 0)
        gtk_widget_add_css_class(terminal, "terminal")
        // The empty layer on top only tells when the size changes, which VTE itself doesn't.
        let layers = grows(gtk_overlay_new()!, down: true), measure = margin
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
            MainActor.assumeIsolated { Unmanaged<TerminalPane>.fromOpaque(data!).takeUnretainedValue().typed(typed) }
        }, Unmanaged.passRetained(self).toOpaque())
        umbra_on_mark(terminal, { data, _, number in MainActor.assumeIsolated { Unmanaged<TerminalPane>.fromOpaque(data!).takeUnretainedValue().reached(Int(number)) } }, Unmanaged.passUnretained(self).toOpaque())
        umbra_on_draw(margin, { data, cairo in
            nonisolated(unsafe) let cairo = cairo
            MainActor.assumeIsolated { Unmanaged<TerminalPane>.fromOpaque(data!).takeUnretainedValue().draw(cairo) }
        }, Unmanaged.passUnretained(self).toOpaque())
        umbra_on_tip(terminal, { data, x, y in
            nonisolated(unsafe) var words: UnsafeMutablePointer<CChar>?
            MainActor.assumeIsolated { words = Unmanaged<TerminalPane>.fromOpaque(data!).takeUnretainedValue().tip(Double(x), Double(y)).map { strdup($0) } }
            return words
        }, Unmanaged.passUnretained(self).toOpaque())
        on(terminal, "contents-changed") { [weak self] in self?.redraw() }
        on(UnsafeMutableRawPointer(gtk_scrollable_get_vadjustment(OpaquePointer(terminal))), "value-changed") { [weak self] in self?.redraw() }
        on(terminal, "window-title-changed") { [weak self] in
            guard let self, let title = vte_terminal_get_window_title(the(terminal)) else { return }
            self.session.programTitle = String(String(cString: title).prefix(200))
        }
        let focus = gtk_event_controller_focus_new()!
        on(UnsafeMutableRawPointer(focus), "enter") { [weak self] in
            // Once another window of Umbra's closes, the one from before can get it for a moment, though its tab isn't the one in front any more.
            if let self, self.owner.workspace.tab?.split?.sessions.contains(self.session.id) == true { self.owner.workspace.focus(self.session.id) }
        }
        gtk_widget_add_controller(terminal, focus)
        onPress(terminal, control: true) { [weak self] x, y in self?.follow(x, y) }
        onMenu(terminal) { [weak self] in self?.menu() ?? [] }
    }

    func drop() { gone = true; session.output = nil; session.marked = nil; g_object_unref(root) }

    private func fitSoon() { Main.after(0.01) { [weak self] in self?.fit() } }

    private func fit() {
        guard !gone, gtk_widget_get_mapped(terminal) != 0, gtk_widget_get_width(terminal) > 40 else { return }
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        let now = (Int(vte_terminal_get_column_count(vte)), Int(vte_terminal_get_row_count(vte)))
        guard now != grid else { return }
        if grid.0 != now.0 { refit() }
        grid = now
        if session.output == nil {
            session.marked = { [weak self] in self?.waiting.append(.mark($0)); self?.pour() }
            session.output = { [weak self] in self?.waiting.append(.output($0)); self?.pour() }
        }
        session.appear(columns: now.0, rows: now.1)
    }

    private func feed(_ data: Data) { data.withUnsafeBytes { vte_terminal_feed(the(terminal), $0.bindMemory(to: CChar.self).baseAddress, gssize(data.count)) } }

    private func pour() {
        while !gone, !isReaching, !waiting.isEmpty {
            switch waiting.removeFirst() {
            case .output(let data): feed(data)
            case .mark(let mark):
                (isReaching, reaching, answer) = (true, mark, nil)
                reaches += 1
                owed += 1
                let now = reaches
                // Which line of the screen is this? The answer is the last one before the marker.
                feed(Data("\u{1b}[6n\u{1b}]666;vte.ext.umbra.mark=\(now)\u{1b}\\".utf8))
                // Should it never say, a missing mark is better than a stuck terminal.
                Main.after(3) { [weak self] in if let self, isReaching, reaches == now { isReaching = false; pour() } }
            }
        }
    }

    private func reached(_ number: Int) {
        owed = reaches - number
        // One that comes too late, as from a terminal that wasn't drawn for a while, isn't the next one's. Nor is it for the shell.
        guard isReaching, number == reaches else { answer = nil; return }
        let line = cursor
        if let answer, let row = Self.screenLine(answer) { oldest = max(0, line - (row - 1) - (kept - vte_terminal_get_row_count(the(terminal)))) }
        answer = nil
        if hasMoved { hasMoved = false; marks.refit(in: self) }
        if let reaching { marks.heed(reaching, at: line, in: self) }
        redraw()
        // Not from inside VTE's own work.
        Main.run { [weak self] in self?.isReaching = false; self?.pour() }
    }

    private static func screenLine(_ answer: Data) -> Int? {
        guard answer.starts(with: [27, 91]), answer.last == UInt8(ascii: "R") else { return nil }
        return String(decoding: answer.dropFirst(2).dropLast(), as: UTF8.self).split(separator: ";").first.flatMap { Int($0) }
    }

    /// Keys, and what VTE answers programs. Only the answer to Umbra's own question stays here.
    private func typed(_ data: Data) {
        guard owed > 0, Self.screenLine(data) != nil else { return session.send(data) }
        if let answer { session.send(answer) }
        answer = data
    }

    private var cursor: Int {
        var column = 0, line = 0
        vte_terminal_get_cursor_position(the(terminal), &column, &line)
        return line
    }
    private var kept: Int { Int(gtk_adjustment_get_upper(gtk_scrollable_get_vadjustment(OpaquePointer(terminal)))) }
    /// It moves on as old lines go.
    private var first: Int { oldest = max(oldest, cursor + 1 - kept); return oldest }

    // MARK: Marks

    var columns: Int { vte_terminal_get_column_count(the(terminal)) }
    private func text(_ rows: Range<Int>) -> String {
        guard let found = vte_terminal_get_text_range_format(the(terminal), VTE_FORMAT_TEXT, rows.lowerBound, 0, rows.upperBound, 0, nil) else { return "" }
        defer { g_free(found) }
        return String(cString: found)
    }
    func text(_ row: Int) -> String {
        let line = text(row..<row + 1).prefix { $0 != "\n" }
        return line.lastIndex { $0 != " " }.map { String(line[...$0]) } ?? ""
    }
    var all: (first: Int, lines: [String]) {
        let first = first
        return (first, (first..<first + kept).map { text($0) })
    }

    /// The first line in sight, which may be part of one, and how tall lines are.
    private var view: (top: Double, height: Double) { (Double(first) + gtk_adjustment_get_value(gtk_scrollable_get_vadjustment(OpaquePointer(terminal))), Double(vte_terminal_get_char_height(the(terminal)))) }
    private func redraw() { if !marks.entries.isEmpty { gtk_widget_queue_draw(margin) } }
    private func shown() -> [(entry: CommandMarks.Entry, y: Double)] {
        let (top, height) = view, first = Int(top)
        return marks.shown(first..<first + Int(vte_terminal_get_row_count(the(terminal))) + 1, in: self).map { ($0, 6 + (Double($0.row) - top) * height + (height - 8) / 2) }
    }

    private func draw(_ cairo: OpaquePointer?) {
        cairo_set_line_width(cairo, 1.6)
        cairo_set_line_cap(cairo, CAIRO_LINE_CAP_ROUND)
        cairo_set_line_join(cairo, CAIRO_LINE_JOIN_ROUND)
        for (entry, y) in shown() {
            let isBad = entry.code.map { $0 != 0 } ?? false, color = (isBad ? bad : good).native
            cairo_set_source_rgb(cairo, Double(color.red), Double(color.green), Double(color.blue))
            func line(_ points: [(Double, Double)]) { for (index, point) in points.enumerated() { if index == 0 { cairo_move_to(cairo, 5 + point.0, y + point.1) } else { cairo_line_to(cairo, 5 + point.0, y + point.1) } } }
            if isBad { line([(1, 1), (7, 7)]); line([(7, 1), (1, 7)]) } else { line([(0.5, 4.5), (3, 7), (7.5, 1.5)]) }
            cairo_stroke(cairo)
        }
    }

    private func tip(_ x: Double, _ y: Double) -> String? { x > 18 ? nil : shown().first { abs($0.y + 4 - y) < 9 }?.entry.tip }

    func jump(_ step: Int) {
        let place = gtk_scrollable_get_vadjustment(OpaquePointer(terminal))
        gtk_adjustment_set_value(place, Double((marks.next(step, from: Int(view.top.rounded()), in: self) ?? 1 << 30) - first))
        redraw()
    }

    private var refits = 0
    private func refit() {
        refits += 1
        let now = refits
        Main.after(0.25) { [weak self] in
            guard let self, !gone, refits == now else { return }
            // Only at a prompt is it sure that no program is halfway through saying something.
            hasMoved = true
            if session.state == .atPrompt { waiting.append(.mark(nil)); pour() }
        }
    }

    /// Asks where a marked link really goes, since a program can show one address and link to another.
    private func follow(_ x: Double, _ y: Double) {
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal)
        let marked = vte_terminal_check_hyperlink_at(vte, x, y), plain = marked == nil ? vte_terminal_check_match_at(vte, x, y, nil) : nil
        guard let found = marked ?? plain else { return }
        let address = String(cString: found)
        g_free(found)
        guard let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else {
            if marked == nil { owner.workspace.openFile(in: address, at: 0, of: session) }
            return
        }
        if marked != nil { owner.confirm("Open this link?", String(address.prefix(500)), yes: "Open") { [weak owner] in owner?.open(address) } } else { owner.open(address) }
    }

    var selection: String? {
        guard vte_terminal_get_has_selection(the(terminal)) != 0, let words = vte_terminal_get_text_selected(the(terminal), VTE_FORMAT_TEXT) else { return nil }
        defer { g_free(words) }
        return String(cString: words)
    }

    private func menu() -> [MenuItem] {
        let vte: UnsafeMutablePointer<VteTerminal> = the(terminal), workspace = owner.workspace, session = session
        workspace.focus(session.id)
        var items: [MenuItem] = []
        if vte_terminal_get_has_selection(vte) != 0 { items.append(.item("Copy") { vte_terminal_copy_clipboard_format(vte, VTE_FORMAT_TEXT) }) }
        return items + [
            .item("Paste") { vte_terminal_paste_clipboard(vte) },
            .item("Select All") { vte_terminal_select_all(vte) },
            .item("Copy Last Output") { workspace.copyLastOutput() },
        ] + workspace.sending.map { one in .item(one.title) { one.run() } } + [.line,
            .item("Previous Command") { workspace.jump(-1) },
            .item("Next Command") { workspace.jump(1) }, .line,
            .item("Split Side by Side") { workspace.split(.sideBySide) },
            .item("Split Top and Bottom") { workspace.split(.stacked) }, .line,
            .item("Attach a Claude Session…") { workspace.showClaude(session) },
        ] + (session.canRelink ? [.item("Relink Claude") { workspace.relink(session) }] : []) + [
            .item(session.isShared ? "Stop AI Access" : "Share with AIs…") { session.isShared ? session.stopSharing() : workspace.askToShare(session) },
            .item("Close") { workspace.focus(session.id); workspace.close() },
        ]
    }

    func mark(isFocused: Bool, isAlone: Bool, showsNotes: Bool) {
        let runs = session.isShared && session.mode == .run
        for (name, isOn) in [("focused", isFocused && !isAlone), ("shadow", !isFocused && !isAlone), ("runs", runs)] {
            if isOn { gtk_widget_add_css_class(root, name) } else { gtk_widget_remove_css_class(root, name) }
        }
        let now = "\(session.isShared) \(session.sharedWords) \(session.hasNotes) \(session.mode) \(isAlone) \(showsNotes) \(session.title)"
        guard now != bannerNow else { return }
        bannerNow = now
        gtk_widget_set_visible(banner, session.hasNotes || !isAlone ? 1 : 0)
        for (name, isOn) in [("shared", session.isShared), ("runs", runs)] {
            if isOn { gtk_widget_add_css_class(banner, name) } else { gtk_widget_remove_css_class(banner, name) }
        }
        empty(banner)
        guard session.isShared else {
            add(grows(label(session.suggestedBy == nil ? session.title : "Commands from another app are waiting in the notes", "muted")), to: banner)
            if session.hasNotes, !showsNotes { add(button("Notes", "flat", "compact") { [weak self] in self?.owner.openNotes() }, to: banner) }
            return
        }
        add(label("✦", "ai"), to: banner)
        add(grows(label(session.sharedWords, "ai")), to: banner)
        if !showsNotes { add(button("Notes", "flat", "compact") { [weak self] in self?.owner.openNotes() }, to: banner) }
        let stop = button("Stop", "flat", "compact") { [weak self] in self?.session.stopSharing() }
        gtk_widget_set_tooltip_text(stop, session.attached == nil ? "AIs can no longer read it. A command an AI started is interrupted." : "Claude can no longer read it. A command it started is interrupted.")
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
        (good, bad) = (theme.ansi[2], theme.ansi[1])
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
