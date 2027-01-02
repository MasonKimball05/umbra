import SwiftUI
import UmbraCore

struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme, workspace = model.workspace
        GeometryReader { room in
            let shared = model.showsNotes ? workspace.noted : nil, layout = theme.layout, gap = CGFloat(Look.gap)
            // Narrow windows keep the terminal usable: the sidebar gives way to the notes.
            let hasRoom = room.size.width - CGFloat(layout.sidebar) - (shared == nil ? 0 : CGFloat(Look.notes)) >= CGFloat(Look.leastTerminal)
            let showsSidebar = workspace.settings.showsSidebar && hasRoom, isShort = room.size.height < CGFloat(Look.tallSide)
            VStack(spacing: 0) {
                switch layout {
                case .umbra:
                    HStack(spacing: 0) {
                        if showsSidebar { Sidebar(isShort: isShort).frame(width: CGFloat(layout.sidebar)) }
                        VStack(spacing: 0) {
                            TabStrip(clearsButtons: !showsSidebar, canShowSidebar: hasRoom)
                            content(shared).padding([.trailing, .bottom], gap).padding(.leading, showsSidebar ? 0 : gap)
                        }
                    }
                case .eclipse:
                    HStack(spacing: 0) {
                        EclipseSide(isRail: !showsSidebar, isForced: !hasRoom, isShort: isShort).frame(width: CGFloat(showsSidebar ? layout.sidebar : Look.rail))
                        content(shared).padding([.top, .trailing, .bottom], gap)
                    }
                case .hop:
                    VStack(spacing: 0) {
                        HopBar(showsWords: model.isWordy(room.size.width), width: room.size.width).frame(height: 50)
                        content(shared).padding([.horizontal, .bottom], gap + 2)
                    }.overlay(alignment: .top) { Island(room: room.size) }.zIndex(1)
                }
                if workspace.updater.showsBar { UpdateBar(width: room.size.width).padding([.horizontal, .bottom], layout == .hop ? gap + 2 : gap) }
            }
        }
        .background { if theme.layout == .umbra { theme.chrome.color } else { theme.backdropFill } }
        .foregroundStyle(theme.text.color)
        .tint(theme.accent.color)
        .overlay { if model.showsPalette, theme.layout != .hop { Palette() } }
        .ignoresSafeArea()
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .sheet(item: $model.hostSheet) { HostEditor(host: $0) }
        .sheet(item: $model.snippetSheet) { SnippetEditor(snippet: $0) }
        .sheet(item: $model.fillSheet) { FillSheet(filling: $0) }
    }
}

extension MainView {
    /// The terminals or files, and the notes beside them.
    private func content(_ shared: Session?) -> some View {
        HStack(spacing: CGFloat(Look.gap)) {
            Group {
                if let document = model.workspace.document { EditorView(document: document).id(document.path + document.place.name) }
                else if let files = model.workspace.tab?.files { FilesView(files: files) }
                else if let tab = model.workspace.tab, let split = tab.split { SplitView(split: split, tab: tab, isWhole: true).id(tab.id) }
                else { SwiftUI.Color.clear }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let shared { NotesView(session: shared).frame(width: CGFloat(Look.notes)) }
        }
    }
}

/// What a tab is called and pictured by, in every layout.
@MainActor struct TabLook {
    let title: String, icon: String, isShared: Bool, isSelected: Bool, attention: Attention?
    /// For VoiceOver.
    var spoken: String {
        var words = title
        if isShared { words += ", shared with AIs" }
        if let attention { words += ", \(attention.words)" }
        return words
    }
    init(_ model: AppModel, _ index: Int, _ tab: Tab) {
        let workspace = model.workspace
        title = workspace.title(tab)
        isSelected = index == workspace.selected
        attention = workspace.attention(tab)
        isShared = tab.split?.sessions.contains { workspace.sessions[$0]?.isShared == true } ?? false
        icon = isShared ? "sparkles" : tab.document != nil ? "doc.text" : tab.files != nil ? "folder" : workspace.sessions[tab.focused]?.isRemote == true ? "network" : "terminal"
    }
}

/// What a tab does when pressed, dragged or asked for its menu, in every layout.
struct TabActions: ViewModifier {
    @EnvironmentObject var model: AppModel
    let index: Int, tab: Tab, look: TabLook
    var done: () -> Void = {}

