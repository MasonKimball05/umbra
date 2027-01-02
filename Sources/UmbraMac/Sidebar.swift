import SwiftUI
import UmbraCore

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    let isShort: Bool

    var body: some View {
        let theme = model.theme, workspace = model.workspace
        VStack(spacing: 0) {
            HStack(spacing: 0) { WindowDrag(); IconButton(name: "sidebar.left", help: model.tip("Hide the sidebar", .sidebar)) { workspace.settings.showsSidebar = false } }.frame(height: CGFloat(Look.topBar)).padding(.trailing, 8)
            Button { model.showsPalette = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11))
                    Text("Search or connect")
                    Spacer()
                    Text(model.workspace.settings.keys(for: .palette)?.title ?? "").font(.system(size: 11))
                }.font(.system(size: 12.5)).foregroundStyle(theme.faint.color).padding(.horizontal, 9).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(theme.background.color)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border.color)).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PlacesList().padding(.horizontal, 6)
                    if isShort { SideFoot().padding(.top, 10) }
                }.padding(.bottom, isShort ? 0 : 8)
            }.modifier(FadesBelow())
            SideNews()
            if !isShort { SideFoot() }
        }
    }
}

/// Your saved workspaces, devices, hosts, web apps and snippets. Each layout shows them in its own place.
struct PlacesList: View {
    enum Part { case workspaces, devices, hosts, web, snippets }
    @EnvironmentObject var model: AppModel
    var parts: Set<Part> = [.workspaces, .devices, .hosts, .web, .snippets]
    var on: Theme?
    /// Called once something here has been used.
    var used: () -> Void = {}
    private var theme: Theme { on ?? model.theme }

    var body: some View {
        let workspace = model.workspace
        if parts.contains(.devices) {
            heading("Your devices", adds: "Health", icon: "waveform.path.ecg") { used(); workspace.showHealth() }
            if !workspace.isTailscaleOn { note("Turn on Tailscale to see your devices here.") }
            ForEach(workspace.devices) { device in
                Row(theme: theme, icon: Self.icon(device), title: device.name, detail: device.isMe ? "This \(device.kind)" : device.isOnline ? device.kind : "\(device.kind), offline", trouble: workspace.trouble(device), isLit: device.isOnline,
                    sides: doors(device)) {
                    model.go(device)
                    used()
                }
                .contextMenu { DeviceMenu(device: device) }
            }
        }
        if parts.contains(.hosts) {
            heading("Hosts") { model.edit(host: nil) }
            if workspace.hosts.isEmpty { note("Save other computers you connect to.") }
            ForEach(workspace.hosts) { host in
                Row(theme: theme, icon: "network", title: host.name, detail: SSHTarget(host).label, trouble: workspace.trouble(host), isLit: true, sides: terminal { workspace.open(host); used() } + [("Files", "Browse its files", { browse(host) })] + web(workspace.machine(host))) { workspace.open(host); used() }
                    .contextMenu {
                        Button("Open Terminal") { workspace.open(host) }
                        Button("Browse Files") { browse(host) }
                        Button("Web Apps…") { workspace.showWebApps(workspace.machine(host)) }
                        Button("Device Health…") { workspace.showHealth() }
                        Button("Edit…") { model.edit(host: host) }
                        Divider()
                        Button("Delete…", role: .destructive) { model.confirm("Delete “\(host.name)”?", "Only the saved entry goes. Nothing changes on that computer.", yes: "Delete") { workspace.delete(host) } }
                    }
            }
        }
        if parts.contains(.web) { webApps }
        if parts.contains(.snippets) { snippets }
        if parts.contains(.workspaces) { sets }
    }

    private var sets: some View {
        let workspace = model.workspace
        return Group {
            heading("Workspaces", adds: "Save Tabs") { used(); workspace.saveSet() }
            if workspace.sets.isEmpty { note("Save the tabs you have open, to open them together again.") }
            ForEach(workspace.sets) { set in
                Row(theme: theme, icon: "square.stack", title: set.name, detail: set.words, isLit: true, sides: [("Open", "Open these tabs beside the ones you have", { workspace.open(set); used() })]) { workspace.open(set); used() }
                    .contextMenu {
                        Button("Open") { workspace.open(set) }
                        Button("Replace with Open Tabs…") { workspace.replace(set) }
                        Button("Rename…") { workspace.rename(set) }
                        Divider()
                        Button("Delete…", role: .destructive) { workspace.delete(set) }
                    }
            }
        }
    }

    private var webApps: some View {
        let workspace = model.workspace, apps = workspace.webApps
        return Group {
            heading("Web apps") { used(); workspace.showWebApps() }
            if apps.saved.isEmpty { note("Save pages your devices serve, to open them in one press.") }
            ForEach(apps.saved) { one in
                let tunnel = apps.tunnel(one), open = { apps.open(one); used() }
                Row(theme: theme, icon: "globe", title: one.name, detail: apps.words(one), isLit: true, sides: tunnel.map { tunnel in [("Close", "Close the connection. The app itself goes on there.", { apps.stop(tunnel) })] } ?? (on == nil ? [] : [("Open", "Open it in your browser", open)]), run: open)
                    .contextMenu {
                        Button("Open") { apps.open(one) }
                        if let tunnel { Button("Close") { apps.stop(tunnel) } }
                        Button("Rename…") { workspace.rename(one) }
                        Divider()
                        Button("Remove…", role: .destructive) { workspace.delete(one) }
                    }
            }
        }
    }

