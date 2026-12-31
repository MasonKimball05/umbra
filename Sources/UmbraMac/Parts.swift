import SwiftUI
import UmbraCore

/// A button that keeps its colors when the window isn't in front.
struct Pressable: ButtonStyle {
    let fill: RGB, text: RGB, border: RGB?, radius: Int
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .medium)).lineLimit(1).padding(.horizontal, 11).frame(height: 24)
            .foregroundStyle(text.color)
            .background(RoundedRectangle(cornerRadius: CGFloat(radius)).fill(fill.mixed(text, configuration.isPressed ? 0.2 : isHovered ? 0.09 : 0).color))
            .overlay { if let border { RoundedRectangle(cornerRadius: CGFloat(radius)).strokeBorder(border.color) } }
            .opacity(isEnabled ? 1 : 0.45).contentShape(Rectangle()).onHover { isHovered = $0 }
    }
}

extension Theme {
    /// Under the pointer. On a tinted window it lets the tint through.
    var hover: SwiftUI.Color { layout == .umbra ? raised.color : text.color.opacity(isDark ? 0.09 : 0.07) }
    var backdropFill: LinearGradient { LinearGradient(colors: backdrop.map(\.color), startPoint: .topLeading, endPoint: .bottomTrailing) }
}

extension View {
    /// The one thing to press here.
    func main(_ theme: Theme) -> some View { buttonStyle(Pressable(fill: theme.accent, text: theme.onAccent, border: nil, radius: theme.layout.controlRadius)) }
    func quiet(_ theme: Theme) -> some View { buttonStyle(Pressable(fill: theme.raised, text: theme.text, border: theme.border, radius: theme.layout.controlRadius)) }

    /// A part of the window: a terminal, the notes, a side of the file browser.
    func panel(_ theme: Theme, edge: RGB? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(theme.layout.panelRadius))
        return background(theme.background.color).clipShape(shape).overlay(shape.strokeBorder((edge ?? theme.border).color).allowsHitTesting(false))
    }
}

struct IconButton: View {
    @EnvironmentObject var model: AppModel
    let name: String, help: String
    var size: CGFloat = 13
    /// On Hop's island, its colors.
    var on: Theme?
    let run: () -> Void
    @State private var isHovered = false
    var body: some View {
        let theme = on ?? model.theme
        Button(action: run) {
            Image(systemName: name).font(.system(size: size)).frame(width: 28, height: 26).contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(isHovered ? theme.hover : .clear))
        }.buttonStyle(.plain).foregroundStyle((isHovered ? theme.text : theme.faint).color).help(help).accessibilityLabel(help).onHover { isHovered = $0 }
    }
}

/// Recommend or Run, in the AI's color once it may run things.
struct ModeSwitch: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    var body: some View {
        HStack(spacing: 2) {
            part("Recommend", .recommend)
            part("Run", .run)
        }.padding(2).background(RoundedRectangle(cornerRadius: 8).fill(model.theme.chrome.color))
            .accessibilityElement(children: .contain).accessibilityLabel("What AIs may do here")
    }

    private func part(_ title: String, _ mode: AIMode) -> some View {
        let theme = model.theme, isOn = session.mode == mode
        let fill = !isOn ? SwiftUI.Color.clear : mode == .run ? theme.ai.color : theme.raised.color
        return Button { set(mode) } label: {
            Text(title).font(.system(size: 12, weight: isOn ? .semibold : .regular)).frame(maxWidth: .infinity).frame(height: 24)
                .foregroundStyle(!isOn ? theme.muted.color : mode == .run ? theme.onAI.color : theme.text.color)
                .background(RoundedRectangle(cornerRadius: Double(theme.layout.controlRadius)).fill(fill)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func set(_ mode: AIMode) {
        guard mode != session.mode else { return }
        guard mode == .run else { session.mode = .recommend; return }
        model.confirm("Let AIs run commands in “\(session.title)”?", "They can run anything you could here, without asking first. Umbra still shows every command in the notes. Switch back or press Stop at any time.", yes: "Allow") { session.mode = .run }
    }
}

/// `Code` in its own font, and nothing else: an AI's words can't make links or pictures here.
func written(_ text: String, code: CGFloat) -> Text {
    var all = AttributedString()
    let parts = text.components(separatedBy: "`")
    for (index, part) in parts.enumerated() {
        let isCode = index % 2 == 1 && index < parts.count - 1
        var piece = AttributedString(isCode || index % 2 == 0 ? part : "`" + part)
        if isCode { piece.font = .system(size: code, design: .monospaced) }
        all += piece
    }
    return Text(all)
}

/// A button that says what it does. Where there's no room for words, its picture stays.
struct BarButton: View {
    @EnvironmentObject var model: AppModel
    let icon: String, title: String, help: String
    var showsWords = true
    let run: () -> Void
    var body: some View { Button(action: run) { BarLabel(icon: icon, title: title, showsWords: showsWords) }.buttonStyle(.plain).help(help).accessibilityLabel(title) }
}

struct BarLabel: View {
    @EnvironmentObject var model: AppModel
    let icon: String, title: String
    var showsWords = true
    @State private var isHovered = false
    var body: some View {
        let theme = model.theme
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12.5))
            if showsWords { Text(title).font(.system(size: 12.5)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle((isHovered ? theme.text : theme.text.mixed(theme.faint, 0.4)).color).padding(.horizontal, showsWords ? 8 : 6).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(isHovered ? theme.hover : .clear)).contentShape(Rectangle()).onHover { isHovered = $0 }.accessibilityElement(children: .combine)
    }
}

/// The same, as a row at the foot of a sidebar.
struct SideLabel: View {
    @EnvironmentObject var model: AppModel
    let icon: String, title: String
    @State private var isHovered = false
    var body: some View {
        let theme = model.theme
        HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(theme.faint.color).frame(width: 20); Text(title).font(.system(size: 13)); Spacer(minLength: 0) }
            .padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 8).fill(isHovered ? theme.hover : .clear)).contentShape(Rectangle()).onHover { isHovered = $0 }
    }
}

