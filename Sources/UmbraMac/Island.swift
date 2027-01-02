import SwiftUI
import UmbraCore

/// The Hop layout: an island hanging from the top. Closed, it's your tabs. Open, it's a launcher, with what each terminal is doing.
struct Island: View {
    enum Page { case home, places, snippets }
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var isStill
    let room: CGSize
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var isTyping: Bool

    private var isOpen: Bool { model.showsPalette }
    private var page: Page { get { model.islandPage } nonmutating set { model.islandPage = newValue } }

    var body: some View {
        let theme = model.theme.island, shape = UnevenRoundedRectangle(bottomLeadingRadius: isOpen ? 28 : 18, bottomTrailingRadius: isOpen ? 28 : 18, style: .continuous)
        ZStack(alignment: .top) {
            if isOpen { SwiftUI.Color.black.opacity(model.theme.isDark ? 0.45 : 0.3).contentShape(Rectangle()).onTapGesture { close() }.transition(.opacity) }
            VStack(spacing: 0) {
                chips(theme)
                if isOpen { inside(theme).transition(.opacity) }
            }
            .frame(width: isOpen ? min(CGFloat(Look.island), room.width - 24) : nil)
            .background {
                ZStack {
                    SwiftUI.Color.black
                    if isOpen { LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: model.theme.accent.color.opacity(0.26), location: 1)], startPoint: .top, endPoint: .bottom) }
                }
            }
            .clipShape(shape).shadow(color: .black.opacity(isOpen ? 0.45 : 0), radius: 26, y: 10)
            .foregroundStyle(theme.text.color).environment(\.colorScheme, .dark)
        }
        .animation(isStill ? nil : .spring(duration: 0.28, bounce: 0.12), value: isOpen)
        .onChange(of: isOpen) { query = ""; picked = 0; isTyping = isOpen; if !isOpen { page = .home } }
    }

    private func close() { model.showsPalette = false }

    // MARK: Closed

    private func chips(_ theme: Theme) -> some View {
        let workspace = model.workspace
        return HStack(spacing: 4) {
            // As wide as its tabs, until they'd reach the buttons beside it. Every tab says its name while there's room.
            let isWordy = model.isWordy(room.width), sending: CGFloat = workspace.sending.isEmpty ? 0 : isWordy ? 60 : 30
            let isTight = workspace.nextButton != nil && room.width < CGFloat(Look.leastNext)
            let left: CGFloat = (isWordy ? 328 : 179) + (workspace.updater.topButton.map { isTight ? 36 : $0.count > 7 ? 150 : 82 } ?? 0) + (workspace.nextButton == nil ? 0 : isTight ? 47 : 148)
            let most = (isOpen ? min(CGFloat(Look.island), room.width) : room.width - 2 * max(left, (isWordy ? 330 : 200) + sending)) - 84
            // A tab that wants you says so beside its name.
            let marks = CGFloat(workspace.tabs.filter { workspace.attention($0) != nil }.count) * 56
            let count = CGFloat(workspace.tabs.count), isNamed = count * 104 + 16 + marks <= most
            let longest = min(200, max(44, (most - 16 - marks) / max(1, count) - 62))
            let all = HStack(spacing: 2) { ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { Chip(index: $0, tab: $1, theme: theme, isNamed: isNamed, longest: longest) } }
            if isNamed || (count - 1) * 38 + 190 <= most { all.fixedSize() } else {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) { all }.modifier(Fades()).frame(width: most)
                        .onChange(of: workspace.tab?.id, initial: true) { _, id in if let id { scroll.scrollTo(id) } }
                }
            }
            if isOpen { Spacer(minLength: 0) }
            IconButton(name: "plus", help: model.tip("New tab", .newTab), on: theme) { workspace.newTab(); close() }
            IconButton(name: isOpen ? "chevron.up" : "magnifyingglass", help: isOpen ? "Close (Escape)" : model.tip("Search or connect", .palette), on: theme) { model.showsPalette.toggle() }
        }.padding(.leading, 10).padding(.trailing, 8).frame(height: 38)
    }

    private struct Chip: View {
        @EnvironmentObject var model: AppModel
        let index: Int, tab: Tab, theme: Theme, isNamed: Bool, longest: CGFloat
        @State private var isHovered = false
        var body: some View {
            let look = TabLook(model, index, tab), hasName = isNamed || look.isSelected
            HStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: look.icon).font(.system(size: 12)).foregroundStyle(look.isShared ? theme.ai.color : look.isSelected ? theme.accent.color : theme.muted.color)
                    if hasName { Text(look.title).font(.system(size: 12.5, weight: look.isSelected ? .semibold : .regular)).lineLimit(1).truncationMode(.tail).frame(maxWidth: CGFloat(look.title.count) * 7.2 > longest ? longest : nil) }
                    if let attention = look.attention { AttentionMark(attention: attention, theme: theme, isShort: !isNamed) }
                    if let part = model.workspace.status(tab).progress { Ring(part: part, theme: theme) }
                }
                .padding(.leading, hasName ? 11 : 8).padding(.trailing, hasName ? 4 : 8).frame(height: 26).help(look.title + (look.attention.map { ": \($0.words)" } ?? "")).modifier(TabActions(index: index, tab: tab, look: look))
                if look.isSelected { TabMenuButton(index: index, tab: tab, color: theme.muted) }
                if hasName { TabClose(index: index, title: look.title, color: theme.muted).padding(.trailing, 5) }
            }
            .background(Capsule().fill(SwiftUI.Color.white.opacity(look.isSelected ? 0.15 : isHovered ? 0.09 : isNamed ? 0.05 : 0)))
            .onHover { isHovered = $0 }
        }
    }

    /// How far along an AI's steps are.
    private struct Ring: View {
        let part: Double, theme: Theme
        var body: some View {
            Circle().stroke(theme.raised.color, lineWidth: 2.5).overlay { Circle().trim(from: 0, to: part).stroke(theme.ai.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)) }.frame(width: 11, height: 11)
        }
    }

    // MARK: Open

    private func inside(_ theme: Theme) -> some View {
        let found = query.isEmpty ? [] : Array(model.workspace.actions(query).prefix(40))
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.muted.color)
                PaletteField(query: $query, picked: $picked, count: found.count, theme: theme, isTyping: $isTyping, cancel: close) { run(found) }
            }.padding(.horizontal, 16).frame(height: 42).background(Capsule().fill(theme.raised.color))
            Group {
                if !query.isEmpty { ActionRows(found: found, picked: $picked, query: query, theme: theme) { run(found) } }
                else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            switch page {
                            case .home:
                                TerminalDoors(theme: theme, used: close)
                                ForEach(Array(model.workspace.tabs.enumerated()), id: \.element.id) { Card(index: $0, tab: $1, theme: theme, done: close) }
                                VStack(alignment: .leading, spacing: 0) { PlacesList(parts: [.workspaces], on: theme, used: close) }
                            case .places: VStack(alignment: .leading, spacing: 0) { PlacesList(parts: [.devices, .hosts, .web], on: theme, used: close) }
                            case .snippets: VStack(alignment: .leading, spacing: 0) { PlacesList(parts: [.snippets], on: theme, used: close) }
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }.frame(maxHeight: max(140, min(320, room.height - 250))).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                tool("rectangle.stack", "Open Tabs", isOn: page == .home) { page = .home }
                tool("network", "Devices", isOn: page == .places) { page = .places }
                tool("text.badge.plus", "Snippets", isOn: page == .snippets) { page = .snippets }
                tool("folder", "Files") { model.workspace.openFiles(); close() }
                tool("gearshape", "Settings") { close(); model.showSettings() }
            }
        }.padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 4)
    }

    private func tool(_ icon: String, _ title: String, isOn: Bool = false, _ run: @escaping () -> Void) -> some View { Tool(icon: icon, title: title, isOn: isOn && query.isEmpty, theme: model.theme.island) { query = ""; run() } }

    private struct Tool: View {
        let icon: String, title: String, isOn: Bool, theme: Theme, run: () -> Void
        @State private var isHovered = false
        var body: some View {
            Button(action: run) {
                VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 16)).frame(height: 19); Text(title).font(.system(size: 11.5, weight: .medium)) }
                    .foregroundStyle(isOn ? theme.accent.color : theme.text.color.opacity(0.85)).frame(maxWidth: .infinity).frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 14).fill(SwiftUI.Color.white.opacity(isHovered ? 0.08 : 0)))
                    .overlay { if isOn { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.accent.color.opacity(0.8)) } }.contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { isHovered = $0 }.accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    private struct Card: View {
        @EnvironmentObject var model: AppModel
        let index: Int, tab: Tab, theme: Theme, done: () -> Void
        @State private var isHovered = false
        var body: some View {
            let look = TabLook(model, index, tab), status = model.workspace.status(tab)
            HStack(spacing: 12) {
                PictureTile(icon: look.icon, color: look.isShared ? theme.ai : theme.accent, isStrong: look.isSelected)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(look.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        if let attention = look.attention { AttentionMark(attention: attention, theme: theme) } else { Text(status.words).font(.system(size: 12)).foregroundStyle(theme.muted.color).lineLimit(1) }
                    }
                    if let part = status.progress {
                        GeometryReader { bar in
                            Capsule().fill(SwiftUI.Color.white.opacity(0.16))
                            Capsule().fill(LinearGradient(colors: [theme.warning.color, theme.ai.color], startPoint: .leading, endPoint: .trailing)).frame(width: max(5, bar.size.width * part))
                        }.frame(height: 5)
                    }
                }
                Spacer(minLength: 0)
                Button { model.workspace.close(tab: index) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.muted.color).frame(width: 22, height: 22).background(Circle().fill(SwiftUI.Color.white.opacity(0.12))) }.buttonStyle(.plain).help("Close this tab").accessibilityLabel("Close \(look.title)")
            }
            .padding(.horizontal, 12).frame(height: 56).background(RoundedRectangle(cornerRadius: 17).fill(SwiftUI.Color.white.opacity(isHovered ? 0.15 : 0.09)))
            .onHover { isHovered = $0 }.modifier(TabActions(index: index, tab: tab, look: look, done: done))
        }
    }

    private func run(_ found: [Workspace.Action]) {
        guard found.indices.contains(picked) else { return }
        close()
        found[picked].run()
    }
}