    private var snippets: some View {
        let workspace = model.workspace
        return Group {
            heading("Snippets") { model.edit(snippet: nil) }
            if workspace.snippets.isEmpty { note("Keep commands you use often.") }
            ForEach(workspace.snippets) { snippet in
                Row(theme: theme, icon: snippet.runs ? "play" : "text.cursor", title: snippet.name, detail: snippet.command.replacingOccurrences(of: "\n", with: " ⏎ "), isLit: true, sides: several(snippet) + [("Edit", "Change this snippet", { model.edit(snippet: snippet) })]) { workspace.use(snippet); model.focusTerminal(); used() }
                    .contextMenu {
                        Button("Run on Several Devices…") { workspace.showRuns(snippet) }
                        Button("Edit…") { model.edit(snippet: snippet) }
                        Button("Delete…", role: .destructive) { model.confirm("Delete “\(snippet.name)”?", "This can't be undone.", yes: "Delete") { workspace.delete(snippet) } }
                    }
            }
            // A roomy list has it on every row.
            if on == nil, !workspace.snippets.isEmpty { Row(theme: theme, icon: "rectangle.split.2x1", title: "Run on Several Devices", detail: "See each result side by side", isLit: true, sides: []) { workspace.showRuns(); used() } }
        }
    }

    static func icon(_ device: Device) -> String {
        switch device.system {
        case "macOS": "laptopcomputer"
        case "iOS": device.name.lowercased().contains("ipad") ? "ipad" : "iphone"
        case "android": "candybarphone"
        case "windows": "pc"
        case "tvOS": "appletv"
        default: "server.rack"
        }
    }

    /// The island has room to say both things a computer can do. In a sidebar, pressing its name opens a terminal.
    private func terminal(_ run: @escaping () -> Void) -> [Door] { on == nil ? [] : [("Terminal", "Open a terminal on it", run)] }
    private func doors(_ device: Device) -> [Door] {
        let opens = device.isMe || device.takesSSH ? terminal { model.go(device); used() } : []
        return opens + (device.isMe ? [] : [(device.takesSSH ? "Files" : "Send", device.takesSSH ? "Browse its files" : "Send it files", { model.files(device); used() })]) + web(model.workspace.machine(device))
    }

    private func web(_ machine: Machine?) -> [Door] { on == nil || machine == nil ? [] : [("Web", "Open its web apps in your browser", { model.workspace.showWebApps(machine); used() })] }
    private func several(_ snippet: Snippet) -> [Door] { on == nil ? [] : [("Run on…", "Run it on several devices at once", { model.workspace.showRuns(snippet); used() })] }

    private func browse(_ host: SavedHost) { model.workspace.openFiles(.device(SSHTarget(host), name: host.name)); used() }

    private func heading(_ title: String, adds: String = "Add", icon: String = "plus", add: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.faint.color)
            Spacer()
            if let add { Button(action: add) { HStack(spacing: 4) { Image(systemName: icon).font(.system(size: 9.5, weight: .semibold)); Text(adds).font(.system(size: 11.5)) }.padding(.horizontal, 6).frame(height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(theme.faint.color).accessibilityLabel(adds == "Add" ? "Add to \(title)" : adds) }
        }.padding(.leading, 10).padding(.trailing, 4).frame(height: 22).padding(.top, 14).padding(.bottom, 2)
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(theme.faint.color).padding(.horizontal, 10).padding(.vertical, 3) }

    private struct Row: View {
        let theme: Theme
        let icon: String, title: String, detail: String
        /// Said instead of the detail.
        var trouble: String?
        let isLit: Bool
        let sides: [Door]
        let run: () -> Void
        @State private var isHovered = false
        var body: some View {
            Button(action: run) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 14)).frame(width: 20).foregroundStyle(isLit ? theme.accent.color : theme.faint.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13)).foregroundStyle(isLit ? theme.text.color : theme.faint.color)
                        Text(trouble ?? detail).font(.system(size: 11)).foregroundStyle((trouble == nil ? theme.faint : theme.warning).color)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10).padding(.trailing, CGFloat(sides.reduce(8) { $0 + $1.title.count * 7 + 22 })).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 8).fill(isHovered ? theme.hover : .clear)).contentShape(Rectangle())
            }.buttonStyle(.plain)
            .overlay(alignment: .trailing) {
                HStack(spacing: 5) {
                    ForEach(sides, id: \.title) { door in
                        Button(action: door.run) {
                            Text(door.title).font(.system(size: 11, weight: .medium)).foregroundStyle(theme.text.color).padding(.horizontal, 8).frame(height: 21)
                                .background(RoundedRectangle(cornerRadius: 6).fill(theme.text.color.opacity(0.11))).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(door.help).accessibilityLabel("\(door.title): \(title)")
                    }
                }.padding(.trailing, 7)
            }
            .onHover { isHovered = $0 }
        }
    }
}

/// Something a place can do, on a button of its own.
typealias Door = (title: String, help: String, run: () -> Void)

struct DeviceMenu: View {
    @EnvironmentObject var model: AppModel
    let device: Device
    var body: some View {
        if device.isMe { Button("New Terminal") { model.workspace.newTab(.local(folder: nil)) } } else if device.takesSSH { Button("Open Terminal") { model.workspace.open(device) } }
        if !device.isMe { Button(device.takesSSH ? "Browse Files" : "Send Files…") { model.files(device) } }
        if let machine = model.workspace.machine(device) { Button("Web Apps…") { model.workspace.showWebApps(machine) } }
        if device.isMe || model.workspace.machine(device) != nil { Button("Device Health…") { model.workspace.showHealth() } }
        Button("Copy Address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(device.address, forType: .string) }
    }
}
