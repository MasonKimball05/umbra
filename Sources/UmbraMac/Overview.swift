import SwiftUI
import UmbraCore

/// To the next terminal that wants you. There only when one does.
struct NextButton: View {
    @EnvironmentObject var model: AppModel
    var fills = false, showsWords = true
    var body: some View {
        let theme = model.theme, shape = RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius))
        if let title = model.workspace.nextButton {
            Button { model.workspace.goToNext() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bell.badge").font(.system(size: 12.5)).foregroundStyle(theme.warning.color)
                    if showsWords { Text(title).font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize() } else { Text("\(model.workspace.nextCount)").font(.system(size: 12.5, weight: .semibold)).monospacedDigit() }
                }.foregroundStyle(theme.text.color).padding(.horizontal, showsWords ? 10 : 7).frame(maxWidth: fills ? .infinity : nil).frame(height: 28)
                    .background(shape.fill(theme.warning.color.opacity(0.16))).overlay(shape.strokeBorder(theme.warning.color.opacity(0.5))).contentShape(Rectangle())
            }.buttonStyle(.plain).help(model.tip(Workspace.nextHelp, .nextForYou)).accessibilityLabel(title)
        }
    }
}

/// The ways to your terminals and past commands, by name.
struct TerminalDoors: View {
    @EnvironmentObject var model: AppModel
    let theme: Theme
    var hasAll = true
    var used: () -> Void = {}
    var body: some View {
        HStack(spacing: 8) {
            if hasAll { Button("All Terminals") { used(); model.showOverview() }.quiet(theme).help(model.tip("What each is doing, and where", .allTerminals)) }
            Button("Command History") { used(); model.showHistory() }.quiet(theme).help(model.tip("Find a command and run it again", .history))
            Button("Reopen Closed Tab") { used(); model.workspace.reopenTab() }.quiet(theme).disabled(!model.workspace.canReopen).help(model.tip("With a new shell", .reopenTab))
            Spacer(minLength: 0)
        }
    }
}

struct OverviewPage: View {
    static let title = "All Terminals"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme, workspace = model.workspace, all = workspace.glances
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Workspace.words(all)).foregroundStyle(theme.muted.color)
                Spacer()
                Button(Workspace.nextHelp) { workspace.goToNext() }.main(theme).disabled(workspace.nextButton == nil)
            }
            ScrollView {
                VStack(spacing: 2) { ForEach(all) { GlanceRow(one: $0, theme: theme) } }
            }.frame(maxHeight: .infinity)
            TerminalDoors(theme: theme, hasAll: false)
        }
    }
}

private struct GlanceRow: View {
    @EnvironmentObject var model: AppModel
    let one: Glance, theme: Theme
    @State private var isHovered = false
    var body: some View {
        Button { model.workspace.go(to: one.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: one.isShared ? "sparkles" : one.isRemote ? "network" : "terminal").font(.system(size: 14)).foregroundStyle(one.isShared ? theme.ai.color : theme.accent.color).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(verbatim: one.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        if one.isInFront { Text("In front").font(.system(size: 11)).foregroundStyle(theme.muted.color) }
                    }
                    Text(verbatim: one.doing).lineLimit(1).truncationMode(.tail)
                    HStack(spacing: 10) {
                        Text(verbatim: one.place).lineLimit(1).truncationMode(.middle)
                        if let branch = one.branch { HStack(spacing: 4) { Image(systemName: "arrow.triangle.branch").font(.system(size: 10)); Text(verbatim: branch).lineLimit(1).truncationMode(.middle) }.help("Git branch").layoutPriority(1) }
                    }.font(.system(size: 11.5)).foregroundStyle(theme.muted.color)
                }
                Spacer(minLength: 8)
                if let attention = one.state.attention { AttentionMark(attention: attention, theme: theme) } else {
                    Text(one.state.words).font(.system(size: 11.5)).foregroundStyle(one.state == .working ? theme.accent.color : theme.muted.color)
                }
            }.padding(.horizontal, 12).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 9).fill(isHovered ? theme.raised.color : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { isHovered = $0 }.help("Go to it").accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

struct HistoryPage: View {
    static let title = "Command History"
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var device: String?
    @State private var folder: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        let theme = model.theme, workspace = model.workspace, history = workspace.history, isOn = workspace.settings.keepsHistory
        VStack(alignment: .leading, spacing: 12) {
            if !isOn {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Umbra isn't keeping your commands").font(.system(size: 15, weight: .semibold))
                    Text(Workspace.historyWords).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                    Button("Keep a History") { workspace.settings.keepsHistory = true }.main(theme)
                }
            }
            if isOn || !history.all.isEmpty {
                let found = history.find(query, device: device, folder: folder)
                HStack(spacing: 8) {
                    TextField("Search", text: $query, prompt: Text("Search your commands").foregroundStyle(theme.muted.color)).textFieldStyle(.plain).focused($isTyping).padding(.horizontal, 9).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color)).overlay(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).strokeBorder((isTyping ? theme.accent : theme.border).color))
                    chooser("Any device", history.devices, $device, theme)
                    chooser("Any folder", history.folders(on: device), $folder, theme)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { row($0, theme) }
                        if found.isEmpty { Text(history.all.isEmpty ? "Nothing yet. Commands you run from now on show here." : "Nothing matches.").foregroundStyle(theme.muted.color).padding(20) }
                    }
                }.frame(maxHeight: .infinity)
                if let hint = workspace.historyHint { Text(hint).foregroundStyle(theme.muted.color).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Text(verbatim: workspace.runsIn.map { "Run goes to \($0)" } ?? "Go to a terminal to run one").font(.system(size: 12)).foregroundStyle(theme.muted.color).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if isOn { Button("Stop Keeping") { workspace.settings.keepsHistory = false }.quiet(theme) }
                    Button("Clear…") { workspace.clearHistory() }.quiet(theme).disabled(history.all.isEmpty)
                }
            } else { Spacer() }
        }.onAppear { isTyping = true }.onChange(of: device) { folder = nil }
    }

    private func row(_ one: PastCommand, _ theme: Theme) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: one.command).font(.system(size: 12.5, design: .monospaced)).lineLimit(2).textSelection(.enabled)
                    Text(verbatim: one.words).font(.system(size: 11.5)).foregroundStyle((one.hasFailed ? theme.ansi[1] : theme.muted).color).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button("Copy") { model.copy(one.command) }.quiet(theme)
                Button("Run") { model.workspace.run(one) }.quiet(theme).disabled(one.isPartial || model.workspace.session == nil).help(one.isPartial ? "Umbra hid a secret in it, so it can't run as it is" : "Run it in the terminal in front")
                Button("Forget") { model.workspace.history.remove(one) }.quiet(theme).help("Remove it from the history")
            }.padding(.vertical, 7)
            Rectangle().fill(theme.border.color).frame(height: 1)
        }
    }

    private func chooser(_ all: String, _ choices: [CommandHistory.Choice], _ chosen: Binding<String?>, _ theme: Theme) -> some View {
        Menu {
            Button(all) { chosen.wrappedValue = nil }
            Divider()
            ForEach(choices) { one in Button(one.name) { chosen.wrappedValue = one.id } }
        } label: {
            HStack(spacing: 5) { Text(choices.first { $0.id == chosen.wrappedValue }?.name ?? all).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170).fixedSize(); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.muted.color).accessibilityHidden(true) }
                .padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.raised.color)).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