/// What the island doesn't show, on either side of it.
struct HopBar: View {
    @EnvironmentObject var model: AppModel
    let showsWords: Bool, width: CGFloat
    var body: some View {
        HStack(spacing: 2) {
            BarButton(icon: "network", title: "Devices", help: "Open a terminal or files on another computer", showsWords: showsWords) { model.openIsland(.places) }
            BarButton(icon: "folder", title: "Files", help: model.tip("Copy files between your devices", .files), showsWords: showsWords) { model.workspace.openFiles() }
            BarButton(icon: "text.badge.plus", title: "Snippets", help: "Commands you use often", showsWords: showsWords) { model.openIsland(.snippets) }
            // On this side, which has the most room.
            UpdateButton(showsWords: model.workspace.nextButton == nil || width >= CGFloat(Look.leastNext)).padding(.leading, 4)
            NextButton(showsWords: width >= CGFloat(Look.leastNext)).padding(.leading, 4)
            WindowDrag()
            TerminalButtons(showsWords: showsWords, hasSplit: false)
            SendButton(showsWords: showsWords)
            ThemeMenu { BarLabel(icon: "paintpalette", title: "Theme", showsWords: showsWords) }.fixedSize()
            BarButton(icon: "gearshape", title: "Settings", help: model.tip("Settings", .settings), showsWords: showsWords) { model.showSettings() }
        }.padding(.leading, 80).padding(.trailing, 10)
    }
}

/// A picture on a tile of its own color, as Hop's commands have.
struct PictureTile: View {
    let icon: String, color: RGB
    var isStrong = true
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(isStrong ? RGB.readable(on: color).color : color.color).frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(color.color.opacity(isStrong ? 1 : 0.2)))
    }
}
