import SwiftUI
import UmbraCore

private extension Machine { @MainActor func icon(_ workspace: Workspace) -> String { target == nil ? "laptopcomputer" : workspace.devices.first { $0.target(workspace.config) == target }.map(PlacesList.icon) ?? "network" } }

struct WebAppsPage: View {
    static let title = "Web Apps"
    @EnvironmentObject var model: AppModel
    @State private var typed = ""
    @State private var wrong: String?

    var body: some View {
        let theme = model.theme, workspace = model.workspace, apps = workspace.webApps
        VStack(alignment: .leading, spacing: 14) {
            Text("Pages your other computers serve, opened in your browser through SSH. Only this computer can reach them, and they close when Umbra does.").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            if !apps.tunnels.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Open now").fontWeight(.semibold)
                    ForEach(apps.tunnels) { open($0, workspace, theme) }
                }
            }
            let kept = apps.saved.filter { apps.tunnel($0) == nil }
            if !kept.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved").fontWeight(.semibold)
                    ScrollView { VStack(spacing: 0) { ForEach(kept) { saved($0, workspace, theme) } } }.frame(height: CGFloat(min(kept.count, 4)) * 35).scrollBounceBehavior(.basedOnSize)
                }
            }
            HStack(spacing: 8) {
                Text("On").fontWeight(.semibold)
                chooser(workspace, apps, theme)
                if apps.isLooking { ProgressView().controlSize(.small); Text("Looking for what's running").foregroundStyle(theme.muted.color) }
                Spacer()
                if let machine = apps.machine { Button("Look Again") { apps.look(at: machine) }.quiet(theme).disabled(apps.isLooking) }
            }
            if let problem = apps.problem { Text(problem).foregroundStyle(theme.warning.color).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            ScrollView { list(workspace, theme) }.frame(maxHeight: .infinity)
            if apps.machine != nil { byHand(apps, theme) }
        }
    }

    private func chooser(_ workspace: Workspace, _ apps: WebApps, _ theme: Theme) -> some View {
        Menu {
            ForEach(workspace.machines) { machine in Button(machine.name + (machine.isOnline ? "" : " (offline)")) { apps.look(at: machine) } }
        } label: {
            HStack(spacing: 5) { Text(apps.machine?.name ?? "Choose a device"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.muted.color).accessibilityHidden(true) }.fontWeight(.medium).foregroundStyle(theme.text.color)
                .padding(.horizontal, 10).frame(height: 26).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.raised.color)).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func saved(_ one: SavedWebApp, _ workspace: Workspace, _ theme: Theme) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: one.name).lineLimit(1)
                Text(verbatim: workspace.webApps.words(one)).font(.system(size: 12)).foregroundStyle(theme.muted.color).lineLimit(1)
                Spacer(minLength: 8)
                Button("Rename…") { workspace.rename(one) }.quiet(theme).accessibilityLabel("Rename \(one.name)")
                Button("Remove…") { workspace.delete(one) }.quiet(theme).accessibilityLabel("Remove \(one.name)")
                Button("Open") { workspace.webApps.open(one) }.main(theme).accessibilityLabel("Open \(one.name)")
            }.padding(.horizontal, 2).frame(height: 34)
            Rectangle().fill(theme.border.color).frame(height: 1)
        }
    }

    private func open(_ tunnel: Tunnel, _ workspace: Workspace, _ theme: Theme) -> some View {
        let apps = workspace.webApps
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: tunnel.name).lineLimit(1)
                Text(verbatim: "\(tunnel.machine.name), port \(tunnel.listener.port). \(tunnel.words)").font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(1).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if tunnel.isPage { if let one = apps.saved(tunnel) { Button("Rename…") { workspace.rename(one) }.quiet(theme) } else { Button("Save…") { workspace.save(tunnel) }.quiet(theme).help("List it with your devices, to open it in one press") } }
            Button("Show") { apps.show(tunnel) }.main(theme).disabled(tunnel.state != .open).help("Show it in your browser")
            Button("Close") { apps.stop(tunnel) }.quiet(theme).help("Close the connection. The app itself goes on there.")
        }.padding(.horizontal, 12).frame(height: 46).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
    }

    @ViewBuilder private func list(_ workspace: Workspace, _ theme: Theme) -> some View {
        let apps = workspace.webApps, rows = apps.rows
        // A lazy list redraws a row only when something it was given has changed.
        let unsaved = Set(rows.filter { apps.saved($0) == nil }.map(\.id))
        VStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Text(verbatim: row.name).lineLimit(1)
                    Text(verbatim: row.detail).font(.system(size: 12)).foregroundStyle(theme.muted.color).lineLimit(1)
                    Spacer(minLength: 8)
                    if unsaved.contains(row.id) { Button("Save…") { workspace.save(row) }.quiet(theme).accessibilityLabel("Save \(row.name)") }
                    Button("Open") { if let machine = apps.machine { apps.open(row.listener, on: machine, name: row.name) } }.quiet(theme).accessibilityLabel("Open \(row.name)")
                }.padding(.horizontal, 2).frame(height: 34)
                Rectangle().fill(theme.border.color).frame(height: 1)
            }
            if rows.isEmpty, apps.machine != nil, !apps.isLooking, apps.problem == nil { Text(apps.tunnels.isEmpty ? "Nothing there is waiting for connections." : "Nothing else there is waiting for connections.").foregroundStyle(theme.muted.color).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
        }
    }

    private func byHand(_ apps: WebApps, _ theme: Theme) -> some View {
        HStack(spacing: 8) {
            Text("Another port")
            TextField("Port", text: $typed, prompt: Text("8080")).textFieldStyle(.plain).padding(.horizontal, 9).frame(width: 80, height: 26)
                .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color)).overlay(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).strokeBorder(theme.border.color))
                .onSubmit { go(apps) }
            Button("Open") { go(apps) }.quiet(theme).disabled(typed.isEmpty)
            if let wrong { Text(wrong).foregroundStyle(theme.warning.color) }
            Spacer()
        }
    }
    private func go(_ apps: WebApps) { wrong = apps.open(typed: typed); if wrong == nil { typed = "" } }
}

