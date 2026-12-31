import CGtk
import Foundation
import UmbraCore

/// A text file in a tab.
@MainActor final class EditorView {
    let root = styled(column(0), "panel"), view = gtk_text_view_new()!
    private let document: TextDocument
    private let state = label(""), spinner = gtk_spinner_new()!, problem = row(8), again: Widget, save: Widget, scroller: Widget
    private var reading = 0, problemNow: String?, isFilling = false
    private var buffer: UnsafeMutablePointer<GtkTextBuffer> { gtk_text_view_get_buffer(the(view)) }

    func tips(_ settings: Preferences) { gtk_widget_set_tooltip_text(save, settings.tip("Save", .saveFile)) }

    init(_ document: TextDocument) {
        self.document = document
        again = button("Read Again", "plain", "compact") { document.reload() }
        save = button("Save", "main", "compact") { document.save() }
        gtk_widget_set_tooltip_text(again, "Show the file as it is now")
        scroller = grows(scrolls(view), down: true)
        gtk_text_view_set_monospace(the(view), 1)
        gtk_text_view_set_wrap_mode(the(view), GTK_WRAP_WORD_CHAR)
        for set in [gtk_text_view_set_left_margin, gtk_text_view_set_right_margin] { set(the(view), 14) }
        for set in [gtk_text_view_set_top_margin, gtk_text_view_set_bottom_margin] { set(the(view), 10) }
        _ = styled(view, "editor")
        umbra_call(view, document.name)
        gtk_widget_set_overflow(root, GTK_OVERFLOW_HIDDEN)
        let whereTo = label("\(document.place.name): \(Path.parent(document.path))", "muted", "detail", selectable: true)
        for part in [again, save, state, spinner] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
        add(pads(row(8, grows(column(2, label(document.name, "title"), whereTo)), spinner, state, again, save), 14, 7), to: root)
        add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: root)
        add(styled(problem, "problem"), to: root)
        add(scroller, to: root)
        document.current = { [weak self] in self?.text ?? "" }
        on(buffer, "changed") { [unowned self] in if !isFilling { document.edited() } }
        draw()
    }

    private var text: String {
        var from = GtkTextIter(), to = GtkTextIter()
        gtk_text_buffer_get_bounds(buffer, &from, &to)
        let words = gtk_text_buffer_get_text(buffer, &from, &to, 1)
        defer { g_free(words) }
        return words.map { String(cString: $0) } ?? ""
    }

    func draw() {
        func show(_ part: Widget, _ now: Bool) { gtk_widget_set_visible(part, now ? 1 : 0) }
        let isBusy = document.isLoading || document.isSaving
        if reading != document.reading {
            reading = document.reading
            isFilling = true
            // Undo doesn't go back past it.
            gtk_text_buffer_begin_irreversible_action(buffer)
            gtk_text_buffer_set_text(buffer, document.text, -1)
            gtk_text_buffer_end_irreversible_action(buffer)
            var start = GtkTextIter()
            gtk_text_buffer_get_start_iter(buffer, &start)
            gtk_text_buffer_place_cursor(buffer, &start)
            isFilling = false
            gtk_widget_grab_focus(view)
        }
        gtk_text_view_set_editable(the(view), document.isOpen && !document.isLoading ? 1 : 0)
        gtk_spinner_set_spinning(the(spinner), isBusy ? 1 : 0)
        show(spinner, isBusy)
        for part in [state, again, save, scroller] { show(part, document.isOpen) }
        gtk_label_set_text(the(state), document.isSaving ? "Saving" : document.isEdited ? "Not saved" : "Saved")
        for (name, isOn) in [("warning", document.isEdited), ("muted", !document.isEdited)] { if isOn { gtk_widget_add_css_class(state, name) } else { gtk_widget_remove_css_class(state, name) } }
        gtk_widget_set_sensitive(save, document.isEdited && !document.isSaving ? 1 : 0)
        gtk_widget_set_sensitive(again, isBusy ? 0 : 1)
        if problemNow != document.problem {
            problemNow = document.problem
            empty(problem)
            if let text = document.problem {
                add(grows(label(text, wraps: true, selectable: true)), to: problem)
                if !document.isOpen { add(button("Try Again", "plain", "compact") { [document] in document.load() }, to: problem) }
            }
        }
        show(problem, document.problem != nil)
    }

    /// The next place the words are, or the one before, going round at the end. While you type, the place found may still fit.
    func find(_ words: String, back: Bool, typing: Bool = false) {
        guard !words.isEmpty else { return }
        var from = GtkTextIter(), to = GtkTextIter(), start = GtkTextIter(), end = GtkTextIter()
        gtk_text_buffer_get_selection_bounds(buffer, &from, &to)
        func look(_ at: inout GtkTextIter) -> Bool {
            back ? gtk_text_iter_backward_search(&at, words, GTK_TEXT_SEARCH_CASE_INSENSITIVE, &start, &end, nil) != 0 : gtk_text_iter_forward_search(&at, words, GTK_TEXT_SEARCH_CASE_INSENSITIVE, &start, &end, nil) != 0
        }
        if !(back ? look(&from) : typing ? look(&from) : look(&to)) {
            var edge = GtkTextIter()
            if back { gtk_text_buffer_get_end_iter(buffer, &edge) } else { gtk_text_buffer_get_start_iter(buffer, &edge) }
            guard look(&edge) else { return }
        }
        gtk_text_buffer_select_range(buffer, &start, &end)
        gtk_text_view_scroll_to_mark(the(view), gtk_text_buffer_get_insert(buffer), 0.1, 0, 0, 0)
    }
}
