import SwiftUI
import UmbraCore

struct FilesView: View {
    @EnvironmentObject var model: AppModel
    let files: FileBrowser

    var body: some View {
        let theme = model.theme
        VStack(spacing: CGFloat(Look.gap)) {
            HStack(spacing: CGFloat(Look.gap)) {
                PaneView(files: files, pane: files.left, other: files.right) { copy(files.left) }
                PaneView(files: files, pane: files.right, other: files.left) { copy(files.right) }
            }
            if files.isCopying || files.result != nil {
                HStack(spacing: 12) {
                    if let progress = files.progress {
                        Bar(share: progress.total > 0 ? progress.share : 0).frame(width: 180)
                        Text(progress.file.isEmpty ? "Getting ready…" : "Copying \(progress.file)").lineLimit(1).truncationMode(.middle)
                        if progress.total > 0 { Text("\(size(progress.done)) of \(size(progress.total))").monospacedDigit().foregroundStyle(theme.muted.color) }
                        Spacer()
                        Button("Stop") { files.stopCopying() }.quiet(theme)
                    } else { Text(files.result ?? "").textSelection(.enabled); Spacer() }
                }.font(.system(size: 12.5)).padding(.horizontal, 14).frame(minHeight: 40).panel(theme)
            }
        }
    }

    private struct Bar: View {
        @EnvironmentObject var model: AppModel
        let share: Double
        var body: some View {
            GeometryReader { room in Capsule().fill(model.theme.border.color).overlay(alignment: .leading) { Capsule().fill(model.theme.accent.color).frame(width: room.size.width * share) } }.frame(height: 5)
                .accessibilityElement().accessibilityLabel("Copied").accessibilityValue("\(Int(share * 100)) percent")
        }
    }

    private func copy(_ from: FileBrowser.Pane) {
        let there = files.clashes(from: from)
        guard !there.isEmpty else { return files.copy(from: from) }
        let alert = NSAlert()
        alert.messageText = there.count == 1 ? "“\(there[0])” is already there" : "\(there.count) of these are already there"
        alert.informativeText = "Replacing can't be undone. A folder is merged: files with the same name are replaced and others stay."
        for title in ["Keep Both", "Replace", "Skip", "Cancel"] { alert.addButton(withTitle: title) }
        model.show(alert) { [files] in
            switch $0 {
            case .alertFirstButtonReturn: files.copy(from: from, clash: .keepBoth)
            case .alertSecondButtonReturn: files.copy(from: from, clash: .replace)
            case .alertThirdButtonReturn: files.copy(from: from, clash: .skip)
            default: break
            }
        }
    }
}

private func size(_ bytes: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file) }

struct PaneView: View {
    @EnvironmentObject var model: AppModel
    let files: FileBrowser
    let pane: FileBrowser.Pane, other: FileBrowser.Pane
    let copy: () -> Void
    @State private var typed = ""

