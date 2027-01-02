import CGtk
import Foundation
import UmbraCore

@MainActor final class WebAppsPage: Page {
    private unowned let owner: AppWindow
    private let opened = column(6), kept = column(0), keptHolder: Widget, top = row(8), problem = label("", "warning", wraps: true, selectable: true), list = column(0), entry = gtk_entry_new()!, wrong = label("", "warning"), byHand = row(8)
    private var drawn: [String: String] = [:]

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        let keptScroller = scrolls(kept)
        gtk_scrolled_window_set_propagate_natural_height(the(keptScroller), 1)
        gtk_scrolled_window_set_max_content_height(the(keptScroller), 150)
        keptHolder = column(4, label("Saved", "title"), keptScroller)
        super.init("Web Apps", owner, width: 560, height: 520, closed: closed)
        gtk_entry_set_placeholder_text(the(entry), "8080")
        gtk_editable_set_width_chars(OpaquePointer(entry), 7)
        gtk_editable_set_max_width_chars(OpaquePointer(entry), 7)
        umbra_call(entry, "Port")
        let go: @MainActor () -> Void = { [unowned self] in
            let answer = self.owner.workspace.webApps.open(typed: text(of: entry))
            gtk_label_set_text(the(wrong), answer ?? "")
            if answer == nil { set(entry, "") }
        }
        on(entry, "activate", go)
        for part in [label("Another port"), entry, button("Open", "plain", run: go), wrong] { add(part, to: byHand) }
        for part in [label("Pages your other computers serve, opened in your browser through SSH. Only this computer can reach them, and they close when Umbra does.", "muted", wraps: true), opened, keptHolder, top, problem, grows(scrolls(list), down: true), byHand] { add(part, to: body) }
        draw()
    }

    private func when(_ part: String, _ now: String, _ draw: () -> Void) { if drawn[part] != now { drawn[part] = now; draw() } }

    func draw() {
        let workspace = owner.workspace, apps = workspace.webApps
        when("open", apps.tunnels.map { "\($0.id) \($0.name) \($0.state) \($0.page) \($0.isPage) \(apps.saved($0) != nil)" }.joined()) {
            empty(opened)
            gtk_widget_set_visible(opened, apps.tunnels.isEmpty ? 0 : 1)
            add(label("Open now", "title"), to: opened)
            for tunnel in apps.tunnels {
                let words = grows(column(1, label(tunnel.name), label("\(tunnel.machine.name), port \(tunnel.listener.port). \(tunnel.words)", "muted", "detail")))
                let show = button("Show", "main", "compact") { apps.show(tunnel) }, close = button("Close", "plain", "compact") { apps.stop(tunnel) }
                gtk_widget_set_sensitive(show, tunnel.state == .open ? 1 : 0)
                gtk_widget_set_tooltip_text(show, "Show it in your browser")
                gtk_widget_set_tooltip_text(close, "Close the connection. The app itself goes on there.")
                for part in [show, close] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
                var keep: Widget?
                if tunnel.isPage {
                    if let one = apps.saved(tunnel) { keep = button("Rename…", "plain", "compact") { workspace.rename(one) } } else {
                        keep = button("Save…", "plain", "compact") { workspace.save(tunnel) }
                        gtk_widget_set_tooltip_text(keep, "List it with your devices, to open it in one press")
                    }
                    gtk_widget_set_valign(keep, GTK_ALIGN_CENTER)
                }
                add(styled(row(8, words, keep, show, close), "command"), to: opened)
            }
        }
        let saved = apps.saved.filter { apps.tunnel($0) == nil }
        when("saved", "\(saved)") {
            empty(kept)
            gtk_widget_set_visible(keptHolder, saved.isEmpty ? 0 : 1)
            for one in saved {
                let buttons = [button("Rename…", "plain", "compact") { workspace.rename(one) }, button("Remove…", "plain", "compact") { workspace.delete(one) }, button("Open", "main", "compact") { apps.open(one) }]
                for (button, does) in zip(buttons, ["Rename", "Remove", "Open"]) { umbra_call(button, "\(does) \(one.name)") }
                add(pads(row(8, label(one.name), grows(label(apps.words(one), "muted", "detail")), buttons[0], buttons[1], buttons[2]), 2, 5), to: kept)
                add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: kept)
            }
        }
        when("top", "\(workspace.machines) \(apps.machine?.id ?? "") \(apps.isLooking)") {
            empty(top)
            add(label("On", "title"), to: top)
            add(styled(menuButton(apps.machine?.name ?? "Choose a device", workspace.machines.map { machine in .item(machine.name + (machine.isOnline ? "" : " (offline)")) { apps.look(at: machine) } }), "picker"), to: top)
            if apps.isLooking {
                let spinner = gtk_spinner_new()!
                add(spinner, to: top)
                gtk_spinner_set_spinning(the(spinner), 1)
            }
            add(grows(label(apps.isLooking ? "Looking for what's running" : "", "muted")), to: top)
            if let machine = apps.machine {
                let again = button("Look Again", "plain", "compact") { apps.look(at: machine) }
                gtk_widget_set_sensitive(again, apps.isLooking ? 0 : 1)
                gtk_widget_set_valign(again, GTK_ALIGN_CENTER)
                add(again, to: top)
            }
        }
        gtk_label_set_text(the(problem), apps.problem ?? "")
        gtk_widget_set_visible(problem, apps.problem == nil ? 0 : 1)
        gtk_widget_set_visible(byHand, apps.machine == nil ? 0 : 1)
        let rows = apps.rows
        when("list", "\(rows) \(rows.map { apps.saved($0) != nil }) \(apps.machine?.id ?? "") \(apps.isLooking) \(apps.problem == nil) \(apps.tunnels.isEmpty)") {
            empty(list)
            for one in rows {
                let name = label(one.name), detail = grows(label(one.detail, "muted", "detail"))
                let open = button("Open", "plain", "compact") { if let machine = apps.machine { apps.open(one.listener, on: machine, name: one.name) } }
                umbra_call(open, "Open \(one.name)")
                let save = apps.saved(one) != nil ? nil : button("Save…", "plain", "compact") { workspace.save(one) }
                if let save { umbra_call(save, "Save \(one.name)") }
                add(pads(row(8, name, detail, save, open), 2, 5), to: list)
                add(gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)!, to: list)
            }
            if rows.isEmpty, apps.machine != nil, !apps.isLooking, apps.problem == nil { add(label(apps.tunnels.isEmpty ? "Nothing there is waiting for connections." : "Nothing else there is waiting for connections.", "muted"), to: list) }
        }
    }
}