    func body(content: Content) -> some View {
        spoken(content.contentShape(Rectangle()).onTapGesture { select() }.help(look.isShared ? "An AI can read this terminal" : ""))
            .draggable(String(tab.id))
            .dropDestination(for: String.self) { dropped, _ in drop(dropped.first) }
            .contextMenu { TabMenu(index: index, tab: tab) }
    }

    // In parts, or a slow computer gives up working out the types.
    private func spoken(_ content: some View) -> some View {
        let traits: AccessibilityTraits = look.isSelected ? [.isButton, .isSelected] : .isButton
        return content.accessibilityElement(children: .ignore).accessibilityLabel(look.spoken).accessibilityAddTraits(traits)
            .accessibilityAction { select() }.accessibilityAction(named: "Close") { model.workspace.close(tab: index) }
    }

    private func select() {
        model.workspace.select(index)
        done()
    }

    private func drop(_ id: String?) -> Bool {
        guard let from = model.workspace.tabs.firstIndex(where: { String($0.id) == id }) else { return false }
        model.workspace.move(from: from, to: index)
        return true
    }
}

struct TabMenu: View {
    @EnvironmentObject var model: AppModel
    let index: Int, tab: Tab
    var body: some View {
        let workspace = model.workspace, isDown = model.theme.layout == .eclipse
        if let session = workspace.sessions[tab.focused] {
            Button("Rename…") { rename(session) }
            Button("Attach a Claude Session…") { workspace.showClaude(session) }
            if session.canRelink { Button("Relink Claude") { workspace.relink(session) } }
            Button(session.isShared ? "Stop AI Access" : "Share with AIs…") { session.isShared ? session.stopSharing() : workspace.askToShare(session) }
            Divider()
            Button("Split Side by Side") { workspace.select(index); workspace.split(.sideBySide) }
            Button("Split Top and Bottom") { workspace.select(index); workspace.split(.stacked) }
            Divider()
            // They're about the terminal in front.
            if index == workspace.selected, !workspace.sending.isEmpty { ForEach(workspace.sending, id: \.title) { one in Button(one.title) { one.run() } }; Divider() }
        }
        if index > 0 { Button(isDown ? "Move Up" : "Move Left") { workspace.move(from: index, to: index - 1) } }
        if index < workspace.tabs.count - 1 { Button(isDown ? "Move Down" : "Move Right") { workspace.move(from: index, to: index + 1) } }
        Button("Close Tab") { workspace.close(tab: index) }
        Divider()
        Button("Reopen Closed Tab") { workspace.reopenTab() }.disabled(!workspace.canReopen)
        Button("All Terminals…") { model.showOverview() }
    }

    private func rename(_ session: Session) { Ask.text("Rename tab", "Leave it empty to go back to its own name.", session.customTitle) { session.customTitle = $0.trimmingCharacters(in: .whitespaces) } }
}

struct TabStrip: View {
    @EnvironmentObject var model: AppModel
    /// The sidebar is away, so its doors are here.
    let clearsButtons: Bool, canShowSidebar: Bool
    @State private var hovered: Int?

    var body: some View {
        let workspace = model.workspace
        HStack(spacing: 2) {
            if clearsButtons {
                if canShowSidebar { IconButton(name: "sidebar.left", help: model.tip("Show the sidebar", .sidebar)) { workspace.settings.showsSidebar = true } }
                IconButton(name: "magnifyingglass", help: model.tip("Search or connect", .palette)) { model.showsPalette = true }
                IconButton(name: "folder", help: model.tip("Browse files", .files)) { workspace.openFiles() }
                IconButton(name: "gearshape", help: model.tip("Settings", .settings)) { model.showSettings() }
                IconButton(name: "rectangle.stack", help: model.tip("All terminals", .allTerminals)) { model.showOverview() }
                UpdateButton()
                NextButton()
            }
            ScrollViewReader { scroll in
                let all = HStack(spacing: 2) { ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in item(index, tab).id(tab.id) } }
                ViewThatFits(in: .horizontal) { all; ScrollView(.horizontal, showsIndicators: false) { all }.modifier(Fades()) }.onChange(of: workspace.tab?.id) { _, id in if let id { scroll.scrollTo(id) } }.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
            IconButton(name: "plus", help: model.tip("New tab", .newTab)) { workspace.newTab() }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) { HStack(spacing: 2) { TerminalButtons(showsWords: true); SendButton() }; HStack(spacing: 2) { TerminalButtons(); SendButton(showsWords: false) } }
        }
        .padding(.leading, clearsButtons ? 84 : 2).padding(.trailing, 8)
        .frame(height: CGFloat(Look.topBar))
        .background(WindowDrag())
    }

