import CGtk
import Foundation
import UmbraCore

@MainActor private func field(_ title: String, _ value: String, _ hint: String = "") -> (Widget, Widget) {
    let entry = grows(gtk_entry_new()!), name = label(title, "muted")
    set(entry, value)
    gtk_entry_set_placeholder_text(the(entry), hint)
    gtk_widget_set_size_request(name, 130, -1)
    return (row(10, name, entry), entry)
}

@MainActor enum HostEditor {
    static func show(_ owner: AppWindow, _ old: SavedHost?) {
        let start = old ?? SavedHost(name: "", address: "")
        let (nameRow, name) = field("Name", start.name)
        let (addressRow, address) = field("Address", start.address, "Address, or a name in SSH settings")
        let (userRow, user) = field("User", start.user, "From your SSH settings")
        let (portRow, port) = field("Port", start.port.map(String.init) ?? "", "22")
        let (commandRow, command) = field("Run after signing in", start.command, "tmux attach")
        owner.dialog("Host", [nameRow, addressRow, userRow, portRow, commandRow, label("Umbra uses your own SSH settings and keys, and never stores passwords.", "muted", "detail", wraps: true)], yes: "Save") {
            var host = start
            host.name = text(of: name)
            host.address = text(of: address)
            host.user = text(of: user)
            let typed = text(of: port).trimmingCharacters(in: .whitespaces)
            host.port = typed.isEmpty ? nil : Int(typed) ?? 0
            host.command = text(of: command)
            do { try owner.workspace.save(host); return nil } catch { return error.localizedDescription }
        }
        gtk_widget_grab_focus(name)
    }
}

@MainActor enum SnippetEditor {
    static func show(_ owner: AppWindow, _ old: Snippet?) {
        let start = old ?? Snippet(name: "", command: "")
        let (nameRow, name) = field("Name", start.name)
        let view = gtk_text_view_new()!, buffer = gtk_text_view_get_buffer(the(view))
        gtk_text_buffer_set_text(buffer, start.command, -1)
        gtk_text_view_set_monospace(the(view), 1)
        gtk_text_view_set_accepts_tab(the(view), 0)
        let scroller = styled(scrolls(pads(view, 6)), "field")
        gtk_widget_set_size_request(scroller, -1, 110)
        let runs = gtk_check_button_new_with_label("Press Return after typing it")!
        gtk_check_button_set_active(the(runs), start.runs ? 1 : 0)
        owner.dialog("Snippet", [nameRow, column(6, label("Command", "muted"), scroller), runs], yes: "Save") {
            var snippet = start, from = GtkTextIter(), to = GtkTextIter()
            gtk_text_buffer_get_bounds(buffer, &from, &to)
            let words = gtk_text_buffer_get_text(buffer, &from, &to, 0)
            snippet.name = text(of: name)
            snippet.command = words.map { String(cString: $0) } ?? ""
            g_free(words)
            snippet.runs = gtk_check_button_get_active(the(runs)) != 0
            do { try owner.workspace.save(snippet); return nil } catch { return error.localizedDescription }
        }
        gtk_widget_grab_focus(name)
    }
}

@MainActor final class SettingsWindow {
    private let window = gtk_window_new()!
    private unowned let owner: AppWindow
    private let news = label("", "muted", wraps: true)
    private var newsButton: Widget!
    private var themeButtons: [(Theme, Widget)] = [], layoutButtons: [(Layout, Widget)] = [], iconButtons: [(AppIcon, Widget)] = []