@MainActor final class RunsPage: Page {
    private unowned let owner: AppWindow
    private let snippet = column(8), devices = column(6), foot = column(0), ran = label("", "code", "muted"), cards = gtk_flow_box_new()!, hint = label("What each device prints shows here, side by side.", "muted")
    private let shown: Widget, command = label("", "code", wraps: true, selectable: true), warning = label("", "warning", wraps: true), snippetWords = column(8)
    private var drawn: [String: String] = [:], parts: [String: (state: Widget, text: Widget, copy: Widget)] = [:]

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        gtk_flow_box_set_selection_mode(the(cards), GTK_SELECTION_NONE)
        gtk_flow_box_set_homogeneous(the(cards), 1)
        gtk_flow_box_set_max_children_per_line(the(cards), 4)
        gtk_flow_box_set_column_spacing(the(cards), 10)
        gtk_flow_box_set_row_spacing(the(cards), 10)
        gtk_label_set_lines(the(command), 5)
        gtk_label_set_ellipsize(the(command), PANGO_ELLIPSIZE_END)
        add(styled(command, "command"), to: snippetWords)
        add(warning, to: snippetWords)
        shown = grows(column(10, ran, grows(scrolls(cards), down: true)), down: true)
        super.init("Run on Several Devices", owner, width: 900, height: 560, closed: closed)
        let left = grows(column(12, label("Snippet", "title"), snippet, snippetWords, label("Devices", "title"), grows(scrolls(devices), down: true), label("It can't answer questions there, such as sudo asking for a password.", "muted", "detail", wraps: true), foot), across: false, down: true)
        gtk_widget_set_size_request(left, 230, -1)
        gtk_label_set_xalign(the(hint), 0.5)
        add(grows(row(20, left, grows(hint, down: true), shown), down: true), to: body)
        draw()
    }

    private func when(_ part: String, _ now: String, _ draw: () -> Void) { if drawn[part] != now { drawn[part] = now; draw() } }

    func draw() {
        let workspace = owner.workspace, runs = workspace.runs
        let machines = [workspace.thisMachine] + workspace.machines, chosen = machines.filter { runs.chosen.contains($0.id) }
        when("snippet", "\(workspace.snippets) \(runs.snippet?.id ?? "") \(runs.isRunning)") {
            empty(snippet)
            guard !workspace.snippets.isEmpty else {
                add(label("Save a command as a snippet first.", "muted", wraps: true), to: snippet)
                return add(button("New Snippet…", "plain") { [unowned owner] in owner.edit(snippet: nil) }, to: snippet)
            }
            let menu = styled(menuButton(runs.snippet?.name ?? "Choose a snippet", workspace.snippets.map { one in .choice(one.name, one.id == runs.snippet?.id) { runs.snippet = one } }), "picker")
            gtk_widget_set_sensitive(menu, runs.isRunning ? 0 : 1)
            add(menu, to: snippet)
            for name in runs.snippet?.blanks ?? [] {
                let entry = gtk_entry_new()!, held = UInt(bitPattern: entry)
                set(entry, runs.values[name] ?? "")
                gtk_widget_set_sensitive(entry, runs.isRunning ? 0 : 1)
                umbra_call(entry, name)
                on(entry, "changed") { runs.fill(name, text(of: Widget(bitPattern: held)!)) }
                add(column(4, label(name, "muted"), entry), to: snippet)
            }
        }
        // By itself, so the blanks stay put as you type in them.
        let warns = [runs.problem, runs.risk.map { "⚠ \($0)" }].compactMap { $0 }.joined(separator: "\n")
        when("words", "\(runs.preview) \(warns)") {
            gtk_label_set_text(the(command), runs.preview)
            gtk_label_set_text(the(warning), warns)
            gtk_widget_set_visible(warning, warns.isEmpty ? 0 : 1)
            gtk_widget_set_visible(snippetWords, workspace.snippets.isEmpty || runs.snippet == nil ? 0 : 1)
        }
        when("devices", "\(machines)") {
            empty(devices)
            for machine in machines {
                let check = gtk_check_button_new_with_label(machine.name + (machine.isOnline ? "" : " (offline)"))!, held = UInt(bitPattern: check)
                gtk_check_button_set_active(the(check), runs.chosen.contains(machine.id) ? 1 : 0)
                on(check, "toggled") { runs.choose(machine, gtk_check_button_get_active(the(Widget(bitPattern: held)!)) != 0) }
                if !machine.isOnline { gtk_widget_add_css_class(check, "muted") }
                add(check, to: devices)
            }
        }
        when("foot", "\(runs.isRunning) \(chosen.map(\.id)) \(runs.isReady)") {
            empty(foot)
            if runs.isRunning { return add(button("Stop", "plain") { runs.stop() }, to: foot) }
            let run = button(chosen.count < 2 ? "Run" : "Run on \(chosen.count) Devices", "main") { runs.run(on: chosen) }
            gtk_widget_set_sensitive(run, chosen.isEmpty || !runs.isReady ? 0 : 1)
            add(run, to: foot)
        }
        gtk_widget_set_visible(hint, runs.results.isEmpty ? 1 : 0)
        gtk_widget_set_visible(shown, runs.results.isEmpty ? 0 : 1)
        gtk_label_set_text(the(ran), runs.ran.replacingOccurrences(of: "\n", with: " ⏎ "))
        // The cards once for each run, then only what's in them, so reading one isn't interrupted.
        when("cards", "\(runs.round) \(runs.results.map(\.id))") {
            gtk_flow_box_remove_all(the(cards))
            parts = [:]
            gtk_flow_box_set_min_children_per_line(the(cards), guint(min(2, runs.results.count)))
            for one in runs.results {
                let state = label("", "detail", wraps: true), text = label("", "code", wraps: true, selectable: true), id = one.id
                let copy = button("Copy", "plain", "compact") { [unowned owner] in if let now = runs.results.first(where: { $0.id == id }) { owner.copy(now.text) } }
                umbra_call(copy, "Copy what \(one.machine.name) printed")
                gtk_widget_set_valign(copy, GTK_ALIGN_START)
                gtk_label_set_yalign(the(text), 0)
                let card = styled(column(8, row(8, grows(column(2, label(one.machine.name, "title"), state)), copy), gtk_separator_new(GTK_ORIENTATION_HORIZONTAL), grows(scrolls(text), down: true)), "command")
                gtk_widget_set_size_request(card, 250, runs.results.count > 2 ? 210 : 400)
                gtk_flow_box_append(the(cards), card)
                parts[id] = (state, text, copy)
            }
        }
        for one in runs.results {
            guard let part = parts[one.id] else { continue }
            when("card \(one.id)", "\(runs.round) \(one.state) \(one.text.count) \(one.text.hashValue)") {
                gtk_label_set_text(the(part.state), one.words)
                for name in ["good", "bad", "muted"] { gtk_widget_remove_css_class(part.state, name) }
                gtk_widget_add_css_class(part.state, one.isGood ? "good" : one.isRunning || one.state == .stopped ? "muted" : "bad")
                gtk_label_set_text(the(part.text), (one.isCut ? "Only the last part is shown.\n\n" : "") + one.shown)
                gtk_widget_set_visible(part.copy, one.isRunning || one.text.isEmpty ? 0 : 1)
            }
        }
    }
}

