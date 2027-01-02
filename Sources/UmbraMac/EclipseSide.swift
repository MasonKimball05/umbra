import SwiftUI
import UmbraCore

/// The Eclipse layout: everything down one tinted side, places above and open tabs below. With little room, or hidden, only its icons stay.
struct EclipseSide: View {
    @EnvironmentObject var model: AppModel
    let isRail: Bool
    /// The rail is there because the window is narrow, so there's nothing to open it to.
    let isForced: Bool
    let isShort: Bool

    var body: some View { if isRail { rail } else { full } }

    private var full: some View {
        let theme = model.theme, workspace = model.workspace
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                WindowDrag()
                toggle
            }.frame(height: CGFloat(Look.topBar)).padding(.trailing, 6)
            Button { model.showsPalette = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(theme.faint.color)
                    Text("Search or connect")
                    Spacer(minLength: 4)
                    Text(model.workspace.settings.keys(for: .palette)?.title ?? "").font(.system(size: 11)).foregroundStyle(theme.faint.color)
                }.font(.system(size: 13)).padding(.horizontal, 11).frame(height: 36).background(RoundedRectangle(cornerRadius: 10).fill(theme.hover)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(model.tip("Search or connect", .palette)).accessibilityLabel("Search or connect").padding(.horizontal, 10)
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(workspace.devices) { DeviceTile(device: $0, showsName: true) }
                    }.padding(.horizontal, 4).padding(.top, 10)
                    Button { workspace.showHealth() } label: {
                        HStack(spacing: 10) { Image(systemName: "waveform.path.ecg").font(.system(size: 13)).frame(width: 20); Text("Device Health").font(.system(size: 13)); Spacer() }
                            .foregroundStyle(theme.faint.color).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.top, 4).help(model.tip("Disks, memory, updates and more", .health))
                    if !workspace.isTailscaleOn { Text("Turn on Tailscale to see your devices here.").font(.system(size: 12)).foregroundStyle(theme.faint.color).padding(.horizontal, 10) }
                    Rectangle().fill(theme.text.color.opacity(0.14)).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 10)
                    Button { workspace.newTab() } label: {
                        HStack(spacing: 10) { Image(systemName: "plus").font(.system(size: 13)).frame(width: 20); Text("New Tab").font(.system(size: 13)); Spacer() }
                            .foregroundStyle(theme.faint.color).padding(.horizontal, 10).frame(height: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(model.tip("New tab", .newTab))
                    VStack(spacing: 2) { ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { TabRow(index: $0, tab: $1) } }
                    PlacesList(parts: [.hosts, .web, .snippets])
                    PlacesList(parts: [.workspaces])
                    if isShort { foot.padding(.horizontal, -6) }
                }.padding(.horizontal, 6).padding(.bottom, 8)
            }.modifier(FadesBelow()).onChange(of: workspace.tab?.id, initial: true) { _, id in if let id { scroll.scrollTo(id) } } }
            SideNews()
            if !isShort { foot }
        }
    }

    /// What you can do with the terminal you're in, then everything else.
    private var foot: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) { TerminalButtons(showsWords: true); SendButton() }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).padding(.vertical, 6)
            SideFoot()
        }
    }

    private var rail: some View {
        let workspace = model.workspace
        return VStack(spacing: 6) {
            WindowDrag().frame(height: CGFloat(Look.topBar) - 6)
            IconButton(name: "magnifyingglass", help: model.tip("Search or connect", .palette), size: 15) { model.showsPalette = true }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { TabRow(index: $0, tab: $1, isRail: true) }
                    IconButton(name: "plus", help: model.tip("New tab", .newTab), size: 14) { workspace.newTab() }
                    Rectangle().fill(model.theme.text.color.opacity(0.14)).frame(width: 34, height: 1).padding(.vertical, 6)
                    ForEach(workspace.devices) { DeviceTile(device: $0, showsName: false).frame(width: 44) }
                }.frame(maxWidth: .infinity)
            }
            UpdateButton(showsWords: false)
            NextButton(showsWords: false)
            IconButton(name: "rectangle.stack", help: model.tip("All terminals", .allTerminals)) { model.showOverview() }
            TerminalButtons(isDown: true)
            SendButton(showsWords: false)
            IconButton(name: "folder", help: model.tip("Browse files", .files)) { workspace.openFiles() }
            ThemeMenu { BarLabel(icon: "paintpalette", title: "Theme", showsWords: false) }.fixedSize()
            IconButton(name: "gearshape", help: model.tip("Settings", .settings)) { model.showSettings() }
            if !isForced { toggle }
        }.padding(.bottom, 8)
    }

    private var toggle: some View { IconButton(name: "sidebar.left", help: model.tip(isRail ? "Show the whole sidebar" : "Show only icons", .sidebar)) { model.workspace.settings.showsSidebar.toggle() } }

    private struct DeviceTile: View {
        @EnvironmentObject var model: AppModel
        let device: Device, showsName: Bool
        @State private var isHovered = false
        var body: some View {
            let theme = model.theme, trouble = model.workspace.trouble(device)
            Menu { DeviceMenu(device: device) } label: {
                VStack(spacing: 5) {
                    Image(systemName: PlacesList.icon(device)).font(.system(size: 17)).frame(height: 20).foregroundStyle((trouble != nil ? theme.warning : device.isOnline ? theme.accent : theme.faint).color)
                    if showsName { Text(device.name).font(.system(size: 10.5)).lineLimit(1).truncationMode(.tail).foregroundStyle(device.isOnline ? theme.text.color : theme.faint.color) }
                }.padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: showsName ? 56 : 40)
                    .background(RoundedRectangle(cornerRadius: 13).fill(theme.text.color.opacity(isHovered ? 0.14 : 0.06))).contentShape(Rectangle()).accessibilityElement(children: .combine)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).onHover { isHovered = $0 }
                .help("\(device.name): \(device.isMe ? "this \(device.kind)" : device.isOnline ? device.kind : "\(device.kind), offline")" + (trouble.map { ". \($0)" } ?? "")).accessibilityLabel(device.name + (device.isOnline ? "" : ", offline") + (trouble.map { ", \($0)" } ?? ""))
        }
    }
}

