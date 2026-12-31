import CGtk
import Foundation
import UmbraCore

private func size(_ bytes: UInt64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB"]
    var value = Double(bytes), unit = 0
    while value >= 1000, unit < units.count - 1 { value /= 1000; unit += 1 }
    return unit == 0 ? "\(bytes) bytes" : String(format: value < 10 ? "%.1f %@" : "%.0f %@", value, units[unit])
}

@MainActor final class FilesView {
    let root = column(Look.gap)
    private let files: FileBrowser
    private unowned let owner: AppWindow
    private let sides: [Side]
    private let bottom = row(10), bar = gtk_progress_bar_new()!, words = label(""), stop: Widget

    init(_ files: FileBrowser, _ owner: AppWindow) {
        self.files = files
        self.owner = owner
        sides = [Side(files.left, owner), Side(files.right, owner)]
        stop = button("Stop", "plain", "compact") { files.stopCopying() }
        let both = grows(row(Look.gap, grows(sides[0].root, down: true), grows(sides[1].root, down: true)), down: true)
        gtk_box_set_homogeneous(the(both), 1)
        add(both, to: root)
        gtk_widget_set_size_request(bar, 160, -1)
        gtk_widget_set_valign(bar, GTK_ALIGN_CENTER)
        for part in [bar, grows(words), stop] { add(part, to: bottom) }
        add(styled(bottom, "bottom", "panel"), to: root)
        sides.forEach { side in
            side.picked = { [unowned self] in drawFooters() }
            side.copy = { [unowned self] in copy($0) }
        }
        draw()
    }

    private func copy(_ from: FileBrowser.Pane) {
        let there = files.clashes(from: from)
        guard !there.isEmpty else { return files.copy(from: from) }
        ask(owner.window, there.count == 1 ? "“\(there[0])” is already there" : "\(there.count) of these are already there", "Replacing can't be undone. A folder is merged: files with the same name are replaced and others stay.", ["Keep Both", "Replace", "Skip", "Cancel"]) { [files] answer in
            let choices: [Transfer.Clash] = [.keepBoth, .replace, .skip]
            if choices.indices.contains(answer) { files.copy(from: from, clash: choices[answer]) }
        }
    }

    private func drawFooters() {
        for (side, other) in [(sides[0], files.right), (sides[1], files.left)] { side.drawFooter(to: other.place?.name, canCopy: files.canCopy(from: side.pane)) }
    }

    func draw() {
        sides.forEach { $0.draw() }
        drawFooters()
        gtk_widget_set_visible(bottom, files.isCopying || files.result != nil ? 1 : 0)
        gtk_widget_set_visible(stop, files.isCopying ? 1 : 0)
        gtk_widget_set_visible(bar, files.isCopying && files.progress!.total > 0 ? 1 : 0)
        if let progress = files.progress {
            gtk_progress_bar_set_fraction(the(bar), progress.share)
            gtk_label_set_text(the(words), (progress.file.isEmpty ? "Getting ready…" : "Copying \(progress.file)") + (progress.total > 0 ? "   \(size(progress.done)) of \(size(progress.total))" : ""))
        } else { gtk_label_set_text(the(words), files.result ?? "") }
    }

    @MainActor final class Side {
        let root = column(0)
        var picked: () -> Void = {}, copy: (FileBrowser.Pane) -> Void = { _ in }
        let pane: FileBrowser.Pane
        private unowned let owner: AppWindow
        private let top = row(6), folder = gtk_entry_new()!, up: Widget, problem = row(8), list = gtk_list_box_new()!, phone = label("", "muted", wraps: true), spinner = gtk_spinner_new()!
        private let chooser = column(0), choices: Widget, scroller: Widget, place: Widget, footer = row(8), footerWords = label("", "muted"), copyWords = label("")
        private var copyButton: Widget!
        private var entries: [Entry] = [], rows: [Widget] = [], topNow = "", problemNow: String?, listNow: String?, isFilling = false