    private func item(_ index: Int, _ tab: Tab) -> some View {
        let theme = model.theme, look = TabLook(model, index, tab), isSelected = look.isSelected
        return HStack(spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: look.icon).font(.system(size: 11)).foregroundStyle(look.isShared ? theme.ai.color : isSelected ? theme.accent.color : theme.muted.color)
                let name = Text(look.title).font(.system(size: 12.5, weight: isSelected ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                if let attention = look.attention {
                    // Its name comes first: with little room, only a dot stays.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) { name.fixedSize(); AttentionMark(attention: attention, theme: theme) }
                        HStack(spacing: 7) { name; AttentionMark(attention: attention, theme: theme, isShort: true) }
                    }
                } else { name }
            }.padding(.leading, 11).padding(.trailing, 4).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28).modifier(TabActions(index: index, tab: tab, look: look))
            if isSelected { TabMenuButton(index: index, tab: tab, color: theme.muted) }
            TabClose(index: index, title: look.title, color: theme.muted)
        }
        .padding(.trailing, 6).frame(height: 28).frame(maxWidth: 230)
        .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? theme.raised.mixed(theme.text, 0.05).color : hovered == tab.id ? theme.raised.color : .clear))
        .foregroundStyle(isSelected ? theme.text.color : theme.muted.color)
        .onHover { hovered = $0 ? tab.id : hovered == tab.id ? nil : hovered }
    }
}

@MainActor enum Ask {
    static func text(_ title: String, _ words: String, _ start: String, then: @escaping (String) -> Void) {
        let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.messageText = title
        alert.informativeText = words
        field.stringValue = start
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        (NSApp.delegate as? AppDelegate)?.model.show(alert) { if $0 == .alertFirstButtonReturn { then(field.stringValue) } }
    }
}

/// Fades out at both ends, so tabs out of sight don't look like the last ones.
struct Fades: ViewModifier {
    private let edge: CGFloat = 14
    func body(content: Content) -> some View {
        content.contentMargins(.horizontal, edge, for: .scrollContent).mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: edge)
                SwiftUI.Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: edge)
            }
        }
    }
}

/// A list that goes on below fades there, so it doesn't look cut off.
struct FadesBelow: ViewModifier {
    private let edge: CGFloat = 14
    func body(content: Content) -> some View {
        content.contentMargins(.bottom, edge, for: .scrollContent).mask {
            VStack(spacing: 0) {
                SwiftUI.Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
            }
        }
    }
}

/// Empty parts of the top move the window, since it has no title bar.
struct WindowDrag: NSViewRepresentable {
    final class Strip: NSView {
        override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) } }
    }
    func makeNSView(context: Context) -> Strip { Strip() }
    func updateNSView(_ view: Strip, context: Context) {}
}

/// Terminals side by side or stacked. The gap between them drags.
struct SplitView: View {
    @EnvironmentObject var model: AppModel
    let split: Split
    let tab: Tab
    var isWhole = false
    @State private var share = 0.5
    @State private var isOver = false