/// There only when there's a new Umbra.
struct UpdateButton: View {
    @EnvironmentObject var model: AppModel
    /// Fills its row, as at the foot of a sidebar, or is only a picture, as in the rail.
    var fills = false, showsWords = true
    var body: some View {
        let updater = model.workspace.updater, theme = model.theme
        if let title = updater.topButton {
            Button { updater.show() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 12.5))
                    if showsWords { Text(title).font(.system(size: 12.5, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize() }
                }.foregroundStyle(theme.onAccent.color).padding(.horizontal, showsWords ? 10 : 7).frame(maxWidth: fills ? .infinity : nil).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.accent.color)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(updater.words).accessibilityLabel(title)
        }
    }
}

/// At the foot of a sidebar, and always in sight: a new Umbra, and a terminal that wants you.
struct SideNews: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 6) {
            if model.workspace.updater.topButton != nil { UpdateButton(fills: true) }
            if model.workspace.nextButton != nil { NextButton(fills: true) }
        }.padding(.horizontal, 10).padding(.vertical, model.workspace.updater.topButton == nil && model.workspace.nextButton == nil ? 0 : 6)
    }
}

struct SideFoot: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(model.theme.text.color.opacity(0.12)).frame(height: 1).padding(.horizontal, 8).padding(.bottom, 6)
            Button { model.showOverview() } label: { SideLabel(icon: "rectangle.stack", title: "All Terminals") }.buttonStyle(.plain).help(model.tip("What each is doing, and where", .allTerminals))
            Button { model.showHistory() } label: { SideLabel(icon: "clock.arrow.circlepath", title: "Command History") }.buttonStyle(.plain).help(model.tip("Find a command and run it again", .history))
            Button { model.workspace.openFiles() } label: { SideLabel(icon: "folder", title: "Files") }.buttonStyle(.plain).help(model.tip("Browse files", .files))
            Button { model.workspace.showWebApps() } label: { SideLabel(icon: "globe", title: "Web Apps") }.buttonStyle(.plain).help(model.tip("Open what runs on your other devices in your browser", .webApps))
            ThemeMenu { SideLabel(icon: "paintpalette", title: "Theme") }
            Button { model.showSettings() } label: { SideLabel(icon: "gearshape", title: "Settings") }.buttonStyle(.plain).help(model.tip("Settings", .settings))
        }.padding(.horizontal, 6).padding(.bottom, 8)
    }
}

/// Every theme, one press away.
struct ThemeMenu<Words: View>: View {
    @EnvironmentObject var model: AppModel
    @ViewBuilder let label: () -> Words
    var body: some View {
        Menu {
            Section("Dark") { ForEach(Theme.all.filter(\.isDark)) { pick($0) } }
            Section("Light") { ForEach(Theme.all.filter { !$0.isDark }) { pick($0) } }
            Divider()
            Button("Layout and Icon…") { model.showSettings(.layout) }
        } label: { label() }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Change the colors").accessibilityLabel("Theme")
    }
    private func pick(_ theme: Theme) -> some View { Toggle(theme.name, isOn: Binding { model.theme.name == theme.name } set: { _ in model.workspace.use(theme) }) }
}

/// What the tab you're in can do, where you can see it.
struct TabMenuButton: View {
    @EnvironmentObject var model: AppModel
    let index: Int, tab: Tab, color: RGB
    var body: some View {
        Menu { TabMenu(index: index, tab: tab) } label: { Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(color.color).frame(width: 18, height: 20).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Rename, split, share or move this tab").accessibilityLabel("Tab options")
    }
}

struct TabClose: View {
    @EnvironmentObject var model: AppModel
    let index: Int, title: String, color: RGB
    @State private var isHovered = false
    var body: some View {
        Button { model.workspace.close(tab: index) } label: {
            Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(color.color).frame(width: 18, height: 18).background(Circle().fill(color.color.opacity(isHovered ? 0.25 : 0))).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { isHovered = $0 }.help(model.tip("Close this tab", .close)).accessibilityLabel("Close \(title)")
    }
}