struct RunsPage: View {
    static let title = "Run on Several Devices"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme, workspace = model.workspace, runs = workspace.runs
        HStack(alignment: .top, spacing: 20) {
            choices(workspace, runs, theme).frame(width: 230)
            VStack(alignment: .leading, spacing: 10) {
                if runs.results.isEmpty { Text("What each device prints shows here, side by side.").foregroundStyle(theme.muted.color).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else {
                    Text(verbatim: runs.ran).font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.muted.color).lineLimit(2).textSelection(.enabled)
                    GeometryReader { room in results(runs, theme, room.size) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func choices(_ workspace: Workspace, _ runs: SnippetRuns, _ theme: Theme) -> some View {
        let machines = [workspace.thisMachine] + workspace.machines, chosen = machines.filter { runs.chosen.contains($0.id) }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Snippet").fontWeight(.semibold)
            if workspace.snippets.isEmpty {
                Text("Save a command as a snippet first.").foregroundStyle(theme.muted.color)
                Button("New Snippet…") { model.edit(snippet: nil) }.quiet(theme)
            } else {
                Picker("Snippet", selection: Binding { runs.snippet?.id ?? "" } set: { id in runs.snippet = workspace.snippets.first { $0.id == id } }) {
                    ForEach(workspace.snippets) { Text($0.name).tag($0.id) }
                }.labelsHidden().disabled(runs.isRunning)
                if let snippet = runs.snippet {
                    ForEach(snippet.blanks, id: \.self) { name in Field(title: name, text: Binding { runs.values[name] ?? "" } set: { runs.fill(name, $0) }).disabled(runs.isRunning) }
                    CommandBox(text: runs.preview)
                    if let problem = runs.problem { Text(problem).foregroundStyle(theme.warning.color).fixedSize(horizontal: false, vertical: true) }
                }
                if let risk = runs.risk { Text("⚠ \(risk)").foregroundStyle(theme.warning.color) }
            }
            Text("Devices").fontWeight(.semibold).padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(machines) { machine in
                        Toggle(isOn: Binding { runs.chosen.contains(machine.id) } set: { runs.choose(machine, $0) }) {
                            Text(verbatim: machine.name + (machine.isOnline ? "" : " (offline)")).foregroundStyle((machine.isOnline ? theme.text : theme.muted).color).lineLimit(1)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity)
            Text("It can't answer questions there, such as sudo asking for a password.").font(.system(size: 11.5)).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            if runs.isRunning { Button("Stop") { runs.stop() }.quiet(theme) } else {
                Button(chosen.count < 2 ? "Run" : "Run on \(chosen.count) Devices") { runs.run(on: chosen) }.main(theme).disabled(chosen.isEmpty || !runs.isReady)
            }
        }
    }

    /// As many side by side as fit, filling the room there is.
    private func results(_ runs: SnippetRuns, _ theme: Theme, _ room: CGSize) -> some View {
        let count = runs.results.count, across = max(1, min(count, Int(room.width / 260))), down = (count + across - 1) / across
        let height = max(170, (room.height - CGFloat(down - 1) * 10) / CGFloat(down))
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: across), spacing: 10) {
                ForEach(runs.results) { card($0, theme).frame(height: height) }
            }
        }
    }

    private func card(_ result: SnippetRuns.Result, _ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: result.machine.name).fontWeight(.semibold).lineLimit(1)
                    Text(verbatim: result.words).font(.system(size: 11.5)).foregroundStyle((result.isGood ? theme.ansi[2] : result.isRunning || result.state == .stopped ? theme.muted : theme.ansi[1]).color).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if result.isRunning { ProgressView().controlSize(.small) } else if !result.text.isEmpty { Button("Copy") { model.copy(result.text) }.quiet(theme).accessibilityLabel("Copy what \(result.machine.name) printed") }
            }.padding(10)
            Rectangle().fill(theme.border.color).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if result.isCut { Text("Only the last part is shown.").foregroundStyle(theme.muted.color) }
                    Text(verbatim: result.shown).font(.system(size: 11.5, design: .monospaced)).foregroundStyle((result.text.isEmpty ? theme.muted : theme.text).color).textSelection(.enabled)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color)).overlay(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).strokeBorder(theme.border.color))
    }
}