    var body: some View {
        let theme = model.theme, workspace = model.workspace
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    Button("This Computer") { pane.go(to: .here) }
                    Section("Your devices") {
                        ForEach(workspace.devices.filter { !$0.isMe }) { device in
                            Button(device.name + (device.isOnline ? "" : " (offline)")) { pane.go(to: device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }
                        }
                    }
                    if !workspace.hosts.isEmpty { Section("Hosts") { ForEach(workspace.hosts) { host in Button(host.name) { pane.go(to: .device(SSHTarget(host), name: host.name)) } } } }
                } label: {
                    HStack(spacing: 5) { Text(pane.place?.name ?? "Choose a device").font(.system(size: 13, weight: .semibold)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.muted.color).accessibilityHidden(true) }.foregroundStyle(theme.text.color)
                        .padding(.horizontal, 10).frame(height: 27).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.raised.color)).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Show another device here")
                Spacer()
                if pane.isLoading { ProgressView().controlSize(.small) }
                Menu {
                    Button("New Folder…") { Ask.text("New folder", "", "") { pane.makeFolder($0) } }
                    Toggle("Show Hidden Files", isOn: Binding { pane.showsHidden } set: { pane.showsHidden = $0 })
                    Button("Reload") { pane.reload() }
                } label: { Image(systemName: "ellipsis").foregroundStyle(theme.muted.color).frame(width: 26, height: 24).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }.padding(.leading, 8).padding(.trailing, 8).frame(height: 44)
            if pane.place != nil, !isPhone {
                HStack(spacing: 4) {
                    IconButton(name: "arrow.up", help: "Up one folder", size: 12) { pane.up() }.disabled(pane.path == "/" || pane.path.isEmpty)
                    TextField("Folder", text: $typed).textFieldStyle(.plain).font(.system(size: 12)).padding(.horizontal, 8).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
                        .onSubmit { if typed.hasPrefix("/") { pane.open(typed) } else { typed = pane.path } }
                }.padding(.leading, 8).padding(.trailing, 10).padding(.bottom, 8)
            }
            if let problem = pane.problem {
                HStack { Text(problem).font(.system(size: 12)).textSelection(.enabled); Spacer(); Button("Try Again") { pane.reload() }.quiet(theme) }
                    .padding(10).background(theme.warning.color.opacity(0.15))
            }
            if case .phone(let device) = pane.place {
                Text("Choose files on this computer and copy them here. They arrive on \(device.name) through Tailscale.\nIts own files can't be browsed: it has no SSH.").multilineTextAlignment(.center).foregroundStyle(theme.muted.color).padding(24).frame(maxHeight: .infinity)
            } else if pane.place == nil {
                chooser
            } else {
                List(pane.visible, selection: Binding { pane.selection } set: { pane.selection = $0; model.objectWillChange.send() }) { entry in
                    HStack(spacing: 7) {
                        Image(systemName: icon(entry)).foregroundStyle(entry.kind == .folder ? theme.accent.color : theme.muted.color).frame(width: 16)
                        // With little room, the name matters more than the date.
                        ViewThatFits(in: .horizontal) { words(entry, hasDate: true); words(entry, hasDate: false) }
                    }.font(.system(size: 12.5)).listRowSeparator(.hidden)
                }
                .scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 24)
                .contextMenu(forSelectionType: String.self) { names in
                    if names.count == 1, let entry = pane.entries.first(where: { names.contains($0.name) }) {
                        if entry.kind != .other { Button("Open") { pane.open(entry) } }
                        if pane.place == .here, model.workspace.apps.contains(.perihelion) { Button("Open in Perihelion") { model.workspace.showInPerihelion(Path.join(pane.path, entry.name)) } }
                        Button("Rename…") { Ask.text("Rename", "", entry.name) { pane.rename(entry, to: $0) } }
                    }
                    Button("New Folder…") { Ask.text("New folder", "", "") { pane.makeFolder($0) } }
                } primaryAction: { names in if let entry = pane.entries.first(where: { names.contains($0.name) }) { pane.open(entry) } }
                footer
            }
        }
        .panel(theme)
        .onChange(of: pane.path, initial: true) { typed = pane.path }
    }

    /// Nothing here yet: the computers it could show.
    private var chooser: some View {
        let workspace = model.workspace
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Whose files do you want here?").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
                ForEach(workspace.devices.filter { !$0.isMe }) { device in
                    choice(PlacesList.icon(device), device.name, device.isOnline ? device.kind : "\(device.kind), offline", isLit: device.isOnline) { pane.go(to: device.takesSSH ? .device(device.target(workspace.config), name: device.name) : .phone(device)) }
                }
                ForEach(workspace.hosts) { host in choice("network", host.name, SSHTarget(host).label, isLit: true) { pane.go(to: .device(SSHTarget(host), name: host.name)) } }
                choice("laptopcomputer", "This Computer", "Another folder on this Mac", isLit: true) { pane.go(to: .here) }
            }.padding(.horizontal, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choice(_ icon: String, _ title: String, _ detail: String, isLit: Bool, _ run: @escaping () -> Void) -> some View {
        let theme = model.theme
        return Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14)).frame(width: 20).foregroundStyle(isLit ? theme.accent.color : theme.muted.color)
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 13)); Text(detail).font(.system(size: 11)).foregroundStyle(theme.muted.color) }.lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.muted.color)
            }.padding(.horizontal, 10).frame(height: 42).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var isPhone: Bool { if case .phone = pane.place { true } else { false } }

    /// What's chosen, and the one thing to do with it.
    @ViewBuilder private var footer: some View {
        let chosen = pane.visible.filter { pane.selection.contains($0.name) }
            HStack {
                Text(chosen.isEmpty ? "Select to copy, double-click to open" : chosen.count == 1 ? "1 selected" : "\(chosen.count) selected").font(.system(size: 12)).foregroundStyle(model.theme.muted.color)
                Spacer()
                Button(other.place.map { "Copy to \($0.name)" } ?? "Copy to…") { copy() }.main(model.theme).disabled(chosen.isEmpty || !files.canCopy(from: pane))
            }.padding(.leading, 14).padding(.trailing, 10).frame(height: 44)
    }

    private func words(_ entry: Entry, hasDate: Bool) -> some View {
        HStack(spacing: 7) {
            Text(entry.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Group {
                if entry.kind == .file { Text(size(entry.size)).fixedSize() }
                if hasDate { Text(entry.modified?.formatted(date: .numeric, time: .omitted) ?? "").frame(width: 78, alignment: .trailing) }
            }.foregroundStyle(model.theme.muted.color).font(.system(size: 11))
        }
    }

    private func icon(_ entry: Entry) -> String { switch entry.kind { case .folder: "folder.fill"; case .link: "arrow.up.right"; case .file: "doc"; case .other: "questionmark.square.dashed" } }
}