@MainActor final class HealthPage: Page {
    private unowned let owner: AppWindow
    private let list = column(10), again: Widget
    private var drawn = ""

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        again = button("Check Again", "plain", "compact") { [unowned owner] in owner.workspace.checkHealth() }
        super.init("Device Health", owner, width: 600, height: 560, closed: closed)
        for part in [label(Workspace.healthWords, "muted", wraps: true), grows(scrolls(list), down: true), row(0, grows(row()), again)] { add(part, to: body) }
        draw()
    }

    func draw() {
        let workspace = owner.workspace, health = workspace.health, machines = workspace.healthMachines
        gtk_widget_set_sensitive(again, health.isChecking ? 0 : 1)
        // Not for the boxes you tick, so the one you're on keeps its place.
        let now = machines.map { "\($0.id) \($0.name) \(health.words($0)) \(health.entries[$0.id]?.problem ?? "") \(health.entries[$0.id]?.report?.rows ?? [])" }.joined(separator: "\n")
        guard now != drawn else { return }
        drawn = now
        empty(list)
        for machine in machines { add(card(machine, workspace), to: list) }
    }

    private func card(_ machine: Machine, _ workspace: Workspace) -> Widget {
        let health = workspace.health, entry = health.entries[machine.id], id = machine.id
        let keep = gtk_check_button_new_with_label("Keep checking")!, held = UInt(bitPattern: keep)
        gtk_check_button_set_active(the(keep), workspace.watches(id) ? 1 : 0)
        on(keep, "toggled") { workspace.setWatches(gtk_check_button_get_active(the(Widget(bitPattern: held)!)) != 0, on: id) }
        gtk_widget_set_tooltip_text(keep, "Ask every 30 minutes, and tell me when a disk is nearly full")
        umbra_call(keep, "Keep checking \(machine.name)")
        let all = column(8)
        add(row(8, label(machine.name, "title"), grows(label(health.words(machine), "muted", "detail")), keep), to: all)
        if let problem = entry?.problem { add(label(problem, "warning", wraps: true, selectable: true), to: all) }
        if machine.isOnline {
            for one in entry?.report?.rows ?? [] {
                let name = label(one.name, "muted")
                gtk_widget_set_size_request(name, 130, -1)
                gtk_label_set_max_width_chars(the(name), 16)
                gtk_label_set_ellipsize(the(name), PANGO_ELLIPSIZE_MIDDLE)
                gtk_widget_set_tooltip_text(name, one.name)
                var bar: Widget?
                if let share = one.share {
                    let meter = gtk_progress_bar_new()!
                    gtk_progress_bar_set_fraction(the(meter), share)
                    gtk_widget_set_size_request(meter, 110, -1)
                    gtk_widget_set_valign(meter, GTK_ALIGN_CENTER)
                    bar = one.isBad ? styled(meter, "full") : meter
                }
                add(row(10, name, bar, grows(label(one.words, one.isBad ? "warning" : "lit"))), to: all)
            }
        }
        return styled(all, "command")
    }
}