        init(_ pane: FileBrowser.Pane, _ owner: AppWindow) {
            self.pane = pane
            self.owner = owner
            up = icon("go-up-symbolic", "Up one folder") { pane.up() }
            scroller = grows(scrolls(list), down: true)
            choices = grows(scrolls(pads(chooser, 6, 4)), down: true)
            gtk_list_box_set_selection_mode(the(list), GTK_SELECTION_MULTIPLE)
            gtk_list_box_set_activate_on_single_click(the(list), 0)
            _ = styled(root, "panel")
            gtk_widget_set_overflow(root, GTK_OVERFLOW_HIDDEN)
            place = row(4, up, grows(folder))
            add(pads(top, 6, 5), to: root)
            gtk_widget_set_margin_bottom(place, 8); gtk_widget_set_margin_start(place, 8); gtk_widget_set_margin_end(place, 10)
            add(place, to: root)
            add(styled(problem, "problem"), to: root)
            gtk_label_set_justify(the(phone), GTK_JUSTIFY_CENTER)
            add(pads(grows(phone, down: true), 24), to: root)
            add(scroller, to: root)
            add(choices, to: root)
            copyButton = pressable(copyWords, "main", "compact") { [unowned self] in copy(pane) }
            gtk_label_set_ellipsize(the(copyWords), PANGO_ELLIPSIZE_MIDDLE)
            add(grows(footerWords), to: footer)
            add(copyButton, to: footer)
            gtk_widget_set_margin_start(footer, 14); gtk_widget_set_margin_end(footer, 10); gtk_widget_set_margin_top(footer, 9); gtk_widget_set_margin_bottom(footer, 9)
            add(footer, to: root)
            on(folder, "activate") { [unowned self] in if text(of: folder).hasPrefix("/") { pane.open(text(of: folder)) } else { set(folder, pane.path) } }
            on(list, "selected-rows-changed") { [unowned self] in
                guard !isFilling else { return }
                pane.selection = Set(zip(entries, rows).filter { gtk_list_box_row_is_selected(the($1)) != 0 }.map(\.0.name))
                picked()
            }
            // Which row it was is the selected one: a double click selects first.
            on(list, "row-activated") { [unowned self] in if let entry = entries.first(where: { pane.selection.contains($0.name) }), pane.selection.count == 1 { pane.open(entry) } }
        }