struct TabRow: View {
    @EnvironmentObject var model: AppModel
    let index: Int, tab: Tab
    var isRail = false
    @State private var isHovered = false

    var body: some View {
        let theme = model.theme, look = TabLook(model, index, tab)
        Group {
            if isRail {
                Image(systemName: look.icon).font(.system(size: 15)).frame(width: 44, height: 36).overlay(alignment: .topTrailing) { if let attention = look.attention { AttentionMark(attention: attention, theme: theme, isShort: true).padding(6) } }.modifier(TabActions(index: index, tab: tab, look: look))
            } else {
                HStack(spacing: 2) {
                    HStack(spacing: 10) {
                        Image(systemName: look.icon).font(.system(size: 13)).frame(width: 20)
                        Text(look.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.text.color)
                        Spacer(minLength: 0)
                        if let attention = look.attention { AttentionMark(attention: attention, theme: theme) }
                    }.padding(.leading, 10).frame(height: 36).modifier(TabActions(index: index, tab: tab, look: look))
                    if look.isSelected { TabMenuButton(index: index, tab: tab, color: theme.faint) }
                    TabClose(index: index, title: look.title, color: theme.faint)
                }.padding(.trailing, 8)
            }
        }
        .foregroundStyle(look.isShared ? theme.ai.color : look.isSelected ? theme.accent.color : theme.faint.color)
        .background(RoundedRectangle(cornerRadius: 9).fill(look.isSelected ? SwiftUI.Color.white.opacity(theme.isDark ? 0.15 : 0.85) : isHovered ? theme.hover : .clear))
        .onHover { isHovered = $0 }.help(isRail ? look.title : "")
    }
}

/// To Hop and Perihelion, if they're here.
struct SendButton: View {
    @EnvironmentObject var model: AppModel
    var showsWords = true
    var body: some View {
        let all = model.workspace.sending
        if !all.isEmpty {
            Menu { ForEach(all, id: \.title) { one in Button(one.title) { one.run() } } } label: { BarLabel(icon: "arrowshape.turn.up.right", title: "Send To", showsWords: showsWords) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Send what you've selected, or the last output, to another app").accessibilityLabel("Send To")
        }
    }
}

/// Splitting and sharing, for the terminal you're in.
struct TerminalButtons: View {
    @EnvironmentObject var model: AppModel
    var isDown = false, showsWords = false, hasSplit = true
    var body: some View {
        let workspace = model.workspace, layout = isDown ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            if hasSplit, workspace.session != nil { BarButton(icon: "square.split.2x1", title: "Split", help: model.tip("Split: two terminals side by side", .splitSide), showsWords: showsWords) { workspace.split(.sideBySide) } }
            if let session = workspace.session, session.canShare { BarButton(icon: "sparkles", title: "Attach Claude", help: model.tip("Let a Claude session read this terminal and suggest commands", .attachClaude), showsWords: showsWords) { workspace.showClaude(session) } }
        }
    }
}