    var body: some View {
        switch split {
        case .one(let id):
            if let session = model.workspace.sessions[id] { TerminalFrame(session: session, isFocused: tab.focused == id, isAlone: isWhole).id(id) }
        case .two(let axis, let a, let b):
            GeometryReader { room in
                let whole = axis == .sideBySide ? room.size.width : room.size.height
                let first = max(60, min(whole - 68, whole * share))
                let layout = axis == .sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    SplitView(split: a, tab: tab).frame(width: axis == .sideBySide ? first : nil, height: axis == .stacked ? first : nil)
                    divider(axis, whole)
                    SplitView(split: b, tab: tab).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.coordinateSpace(name: "split")
        }
    }

    private func divider(_ axis: Axis, _ whole: CGFloat) -> some View {
        let sideways = axis == .sideBySide, gap = CGFloat(Look.gap)
        return SwiftUI.Color.clear.frame(width: sideways ? gap : nil, height: sideways ? nil : gap)
            .overlay { Capsule().fill(model.theme.accent.color).frame(width: sideways ? 2 : 40, height: sideways ? 40 : 2).opacity(isOver ? 1 : 0) }
            .contentShape(Rectangle()).onHover { isOver = $0 }
            .pointerStyle(sideways ? .columnResize : .rowResize)
            .gesture(DragGesture(coordinateSpace: .named("split")).onChanged { share = min(0.9, max(0.1, (sideways ? $0.location.x : $0.location.y) / whole)) })
    }
}

struct TerminalFrame: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    let isFocused: Bool
    let isAlone: Bool

    var body: some View {
        let theme = model.theme, inShadow = !isAlone && !isFocused
        VStack(spacing: 0) {
            if session.hasNotes || !isAlone { header }
            Holder(pane: model.view(session)) { model.workspace.focus(session.id) }
        }
        .overlay { if inShadow { theme.chrome.color.opacity(Look.shade).allowsHitTesting(false) } }
        .panel(theme, edge: session.isShared && session.mode == .run ? theme.ai : isAlone || inShadow ? nil : theme.accent.mixed(theme.background, 0.35))
    }

    private var header: some View {
        let theme = model.theme
        return HStack(spacing: 8) {
            if session.isShared {
                Image(systemName: "sparkles").foregroundStyle(theme.ai.color)
                Text(session.sharedWords).foregroundStyle(theme.ai.color).lineLimit(1).truncationMode(.middle)
                Spacer()
                if !model.showsNotes { Button("Notes") { model.showsNotes = true }.buttonStyle(.plain).foregroundStyle(theme.muted.color) }
                Button("Stop") { session.stopSharing() }.buttonStyle(.plain).fontWeight(.semibold).help(session.attached == nil ? "AIs can no longer read it. A command an AI started is interrupted." : "Claude can no longer read it. A command it started is interrupted.")
            } else {
                Text(session.suggestedBy == nil ? session.title : "Commands from another app are waiting in the notes").foregroundStyle(theme.muted.color).lineLimit(1).truncationMode(.middle)
                Spacer()
                if session.hasNotes, !model.showsNotes { Button("Notes") { model.showsNotes = true }.buttonStyle(.plain).foregroundStyle(theme.muted.color) }
            }
        }
        .font(.system(size: 11.5)).padding(.leading, 12).padding(.trailing, 10).frame(height: CGFloat(Look.paneHeader))
        .background((session.isShared ? theme.background.mixed(theme.ai, session.mode == .run ? 0.2 : 0.1) : theme.background).color)
    }

    struct Holder: NSViewRepresentable {
        let pane: TerminalPane
        let focused: () -> Void

        final class Box: NSView {
            var focused: () -> Void = {}
            override var isFlipped: Bool { true }
            override func layout() { super.layout(); subviews.first?.frame = bounds }
            // Seeing the click without taking it: the terminal still gets it.
            override func hitTest(_ point: NSPoint) -> NSView? {
                let hit = super.hitTest(point)
                if hit != nil, NSApp.currentEvent?.type == .leftMouseDown { focused() }
                return hit
            }
        }

        func makeNSView(context: Context) -> Box { Box() }
        func updateNSView(_ box: Box, context: Context) {
            box.focused = focused
            if pane.superview !== box { box.subviews.forEach { $0.removeFromSuperview() }; box.addSubview(pane); box.needsLayout = true }
        }
    }
}