        private func places() -> [MenuItem] {
            let workspace = owner.workspace, pane = pane
            var all: [MenuItem] = [.item("This Computer") { pane.go(to: .here) }, .heading("Your devices")]
            all += workspace.devices.filter { !$0.isMe }.map { device in
                .item(device.name + (device.isOnline ? "" : " (offline)")) { pane.go(to: device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }
            }
            if !workspace.hosts.isEmpty { all += [.heading("Hosts")] + workspace.hosts.map { host in .item(host.name) { pane.go(to: .device(SSHTarget(host), name: host.name)) } } }
            return all
        }

        /// What's chosen, and the one thing to do with it.
        func drawFooter(to name: String?, canCopy: Bool) {
            let count = pane.visible.filter { pane.selection.contains($0.name) }.count
            gtk_label_set_text(the(footerWords), count > 0 ? "\(count) selected" : "Select to copy, double-click to open")
            gtk_label_set_text(the(copyWords), name.map { "Copy to \($0)" } ?? "Copy to…")
            gtk_widget_set_sensitive(copyButton, count > 0 && canCopy ? 1 : 0)
        }

        private func newFolder() { owner.askText("New folder", "", "") { [pane] in pane.makeFolder($0) } }

        func draw() {
            let now = "\(pane.place?.name ?? "") \(owner.workspace.devices) \(owner.workspace.hosts) \(pane.showsHidden)"
            if now != topNow {
                topNow = now
                gtk_widget_unparent(spinner)
                empty(top)
                let pane = pane
                add(styled(menuButton(pane.place?.name ?? "Choose a device", places()), "picker"), to: top)
                drawChooser()
                add(grows(row()), to: top)
                add(spinner, to: top)
                add(menuButton(nil, icon: "view-more-symbolic", [
                    .item("New Folder…") { [unowned self] in newFolder() },
                    .item(pane.showsHidden ? "Hide Hidden Files" : "Show Hidden Files") { pane.showsHidden.toggle() },
                    .item("Reload") { pane.reload() },
                ]), to: top)
            }
            gtk_spinner_set_spinning(the(spinner), pane.isLoading ? 1 : 0)
            gtk_widget_set_sensitive(up, pane.path == "/" || pane.path.isEmpty ? 0 : 1)
            if problemNow != pane.problem {
                problemNow = pane.problem
                empty(problem)
                if let text = pane.problem {
                    add(grows(label(text, wraps: true, selectable: true)), to: problem)
                    add(button("Try Again", "plain", "compact") { [pane] in pane.reload() }, to: problem)
                }
            }
            gtk_widget_set_visible(problem, pane.problem == nil ? 0 : 1)
            var isPhone = false
            if case .phone(let device) = pane.place {
                isPhone = true
                gtk_label_set_text(the(phone), "Choose files on this computer and copy them here. They arrive on \(device.name) through Tailscale.\nIts own files can't be browsed: it has no SSH.")
            }
            let isNowhere = pane.place == nil
            gtk_widget_set_visible(place, isPhone || isNowhere ? 0 : 1)
            gtk_widget_set_visible(phone, isPhone ? 1 : 0)
            gtk_widget_set_visible(choices, isNowhere ? 1 : 0)
            gtk_widget_set_visible(footer, isPhone || isNowhere ? 0 : 1)
            gtk_widget_set_visible(scroller, isPhone || isNowhere ? 0 : 1)
            let shown = pane.visible, all = "\(pane.path) \(shown)"
            if all != listNow { if listNow?.hasPrefix(pane.path + " ") != true { set(folder, pane.path) }; listNow = all; fill(shown) }
        }

        /// Nothing here yet: the computers it could show.
        private func drawChooser() {
            empty(chooser)
            guard pane.place == nil else { return }
            add(pads(label("Whose files do you want here?", "title"), 10, 8), to: chooser)
            let workspace = owner.workspace, pane = pane
            func choice(_ picture: String, _ title: String, _ detail: String, isLit: Bool = true, _ run: @escaping @MainActor () -> Void) {
                let image = styled(gtk_image_new_from_icon_name(picture)!, isLit ? "accent" : "muted")
                let words = grows(column(0, label(title), label(detail, "muted", "detail")))
                gtk_widget_set_valign(words, GTK_ALIGN_CENTER)
                add(pressable(row(12, image, words, styled(gtk_image_new_from_icon_name("go-next-symbolic")!, "muted")), "flat", "choice", run: run), to: chooser)
            }
            for device in workspace.devices where !device.isMe {
                choice(AppWindow.deviceIcon(device), device.name, device.isOnline ? device.kind : "\(device.kind), offline", isLit: device.isOnline) { pane.go(to: device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }
            }
            for host in workspace.hosts { choice("network-server-symbolic", host.name, SSHTarget(host).label) { pane.go(to: .device(SSHTarget(host), name: host.name)) } }
            choice("computer-symbolic", "This Computer", "Another folder here") { pane.go(to: .here) }
        }

        private func fill(_ shown: [Entry]) {
            isFilling = true
            entries = shown
            let focus = gtk_window_get_focus(the(owner.window)), hadFocus = focus.map { $0 == list || gtk_widget_is_ancestor($0, list) != 0 } ?? false
            gtk_list_box_remove_all(the(list))
            let dates = DateFormatter()
            dates.dateStyle = .short
            rows = shown.map { entry in
                let picture = gtk_image_new_from_icon_name(entry.kind == .folder ? "folder-symbolic" : entry.kind == .link ? "emblem-symbolic-link" : "text-x-generic-symbolic")!
                let name = grows(label(entry.name))
                gtk_label_set_ellipsize(the(name), PANGO_ELLIPSIZE_MIDDLE)
                let content = row(8, styled(picture, entry.kind == .folder ? "accent" : "muted"), name, entry.kind == .file ? label(size(entry.size), "muted", "detail") : nil, label(entry.modified.map(dates.string) ?? "", "muted", "detail"))
                let item = gtk_list_box_row_new()!
                gtk_list_box_row_set_child(the(item), content)
                onMenu(item) { [unowned self] in
                    var items: [MenuItem] = []
                    if entry.kind != .other { items.append(.item("Open") { [pane] in pane.open(entry) }) }
                    if pane.place == .here, owner.workspace.apps.contains(.perihelion) { items.append(.item("Open in Perihelion") { [unowned self] in owner.workspace.showInPerihelion(Path.join(pane.path, entry.name)) }) }
                    items.append(.item("Rename…") { [unowned self] in owner.askText("Rename", "", entry.name) { [pane] in pane.rename(entry, to: $0) } })
                    return items + [.item("New Folder…") { [unowned self] in newFolder() }]
                }
                gtk_list_box_append(the(list), item)
                return item
            }
            // Left alone, the keyboard's place goes to the first row and picks it, so it could be copied by mistake.
            if hadFocus { gtk_widget_grab_focus(rows.first ?? list) }
            gtk_list_box_unselect_all(the(list))
            for (entry, item) in zip(entries, rows) where pane.selection.contains(entry.name) { gtk_list_box_select_row(the(list), the(item)) }
            isFilling = false
        }
    }
}
