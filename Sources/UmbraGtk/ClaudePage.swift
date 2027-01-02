import CGtk
import UmbraCore

/// Which Claude Code session may use the terminal you were in.
@MainActor final class ClaudePage: Page {
    private unowned let owner: AppWindow
    private let about = label("", "muted", wraps: true), now = column(0), top = row(8), missing = column(0), list = column(0), foot = row(8)
    private var drawn: [String: String] = [:]

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        super.init("Attach Claude", owner, width: 560, height: 480, closed: closed)
        for part in [about, now, top, missing, grows(scrolls(list), down: true), foot] { add(part, to: body) }
        draw()
    }

    private func when(_ part: String, _ now: String, _ draw: () -> Void) { if drawn[part] != now { drawn[part] = now; draw() } }

    func draw() {
        let workspace = owner.workspace, claudes = workspace.claudes
        let session = workspace.claudeTerminal
        gtk_label_set_text(the(about), session.map { "Choose a Claude Code session to work with you in “\($0.title)”. It can read that terminal and recommend commands, and no other AI can. Umbra tells it so." } ?? "That terminal is closed. Choose Attach Claude in another one.")
        for part in [top, list, foot] { gtk_widget_set_visible(part, session == nil ? 0 : 1) }
        when("now", "\(session?.id ?? "") \(session?.attachedWords ?? "")") {
            empty(now)
            gtk_widget_set_visible(now, session?.attachedWords == nil ? 0 : 1)
            guard let session, let words = session.attachedWords else { return }
            let tell = button("Tell It Again", "plain", "compact") { workspace.tellAgain(session) }, again = button("Relink", "plain", "compact") { workspace.relink(session) }, detach = button("Detach", "plain", "compact") { session.stopSharing() }
            gtk_widget_set_sensitive(again, session.canRelink ? 1 : 0)
            gtk_widget_set_tooltip_text(again, "Connect to it again and tell it how to use this terminal, if something's wrong")
            gtk_widget_set_tooltip_text(detach, "Claude can no longer read it. A command it started is interrupted.")
            gtk_widget_set_sensitive(tell, session.canRelink ? 1 : 0)
            gtk_widget_set_visible(tell, session.attached == nil ? 0 : 1)
            gtk_widget_set_tooltip_text(tell, "Send it the message again, with how this terminal is set now")
            for part in [tell, again, detach] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
            add(styled(row(8, label("✦", "ai"), grows(label(words, wraps: true)), tell, again, detach), "command"), to: now)
        }
        guard let session else { return }
        when("top", "\(claudes.isLooking)") {
            empty(top)
            add(label("Claude sessions open here", "title"), to: top)
            if claudes.isLooking {
                let spinner = gtk_spinner_new()!
                add(spinner, to: top)
                gtk_spinner_set_spinning(the(spinner), 1)
            }
            add(grows(label("")), to: top)
            let again = button("Look Again", "plain", "compact") { claudes.look() }
            gtk_widget_set_sensitive(again, claudes.isLooking ? 0 : 1)
            add(again, to: top)
        }
        let help = claudes.help
        when("missing", "\(claudes.setup) \(help?.title ?? "")") {
            empty(missing)
            gtk_widget_set_visible(missing, help == nil ? 0 : 1)
            guard let help else { return }
            var line: Widget?
            if claudes.setup == .missing {
                let copy = button("Copy", "main", "compact") { [unowned owner] in owner.copy(SettingsWindow.connect) }
                gtk_widget_set_valign(copy, GTK_ALIGN_CENTER)
                line = row(8, grows(label(SettingsWindow.connect, "code", "detail", wraps: true, selectable: true)), copy)
            }
            add(styled(column(6, label(help.title, "title"), label(help.words, "muted", wraps: true), line), "command"), to: missing)
        }
        let all = claudes.all
        when("list", "\(all) \(session.id) \(session.attached?.name ?? "") \(all.map { session.isAttached(to: $0) }) \(claudes.isLooking)") {
            empty(list)
            for one in all {
                let words = grows(column(1, label(one.name, one.canAttach ? "lit" : "muted"), label(one.words, "muted", "detail")))
                var end: Widget?
                if session.isAttached(to: one) { end = label("Attached", "ai") } else if claudes.isInside(one, session) { end = label("In this terminal", "muted") } else if one.canAttach {
                    end = button("Attach", "main", "compact") { workspace.attach(one, to: session) }
                    umbra_call(end, "Attach \(one.name)")
                }
                if let end { gtk_widget_set_valign(end, GTK_ALIGN_CENTER) }
                add(pads(row(8, words, end), 2, 5), to: list)
                add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: list)
            }
            if all.isEmpty, !claudes.isLooking { add(label("None is open on this computer. Start Claude Code in a terminal, then press Look Again.", "muted", wraps: true), to: list) }
        }
        when("foot", "\(session.id) \(session.canShare)") {
            empty(foot)
            let connect = button("Connect Claude Code…", "plain", "compact") { [unowned owner] in owner.showSettings(.ai) }
            gtk_widget_set_tooltip_text(connect, "The line to run once, so that Claude Code can use Umbra")
            add(connect, to: foot)
            add(grows(label("")), to: foot)
            if session.canShare {
                let share = button("Share with All AIs…", "plain", "compact") { workspace.askToShare(session) }
                gtk_widget_set_tooltip_text(share, "Any AI on this computer that uses Umbra can read this terminal")
                add(share, to: foot)
            }
        }
    }
}