struct HealthPage: View {
    static let title = "Device Health"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme, workspace = model.workspace, health = workspace.health
        VStack(alignment: .leading, spacing: 14) {
            Text(Workspace.healthWords).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            ScrollView { VStack(spacing: 10) { ForEach(workspace.healthMachines) { card($0, workspace, theme) } } }.frame(maxHeight: .infinity).scrollBounceBehavior(.basedOnSize)
            HStack { Spacer(); Button("Check Again") { workspace.checkHealth() }.quiet(theme).disabled(health.isChecking) }
        }
    }

    private func card(_ machine: Machine, _ workspace: Workspace, _ theme: Theme) -> some View {
        let health = workspace.health, entry = health.entries[machine.id], radius = CGFloat(theme.layout.controlRadius)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: machine.icon(workspace)).frame(width: 20).foregroundStyle((machine.isOnline ? theme.accent : theme.faint).color).accessibilityHidden(true)
                Text(verbatim: machine.name).fontWeight(.semibold).lineLimit(1)
                Text(verbatim: health.words(machine)).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(1)
                if entry?.isChecking == true { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                Toggle("Keep checking", isOn: Binding { workspace.watches(machine.id) } set: { workspace.setWatches($0, on: machine.id) }).fixedSize()
                    .help("Ask every 30 minutes, and tell me when a disk is nearly full").accessibilityLabel("Keep checking \(machine.name)")
            }.frame(minHeight: 22)
            if let problem = entry?.problem { Text(verbatim: problem).foregroundStyle(theme.warning.color).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if let report = entry?.report, machine.isOnline {
                ForEach(Array(report.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 10) {
                        Text(verbatim: row.name).foregroundStyle(theme.muted.color).lineLimit(1).truncationMode(.middle).frame(width: 130, alignment: .leading).help(row.name)
                        if let share = row.share {
                            Capsule().fill(theme.border.color).frame(width: 110, height: 5).overlay(alignment: .leading) { Capsule().fill((row.isBad ? theme.warning : theme.accent).color).frame(width: max(5, 110 * share)) }
                                .accessibilityLabel("\(Int((share * 100).rounded()))% used")
                        }
                        Text(verbatim: row.words).foregroundStyle((row.isBad ? theme.warning : theme.text).color).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.system(size: 12.5))
                }
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: radius).fill(theme.chrome.color)).overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(theme.border.color))
    }
}