struct Palette: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var isTyping: Bool

    var body: some View {
        let theme = model.theme, found = Array(model.workspace.actions(query).prefix(60)), isBig = theme.layout == .eclipse
        GeometryReader { room in ZStack(alignment: .top) {
            // A short window has it nearer the top, and all of it.
            let top = min(isBig ? 110 : 64, room.size.height * 0.1)
            theme.chrome.color.opacity(isBig ? 0.35 : 0.6).contentShape(Rectangle()).onTapGesture { model.showsPalette = false }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.muted.color)
                    PaletteField(query: $query, picked: $picked, count: found.count, theme: theme, isTyping: $isTyping, cancel: { model.showsPalette = false }) { run(found) }
                }.padding(.horizontal, 16).frame(height: isBig ? 56 : 50)
                Rectangle().fill(theme.border.color).frame(height: 1)
                ActionRows(found: found, picked: $picked, query: query, theme: theme) { run(found) }.padding(.horizontal, 6).frame(maxHeight: max(120, min(372, room.size.height - top - 80)))
            }
            .frame(width: isBig ? 620 : 580).fixedSize(horizontal: false, vertical: true)
            .panel(theme).shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.2), radius: 30, y: 12).padding(.top, top)
        }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        .onAppear { isTyping = true }
    }

    private func run(_ found: [Workspace.Action]) {
        guard found.indices.contains(picked) else { return }
        model.showsPalette = false
        found[picked].run()
    }
}

struct PaletteField: View {
    @Binding var query: String
    @Binding var picked: Int
    let count: Int, theme: Theme
    var isTyping: FocusState<Bool>.Binding
    let cancel: () -> Void, run: () -> Void
    var body: some View {
        TextField("", text: $query, prompt: Text("Search, or type user@host to connect").foregroundStyle(theme.muted.color)).textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(theme.text.color).focused(isTyping)
            .onSubmit(run)
            .onKeyPress(.downArrow) { picked = max(0, min(count - 1, picked + 1)); return .handled }
            .onKeyPress(.upArrow) { picked = max(0, picked - 1); return .handled }
            .onKeyPress(.escape) { cancel(); return .handled }
            .onChange(of: query) { picked = 0 }
    }
}

/// What a search found. Outside Umbra's own layout each has its picture.
struct ActionRows: View {
    let found: [Workspace.Action]
    @Binding var picked: Int
    let query: String, theme: Theme, run: () -> Void

    var body: some View {
        let hasPictures = theme.layout != .umbra
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(found.enumerated()), id: \.offset) { index, action in
                        HStack(spacing: 11) {
                            if hasPictures { PictureTile(icon: action.icon, color: action.kind == .ai ? theme.ai : theme.accent, isStrong: index == picked, size: 26) }
                            Text(action.title).lineLimit(1)
                            Spacer()
                            Text(action.detail).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(1)
                            if !action.keys.isEmpty { Text(action.keys).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).fixedSize() }
                        }
                        .font(.system(size: 13)).padding(.horizontal, hasPictures ? 8 : 10).frame(height: hasPictures ? 40 : 30)
                        .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(index != picked ? .clear : theme.layout == .hop ? SwiftUI.Color.white.opacity(0.14) : theme.selection.color))
                        .contentShape(Rectangle()).onTapGesture { picked = index; run() }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { picked = index; run() }
                        .id(index)
                    }
                    if found.isEmpty { Text("Nothing matches “\(query)”.").foregroundStyle(theme.muted.color).padding(20) }
                }.padding(.vertical, 6)
            }.onChange(of: picked) { scroll.scrollTo(picked) }
        }
    }
}

extension Workspace.Action {
    private static let own = ["New Tab": "plus", "Split Side by Side": "square.split.2x1", "Split Top and Bottom": "square.split.1x2", "Find in Terminal": "magnifyingglass", "Close Terminal": "xmark", "New Host": "network", "New Snippet": "text.badge.plus", "Settings": "gearshape", "Reopen Closed Tab": "arrow.uturn.backward", "Command History": "clock.arrow.circlepath", "Hide Sidebar": "sidebar.left", "Show Sidebar": "sidebar.left"]
    var icon: String {
        switch kind {
        case .command: Self.own[title] ?? "command"; case .tab: "terminal"; case .host: "network"; case .files: "folder"; case .snippet: "text.cursor"; case .look: "paintpalette"; case .ai: "sparkles"; case .web: "globe"; case .tabs: "square.stack"
        }
    }
}