    /// Beside the app, wherever it's installed.
    private static var connect: String {
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0]
        return "claude mcp add --scope user umbra -- '\(URL(fileURLWithPath: me).deletingLastPathComponent().appendingPathComponent("umbra-mcp").path)'"
    }

    init(_ owner: AppWindow, closed: @escaping @MainActor () -> Void) {
        self.owner = owner
        let workspace = owner.workspace, now = workspace.settings
        gtk_window_set_title(the(window), "Umbra Settings")
        gtk_window_set_titlebar(the(window), gtk_header_bar_new())
        gtk_window_set_transient_for(the(window), the(owner.window))
        gtk_window_set_default_size(the(window), 580, 640)
        on(window, "destroy", closed)
        let all = pads(column(12), 20)

        func choice(_ title: String, _ names: [String], _ chosen: Int, _ pick: @escaping @MainActor (Int) -> Void) -> Widget {
            var words: [UnsafePointer<CChar>?] = names.map { UnsafePointer(strdup($0)) } + [nil]
            let menu = gtk_drop_down_new_from_strings(&words)!
            for word in words { free(UnsafeMutablePointer(mutating: word)) }
            gtk_drop_down_set_selected(the(menu), guint(max(0, chosen)))
            on(menu, "notify::selected") { pick(Int(gtk_drop_down_get_selected(the(menu)))) }
            return row(10, grows(label(title)), menu)
        }
        func themes(_ title: String, dark: Bool) {
            add(label(title, "muted"), to: all)
            let grid = gtk_grid_new()!
            gtk_grid_set_column_homogeneous(the(grid), 1)
            gtk_grid_set_column_spacing(the(grid), 8)
            gtk_grid_set_row_spacing(the(grid), 8)
            for (index, theme) in Theme.all.filter({ $0.isDark == dark }).enumerated() {
                let number = Theme.all.firstIndex { $0.name == theme.name }!
                func bar(_ width: Int, _ color: String) -> Widget { let one = styled(row(), "bar", color); gtk_widget_set_size_request(one, gint(width), 3); gtk_widget_set_halign(one, GTK_ALIGN_START); gtk_widget_set_valign(one, GTK_ALIGN_CENTER); return one }
                // A small Umbra in that theme.
                let inner = grows(styled(column(5, row(3, bar(16, "c2"), bar(12, "c4")), row(3, bar(24, "words"), bar(9, "c3")), row(3, bar(9, "c5"), styled(row(), "cursor"))), "inner"), down: true)
                let mini = styled(row(5, column(4, bar(14, "side"), bar(18, "side"), bar(11, "side")), inner), "mini", "t\(number)")
                let name = label(theme.name, "detail")
                gtk_label_set_xalign(the(name), 0.5)
                let tile = pressable(column(5, mini, name), "flat", "tile") { if dark { workspace.settings.darkTheme = theme.name } else { workspace.settings.lightTheme = theme.name } }
                gtk_grid_attach(the(grid), grows(tile), gint(index % 4), gint(index / 4), 1, 1)
                themeButtons.append((theme, tile))
            }
            add(grid, to: all)
        }
        let looks: [Preferences.Appearance] = [.system, .dark, .light]
        add(label("Theme", "title"), to: all)
        add(choice("Appearance", ["Same as the desktop", "Dark", "Light"], looks.firstIndex(of: now.appearance) ?? 0) { workspace.settings.appearance = looks[$0] }, to: all)
        themes("Dark theme", dark: true)
        themes("Light theme", dark: false)
        add(label("Layout", "title"), to: all)
        let layouts = row(10)
        gtk_box_set_homogeneous(the(layouts), 1)
        for layout in Layout.allCases {
            func bar(_ width: Int) -> Widget { let one = styled(row(), "bar", "words"); gtk_widget_set_size_request(one, gint(width), 3); gtk_widget_set_halign(one, GTK_ALIGN_START); return one }
            let page = grows(styled(row(), "inner"), down: true)
            let lines = column(6, bar(26), bar(32), bar(22))
            gtk_widget_set_margin_top(lines, 10)
            let picture: Widget
            switch layout {
            case .umbra: picture = row(6, lines, column(5, row(4, bar(24), bar(20)), page))
            case .eclipse:
                let squares = row(3)
                for _ in 0..<3 { let one = styled(row(), "square"); gtk_widget_set_size_request(one, 10, 10); add(one, to: squares) }
                picture = row(6, column(2, squares, lines), page)
            case .hop:
                let island = styled(row(), "little-island")
                gtk_widget_set_size_request(island, 56, 12)
                gtk_widget_set_halign(island, GTK_ALIGN_CENTER)
                picture = column(5, island, page)
            }
            _ = styled(picture, "mini", "layout-\(layout.rawValue)")
            gtk_widget_set_size_request(picture, -1, 76)
            func middle(_ words: Widget) -> Widget { gtk_label_set_xalign(the(words), 0.5); return words }
            let tile = pressable(column(5, picture, middle(label(layout.name)), middle(label(layout.words, "muted", "detail"))), "flat", "tile") { workspace.settings.use(layout) }
            add(tile, to: layouts)
            layoutButtons.append((layout, tile))
        }
        add(layouts, to: all)
        add(label("Each brings its own themes, unless you've picked others.", "muted", "detail"), to: all)
        if Icon.file(.earthshine) != nil {
            add(label("Icon", "title"), to: all)
            let grid = gtk_grid_new()!
            gtk_grid_set_column_homogeneous(the(grid), 1)
            for (index, icon) in AppIcon.allCases.enumerated() {
                let picture = gtk_image_new_from_file(Icon.file(icon))!
                gtk_image_set_pixel_size(the(picture), 60)
                let name = label(icon.name, "detail")
                gtk_label_set_xalign(the(name), 0.5)
                let tile = pressable(column(2, picture, name), "flat", "icon-tile") { [unowned owner] in
                    do { try Icon.keep(icon); workspace.settings.icon = icon } catch { owner.tell("Umbra couldn't change its icon", error.localizedDescription) }
                }
                gtk_grid_attach(the(grid), grows(tile), gint(index % 5), gint(index / 5), 1, 1)
                iconButtons.append((icon, tile))
            }
            add(grid, to: all)
        }
        add(label("Text", "title"), to: all)
        let fonts = ["Default"] + Self.fonts(window)
        add(choice("Font", fonts, fonts.firstIndex(of: now.fontName) ?? 0) { workspace.settings.fontName = $0 == 0 ? "" : fonts[$0] }, to: all)
        let size = gtk_spin_button_new_with_range(6, 40, 1)!
        gtk_spin_button_set_value(OpaquePointer(size), now.fontSize)
        on(size, "value-changed") { workspace.settings.fontSize = gtk_spin_button_get_value(OpaquePointer(size)) }
        add(row(10, grows(label("Size")), size), to: all)
        let restores = gtk_check_button_new_with_label("Reopen tabs when Umbra opens")!
        gtk_check_button_set_active(the(restores), now.restoresTabs ? 1 : 0)
        on(restores, "toggled") { workspace.settings.restoresTabs = gtk_check_button_get_active(the(restores)) != 0 }
        add(restores, to: all)
        func check(_ title: String, _ now: Bool, _ set: @escaping @MainActor (Bool) -> Void) {
            let box = gtk_check_button_new_with_label(title)!
            gtk_check_button_set_active(the(box), now ? 1 : 0)
            on(box, "toggled") { set(gtk_check_button_get_active(the(box)) != 0) }
            add(box, to: all)
        }
        add(label("Commands and alerts", "title"), to: all)
        check("Tell me when a long command finishes or fails", now.tellsWhenDone) { workspace.settings.tellsWhenDone = $0 }
        add(choice("Long means more than", Preferences.lengths.map(\.1), Preferences.lengths.firstIndex { $0.0 == now.longCommand } ?? 1) { workspace.settings.longCommand = Preferences.lengths[$0].0 }, to: all)
        check("Tell me when Claude or another program needs me", now.tellsWhenNeeded) { workspace.settings.tellsWhenNeeded = $0 }
        check("Mark each command as worked or failed", now.marksCommands) { workspace.settings.marksCommands = $0 }
        add(label("Alerts come only when you're looking elsewhere. Marks start in new tabs, in bash and zsh. Over SSH, search for “Set Up Command Marks” once for each computer.", "muted", "detail", wraps: true), to: all)
        if !workspace.canLast.isEmpty {
            add(label("Terminals on other devices", "title"), to: all)
            add(label("Keep them running if the connection drops or Umbra quits:", "muted"), to: all)
            for one in workspace.canLast { check(one.name, workspace.lasts(on: one.id)) { workspace.setLasts($0, on: one.id) } }
            add(label("For new terminals. The device needs tmux 3.2 or later. Umbra reconnects by itself, and closing the tab ends the terminal there too.", "muted", "detail", wraps: true), to: all)
        }
        if !workspace.apps.isEmpty {
            add(label("Your other apps", "title"), to: all)
            if workspace.apps.contains(.eclipse) {
                let (spaceRow, space) = field("Space in Eclipse", now.eclipseSpace, "The one you're in")
                on(space, "changed") { workspace.settings.eclipseSpace = text(of: space) }
                gtk_widget_set_visible(spaceRow, now.pagesInEclipse ? 1 : 0)
                add(choice("Open web pages in", ["Your usual browser", "Eclipse"], now.pagesInEclipse ? 1 : 0) { workspace.settings.pagesInEclipse = $0 == 1; gtk_widget_set_visible(spaceRow, $0 == 1 ? 1 : 0) }, to: all)
                add(spaceRow, to: all)
            }
            if workspace.apps.contains(.hop) {
                func check(_ title: String, _ words: String, _ isOn: Bool, _ set: @escaping @MainActor (Bool) -> Void) {
                    let box = gtk_check_button_new_with_label(title)!
                    gtk_check_button_set_active(the(box), isOn ? 1 : 0)
                    on(box, "toggled") { set(gtk_check_button_get_active(the(box)) != 0) }
                    add(box, to: all)
                    add(label(words, "muted", "detail", wraps: true), to: all)
                }
                check("Show alerts in Hop", "Hop gets the tab's name and what happened, never the command. If Hop doesn't show one within 2 seconds, Umbra does. Hop 1.10.0 can't show them yet, so they'd all come 2 seconds late.", now.alertsInHop) { workspace.settings.alertsInHop = $0 }
                check("List snippets in Hop", "Only their names. Hop opens one here, and you copy or run it.", now.snippetsInHop) { workspace.settings.snippetsInHop = $0 }
            }
            add(label(workspace.appsWords, "muted", "detail", wraps: true), to: all)
        }
        add(label("Updates", "title"), to: all)
        let checks = gtk_check_button_new_with_label("Check for updates once a day")!
        gtk_check_button_set_active(the(checks), now.checksForUpdates ? 1 : 0)
        on(checks, "toggled") { workspace.settings.checksForUpdates = gtk_check_button_get_active(the(checks)) != 0 }
        add(checks, to: all)
        newsButton = button("Check Now", "plain", "compact") { if workspace.updater.button == nil { workspace.updater.check(asked: true) } else { workspace.updater.show() } }
        gtk_widget_set_valign(newsButton, GTK_ALIGN_START)
        add(row(10, grows(news), newsButton), to: all)
        func line(_ words: String, _ buttons: (String, @MainActor () -> Void)...) {
            let one = row(8, grows(label(words, "muted", wraps: true)))
            for (title, run) in buttons { let button = button(title, "plain", "compact", run: run); gtk_widget_set_valign(button, GTK_ALIGN_CENTER); add(button, to: one) }
            add(one, to: all)
        }
        add(label("Backup and help", "title"), to: all)
        line("Your settings, hosts, snippets and workspaces in one file", ("Back Up…", { workspace.backUp() }), ("Restore…", { workspace.restoreBackup() }))
        add(label("Umbra also keeps a copy before each new version. Restore opens those.", "muted", "detail", wraps: true), to: all)
        line("Something wrong, or an idea?", ("Show Logs", { workspace.showLogs() }), ("Send Feedback…", { [unowned owner] in owner.showFeedback(crashed: false) }))
        line("What each version brought", ("What's New…", { [unowned owner] in owner.showNews() }))
        add(label("AI", "title"), to: all)
        if let problem = workspace.aiProblem { add(label(problem, "bad", wraps: true), to: all) }
        add(label("To let Claude Code use Umbra, run this once in a terminal:", wraps: true), to: all)
        let copy = button("Copy", "plain", "compact") { [window] in copyText(Self.connect, from: window) }
        gtk_widget_set_valign(copy, GTK_ALIGN_START)
        add(row(8, grows(styled(label(Self.connect, "code", "detail", wraps: true, selectable: true), "command")), copy), to: all)
        add(label("It uses your Claude subscription. AIs see only the terminals they open and the ones you share.", "muted", "detail", wraps: true), to: all)
        gtk_window_set_child(the(window), scrolls(all))
        let keys = gtk_shortcut_controller_new()!
        gtk_shortcut_controller_add_shortcut(keys, gtk_shortcut_new(gtk_keyval_trigger_new(guint(GDK_KEY_Escape), GdkModifierType(rawValue: 0)), gtk_named_action_new("window.close")))
        gtk_widget_add_controller(window, keys)
        draw()
        present()
        // Nothing outlined until you use the keyboard.
        gtk_window_set_focus(the(window), nil)
    }

    private static func fonts(_ widget: Widget) -> [String] {
        var families: UnsafeMutablePointer<UnsafeMutablePointer<PangoFontFamily>?>?
        var count: gint = 0
        pango_context_list_families(gtk_widget_get_pango_context(widget), &families, &count)
        defer { g_free(families) }
        return (0..<Int(count)).compactMap { families?[$0] }.filter { pango_font_family_is_monospace($0) != 0 }.map { String(cString: pango_font_family_get_name($0)) }.sorted()
    }

    func present() { gtk_window_present(the(window)) }
    func draw() {
        let now = owner.workspace.settings, updater = owner.workspace.updater
        gtk_label_set_text(the(news), updater.words)
        gtk_button_set_label(the(newsButton), updater.button.map { $0 == "Update" ? "Update…" : $0 } ?? "Check Now")
        gtk_widget_set_sensitive(newsButton, updater.state == .checking ? 0 : 1)
        func mark(_ tile: Widget, _ isChosen: Bool) { if isChosen { gtk_widget_add_css_class(tile, "chosen") } else { gtk_widget_remove_css_class(tile, "chosen") } }
        for (theme, tile) in themeButtons { mark(tile, theme.name == (theme.isDark ? now.darkTheme : now.lightTheme)) }
        for (layout, tile) in layoutButtons { mark(tile, layout == now.layout) }
        for (icon, tile) in iconButtons { mark(tile, icon == now.icon) }
    }
}
