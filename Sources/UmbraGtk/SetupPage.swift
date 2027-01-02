import CGtk
import Foundation
import UmbraCore

/// What a new Umbra opens with: a few short screens, each of which can be skipped.
@MainActor final class SetupPage: Page {
    private unowned let owner: AppWindow
    private var step = SetupStep.welcome, drawn = ""
    private let heading = label("", "heading-big"), about = label("", "muted", wraps: true), screen = column(14), buttons = row(8), list = column(8)
    private var steps: [(step: SetupStep, row: Widget, mark: Widget)] = [], tiles: [(Layout, Widget)] = []

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        super.init("Set Up Umbra", owner, width: 760, height: 580, closed: closed)
        let side = column(2)
        gtk_widget_set_size_request(side, 150, -1)
        for one in SetupStep.allCases {
            let mark = gtk_image_new()!, row = pressable(row(8, mark, grows(label(one.name))), "flat", "side-row", "page-row") { [unowned self] in go(one) }
            gtk_widget_set_focus_on_click(row, 0)
            add(row, to: side)
            steps.append((one, row, mark))
        }
        // As wide on every screen.
        gtk_widget_set_hexpand(side, 0)
        let page = grows(column(16, column(5, heading, about), grows(scrolls(screen), down: true), buttons), down: true)
        add(grows(row(24, side, page), down: true), to: body)
        go(.welcome)
    }

    private func go(_ to: SetupStep) {
        step = to
        for one in steps {
            let isHere = one.step == step, isDone = one.step.rawValue < step.rawValue
            if isHere { gtk_widget_add_css_class(one.row, "chosen") } else { gtk_widget_remove_css_class(one.row, "chosen") }
            gtk_image_set_from_icon_name(OpaquePointer(one.mark), isDone ? "object-select-symbolic" : isHere ? "go-next-symbolic" : "")
            umbra_call(one.row, one.step.name + (isDone ? ", done" : ""))
        }
        gtk_label_set_text(the(heading), step.title)
        gtk_label_set_text(the(about), step.words)
        empty(screen)
        empty(buttons)
        tiles = []
        drawn = ""
        switch step {
        case .welcome: welcome()
        case .look: look()
        case .devices: devices()
        case .terminals: terminals()
        case .apps: apps()
        case .ready: rows(SetupStep.places(owner.workspace.settings))
        }
        if step != .ready {
            let skip = button("Skip Setup", "plain") { [unowned self] in finish() }
            gtk_widget_set_tooltip_text(skip, "You can open it again in Settings, under Backup and Help")
            add(skip, to: buttons)
        }
        add(grows(row()), to: buttons)
        if let last = step.last { add(button("Back", "plain") { [unowned self] in go(last) }, to: buttons) }
        let main = step.next.map { next in button("Continue", "main") { [unowned self] in go(next) } } ?? button("Start Using Umbra", "main") { [unowned self] in finish() }
        add(main, to: buttons)
        draw()
        gtk_widget_grab_focus(main)
    }
    private func finish() { owner.workspace.finishSetup(); let owner = owner; close(); owner.comeForward() }

    /// What can change while it's open.
    func draw() {
        let workspace = owner.workspace
        for (layout, tile) in tiles { if layout == workspace.settings.layout { gtk_widget_add_css_class(tile, "chosen") } else { gtk_widget_remove_css_class(tile, "chosen") } }
        guard step == .devices else { return }
        let found = workspace.setupDevices, now = "\(found) \(workspace.hosts) \(workspace.setupDevicesWords)"
        guard now != drawn else { return }
        drawn = now
        empty(list)
        func line(_ icon: String, _ name: String, _ words: String) { add(row(10, owner.picture(icon, 16, "accent"), grows(label(name)), label(words, "muted")), to: list) }
        add(label(workspace.setupDevicesWords, found.isEmpty ? "muted" : "words", wraps: true), to: list)
        for one in found { line(one.system == "linux" ? "network-server-symbolic" : "computer-symbolic", one.name, one.isOnline ? one.kind : "\(one.kind), offline") }
        if !workspace.hosts.isEmpty { add(label("Saved by you:"), to: list) }
        for one in workspace.hosts { line("network-server-symbolic", one.name, SSHTarget(one).label) }
    }

    // MARK: Screens

    private func welcome() {
        if let file = Icon.file(owner.workspace.settings.icon) {
            let picture = gtk_image_new_from_file(file)!
            gtk_image_set_pixel_size(the(picture), 84)
            gtk_widget_set_halign(picture, GTK_ALIGN_START)
            add(picture, to: screen)
        }
        rows(SetupStep.brings)
    }

    private func look() {
        let workspace = owner.workspace, looks: [Preferences.Appearance] = [.system, .dark, .light]
        add(choice("Dark or light", ["Same as the desktop", "Dark", "Light"], looks.firstIndex(of: workspace.settings.appearance) ?? 0) { workspace.settings.appearance = looks[$0] }, to: screen)
        add(label("Where things go", "title"), to: screen)
        let all = row(10)
        gtk_box_set_homogeneous(the(all), 1)
        for layout in Layout.allCases {
            let tile = layoutTile(layout, workspace)
            tiles.append((layout, tile))
            add(tile, to: all)
        }
        gtk_widget_set_vexpand(all, 0)
        add(all, to: screen)
        let size = gtk_spin_button_new_with_range(6, 40, 1)!
        gtk_spin_button_set_value(OpaquePointer(size), workspace.settings.fontSize)
        on(size, "value-changed") { workspace.settings.fontSize = gtk_spin_button_get_value(OpaquePointer(size)) }
        add(row(10, label("Text size"), size, grows(row()), button("More Themes…", "plain", "compact") { [unowned owner] in owner.showSettings(.appearance) }), to: screen)
    }

    private func devices() {
        if let parent = gtk_widget_get_parent(list) { gtk_box_remove(the(parent), list) }
        add(list, to: screen)
        let entry = grows(gtk_entry_new()!), problem = label("", "bad", wraps: true)
        gtk_entry_set_placeholder_text(the(entry), "me@server.example")
        umbra_call(entry, "Address")
        gtk_widget_set_visible(problem, 0)
        let save: @MainActor () -> Void = { [unowned owner] in
            guard !text(of: entry).trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let wrong = owner.workspace.addHost(text(of: entry))
            gtk_label_set_text(the(problem), wrong ?? "")
            gtk_widget_set_visible(problem, wrong == nil ? 0 : 1)
            if wrong == nil { set(entry, "") }
        }
        on(entry, "activate", save)
        add(column(6, label("Add a computer", "title"), row(8, entry, button("Add", "plain", run: save)), problem), to: screen)
    }

    private func terminals() {
        let workspace = owner.workspace, now = workspace.settings
        check("Mark each command as worked or failed", "A tick or a cross beside each command, in new tabs.", now.marksCommands) { workspace.settings.marksCommands = $0 }
        check("Reopen my tabs when Umbra opens", "In the same folders and on the same devices.", now.restoresTabs) { workspace.settings.restoresTabs = $0 }
        check("Keep a history of the commands I run", Workspace.historyWords, now.keepsHistory) { workspace.settings.keepsHistory = $0 }
        check("Tell me when a long command finishes or fails", "Only when you're looking elsewhere.", now.tellsWhenDone) { workspace.settings.tellsWhenDone = $0 }
        check("Tell me when a program needs me", "Such as Claude Code, waiting for an answer.", now.tellsWhenNeeded) { workspace.settings.tellsWhenNeeded = $0 }
        add(row(10, grows(column(2, label("Drop-down terminal"), label("A key that brings a terminal over whatever app you're in.", "muted", "detail", wraps: true))), button("Set Its Key…", "plain", "compact") { [unowned owner] in owner.showSettings(.terminals) }), to: screen)
    }

    private func apps() {
        let workspace = owner.workspace, connect = SettingsWindow.connect
        let copy = button("Copy", "plain", "compact") { [window] in copyText(connect, from: window) }
        gtk_widget_set_valign(copy, GTK_ALIGN_START)
        add(column(6, label("Claude Code", "title"), label("It can open terminals in Umbra and suggest commands. It sees only the terminals it opens, and the ones you share or attach it to. To allow that, run this once in a terminal:", "muted", wraps: true),
                   row(8, grows(styled(label(connect, "code", "detail", wraps: true, selectable: true), "command")), copy)), to: screen)
        add(column(6, label("Hop, Eclipse and Perihelion", "title"), label(workspace.apps.isEmpty ? "Umbra works with these apps. None of them is on this computer." : workspace.appsWords, "muted", wraps: true)), to: screen)
        if workspace.apps.contains(.eclipse) { check("Open web pages in Eclipse", nil, workspace.settings.pagesInEclipse) { workspace.settings.pagesInEclipse = $0 } }
        add(label("Updates", "title"), to: screen)
        check("Check for updates once a day", "Ubuntu asks for your password to install one.", workspace.settings.checksForUpdates) { workspace.settings.checksForUpdates = $0 }
    }

    // MARK: Parts

    private func rows(_ all: [(title: String, words: String)]) { for one in all { add(column(2, label(one.title, "title"), label(one.words, "muted", wraps: true)), to: screen) } }

    private func check(_ title: String, _ words: String?, _ isOn: Bool, _ set: @escaping @MainActor (Bool) -> Void) {
        let box = gtk_check_button_new()!
        gtk_check_button_set_child(the(box), pads(column(2, label(title), words.map { label($0, "muted", "detail", wraps: true) }), 6, 0))
        gtk_check_button_set_active(the(box), isOn ? 1 : 0)
        on(box, "toggled") { set(gtk_check_button_get_active(the(box)) != 0) }
        add(box, to: screen)
    }
}
