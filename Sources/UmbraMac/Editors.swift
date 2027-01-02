import SwiftUI
import UmbraCore

/// A small form over the window, in its theme.
private struct Sheet<Content: View>: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let title: String, problem: String?
    var yes = "Save"
    let save: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 15, weight: .semibold))
            content
            if let problem { Text(problem).font(.system(size: 12.5)).foregroundStyle(theme.ansi[1].color).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.quiet(theme).keyboardShortcut(.cancelAction)
                Button(yes, action: save).main(theme).keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13)).padding(20).frame(width: 460)
        .foregroundStyle(theme.text.color).background(theme.background.color).tint(theme.accent.color)
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }
}

struct Field: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var isFocused: Bool
    let title: String
    @Binding var text: String
    var hint = ""
    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(theme.muted.color).accessibilityHidden(true)
            TextField(title, text: $text, prompt: Text("")).textFieldStyle(.plain).focused($isFocused).overlay(alignment: .leading) { if text.isEmpty { Text(hint).foregroundStyle(theme.muted.color.opacity(0.75)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) } }.accessibilityHint(hint).padding(.horizontal, 9).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
                .overlay(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).strokeBorder((isFocused ? theme.accent : theme.border).color))
        }
    }
}

struct HostEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var host: SavedHost
    @State private var port = ""
    @State private var problem: String?

    var body: some View {
        Sheet(title: "Host", problem: problem, save: save) {
            Field(title: "Name", text: $host.name)
            Field(title: "Address", text: $host.address, hint: "server.example.com, or a name from your SSH settings")
            HStack(spacing: 10) {
                Field(title: "User", text: $host.user, hint: "From your SSH settings")
                Field(title: "Port", text: $port, hint: "22").frame(width: 90)
            }
            Field(title: "Run after signing in", text: $host.command, hint: "tmux attach")
            Text("Umbra uses your own SSH settings and keys, and never stores passwords.").font(.system(size: 12)).foregroundStyle(model.theme.muted.color)
        }.onAppear { port = host.port.map(String.init) ?? "" }
    }

    private func save() {
        let typed = port.trimmingCharacters(in: .whitespaces)
        host.port = typed.isEmpty ? nil : Int(typed) ?? 0
        do { try model.workspace.save(host); dismiss() } catch { problem = error.localizedDescription }
    }
}

struct SnippetEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var snippet: Snippet
    @State private var problem: String?

    var body: some View {
        let theme = model.theme
        Sheet(title: "Snippet", problem: problem, save: { do { try model.workspace.save(snippet); dismiss() } catch { problem = error.localizedDescription } }) {
            Field(title: "Name", text: $snippet.name)
            VStack(alignment: .leading, spacing: 4) {
                Text("Command").font(.system(size: 12)).foregroundStyle(theme.muted.color).accessibilityHidden(true)
                TextEditor(text: $snippet.command).font(.system(size: 12.5, design: .monospaced)).scrollContentBackground(.hidden).padding(6).frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color)).overlay(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).strokeBorder(theme.border.color)).accessibilityLabel("Command")
            }
            Text(verbatim: Snippet.blankHint).font(.system(size: 12)).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            if !snippet.possibleBlanks.isEmpty { Toggle(snippet.asksWords, isOn: Binding { snippet.asks == true } set: { snippet.asks = $0 }) }
            Toggle("Press Return after typing it", isOn: $snippet.runs)
        }
    }
}

struct Filling: Identifiable {
    let id = UUID()
    let snippet: Snippet, yes: String, then: @MainActor (Snippet) -> Void
}

/// Asks for a snippet's blanks.
struct FillSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let filling: Filling
    @State private var values: [String: String] = [:]
    @State private var problem: String?

    var body: some View {
        let theme = model.theme, now = filling.snippet.preview(values)
        Sheet(title: filling.snippet.name, problem: problem, yes: filling.yes, save: save) {
            ForEach(filling.snippet.blanks, id: \.self) { name in Field(title: name, text: Binding { values[name] ?? "" } set: { values[name] = $0; problem = nil }) }
            CommandBox(text: now)
            if let risk = Snippet.risk(now) { Text("⚠ \(risk)").foregroundStyle(theme.warning.color) }
        }
    }

    private func save() {
        do { let ready = try filling.snippet.filled(values); dismiss(); filling.then(ready) } catch { problem = error.localizedDescription }
    }
}

/// A command as it will be.
struct CommandBox: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var body: some View {
        Text(verbatim: text).font(.system(size: 11.5, design: .monospaced)).lineLimit(5).textSelection(.enabled).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: CGFloat(model.theme.layout.controlRadius)).fill(model.theme.chrome.color))
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    private var settings: Binding<Preferences> { Binding { model.workspace.settings } set: { model.workspace.settings = $0 } }
    private static let fonts = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask)?.filter { !$0.hasPrefix(".") }.compactMap { NSFont(name: $0, size: 12)?.familyName }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.sorted() ?? []
    private var connect: String { Umbra.connect(Bundle.main.executableURL!.deletingLastPathComponent()) }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding<SettingsPage?> { model.settingsPage } set: { if let page = $0 { model.settingsPage = page } }) {
                ForEach(SettingsPage.allCases) { one in
                    SettingsRow(page: one, isChosen: one == model.settingsPage, light: one == .updates ? model.workspace.updater.light : .none, theme: model.theme).tag(one)
                }
            }.listStyle(.sidebar).frame(width: 200)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(model.settingsPage.title).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 20).padding(.top, 16).accessibilityAddTraits(.isHeader)
                // Each page from its top.
                Form { page(model.settingsPage) }.formStyle(.grouped).id(model.settingsPage)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func page(_ page: SettingsPage) -> some View {
        switch page {
        case .appearance: appearance
        case .layout: layout
        case .terminals: terminals
        case .shortcuts: ShortcutsPage()
        case .alerts: alerts
        case .apps: apps
        case .ai: ai
        case .updates: updates
        case .help: help
        }
    }

    @ViewBuilder private var appearance: some View {
        Section("Theme") {
            Picker("Dark or light", selection: settings.appearance) { Text("Same as macOS").tag(Preferences.Appearance.system); Text("Dark").tag(Preferences.Appearance.dark); Text("Light").tag(Preferences.Appearance.light) }
            themes("Dark theme", settings.darkTheme, dark: true)
            themes("Light theme", settings.lightTheme, dark: false)
        }
        Section("Text") {
            Picker("Font", selection: settings.fontName) { Text("SF Mono").tag(""); ForEach(Self.fonts, id: \.self) { Text($0).tag($0) } }
            Stepper("Size: \(Int(model.workspace.settings.fontSize))", value: settings.fontSize, in: 6...40)
        }
    }

    @ViewBuilder private var layout: some View {
        Section("Layout") {
            HStack(spacing: 12) { ForEach(Layout.allCases, id: \.self) { LayoutTile(layout: $0) } }
            Text("Each brings its own themes, unless you've picked others.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Icon") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 8) { ForEach(AppIcon.allCases, id: \.self) { iconTile($0) } }
        }
    }

    @ViewBuilder private var terminals: some View {
        Section("Tabs") { Toggle("Reopen tabs when Umbra opens", isOn: settings.restoresTabs) }
        Section("Commands") {
            Toggle("Mark each command as worked or failed", isOn: settings.marksCommands)
            Text("Marks start in new tabs, in zsh and bash. Over SSH, choose Shell > Set Up Command Marks once for each computer.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Command history") {
            Toggle("Keep a history of the commands I run", isOn: settings.keepsHistory)
            Text(Workspace.historyWords).font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Show History…") { model.showHistory() }; Button("Clear…") { model.workspace.clearHistory() }.disabled(model.workspace.history.all.isEmpty) }
        }
        Section("Drop-down terminal") {
            Picker("Show it from any app with", selection: settings.dropDownKey) { ForEach(DropDownKey.allCases, id: \.self) { Text($0.name).tag($0) } }
            if model.isDropKeyTaken { Text("Another app has that key. Choose a different one.").foregroundStyle(.red) }
            Text("A terminal of its own that comes over whatever you're doing, while Umbra is open. The same key hides it, and it goes on running.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Show It Now") { model.showDropDown(true) } }
        }
        if !model.workspace.canLast.isEmpty {
            Section("Terminals on other devices") {
                Text("Keep them running if the connection drops or Umbra quits:")
                ForEach(model.workspace.canLast) { one in
                    Toggle(one.name, isOn: Binding(get: { model.workspace.lasts(on: one.id) }, set: { model.workspace.setLasts($0, on: one.id) }))
                }
                Text("For new terminals. The device needs tmux 3.2 or later. Umbra reconnects by itself, and closing the tab ends the terminal there too.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var alerts: some View {
        Section {
            Toggle("Tell me when a long command finishes or fails", isOn: settings.tellsWhenDone)
            Picker("Long means more than", selection: settings.longCommand) { ForEach(Preferences.lengths, id: \.0) { Text($0.1).tag($0.0) } }
            Toggle("Tell me when Claude or another program needs me", isOn: settings.tellsWhenNeeded)
            Text("Alerts come only when you're looking elsewhere.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Nearly full disks") {
            Text("Umbra tells you about the devices you turn on Keep checking for.")
            HStack { Spacer(); Button("Device Health…") { model.workspace.showHealth() } }
        }
    }

    @ViewBuilder private var apps: some View {
        if !model.workspace.apps.isEmpty {
            Section {
                if model.workspace.apps.contains(.eclipse) {
                    Picker("Open web pages in", selection: settings.pagesInEclipse) { Text("Your usual browser").tag(false); Text("Eclipse").tag(true) }
                    if model.workspace.settings.pagesInEclipse { TextField("Space in Eclipse", text: settings.eclipseSpace, prompt: Text("The one you're in")) }
                }
                if model.workspace.apps.contains(.hop) {
                    Toggle("Show alerts in Hop", isOn: settings.alertsInHop)
                    Text("Hop gets the tab's name and what happened, never the command. If Hop doesn't show one within 2 seconds, Umbra does. Hop 1.10.0 can't show them yet, so they'd all come 2 seconds late.").font(.caption).foregroundStyle(.secondary)
                    Toggle("List snippets in Hop", isOn: settings.snippetsInHop)
                    Text("Only their names. Hop opens one here, and you copy or run it.").font(.caption).foregroundStyle(.secondary)
                }
                Text(model.workspace.appsWords).font(.caption).foregroundStyle(.secondary)
            }
        } else { Text("Umbra works with Hop, Eclipse and Perihelion. None of them is on this computer.").foregroundStyle(.secondary) }
    }

    @ViewBuilder private var ai: some View {
        Section {
            if let problem = model.workspace.aiProblem { Text(problem).foregroundStyle(.red) }
            Text("To let Claude Code use Umbra, run this once in a terminal:")
            HStack { Text(connect).font(.system(size: 11, design: .monospaced)).textSelection(.enabled); Spacer(); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(connect, forType: .string) } }
            Text("It uses your Claude subscription. AIs see only the terminals they open, and the ones you share or attach them to.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var updates: some View {
        Section { UpdateStatus(); updateButtons }
        Section("Automatic") {
            Toggle("Check for updates once a day", isOn: settings.checksForUpdates)
            Toggle("Download updates and install them when I quit", isOn: settings.installsUpdates).disabled(!model.workspace.settings.checksForUpdates)
        }
    }

    @ViewBuilder private var help: some View {
        Section("Backup") {
            labeled("Your settings, hosts, snippets, workspaces and saved web apps in one file") { Button("Back Up…") { model.workspace.backUp() }; Button("Restore…") { model.workspace.restoreBackup() } }
            Text("Umbra also keeps a copy before each new version. Restore opens those.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Help") {
            labeled("Something wrong, or an idea?") { Button("Show Logs") { model.workspace.showLogs() }; Button("Send Feedback…") { model.showFeedback(crashed: false) } }
            labeled("The screens a new Umbra starts with") { Button("Set Up Umbra…") { model.showSetup() } }
            labeled("What each version brought") { Button("What's New…") { model.showNews() } }
        }
    }

    private var updateButtons: some View {
        HStack {
            Spacer()
            ForEach(model.workspace.updater.actions, id: \.title) { one in Button(one.title, action: one.run) }
            if model.workspace.updater.hasBar, !model.workspace.updater.hasTab { Button("Details") { model.workspace.updater.show() } }
        }
    }

    private func labeled<Buttons: View>(_ words: String, @ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack { Text(words).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); Spacer(); buttons() }
    }

    private func iconTile(_ icon: AppIcon) -> some View {
        let isChosen = model.workspace.settings.icon == icon
        return Button {
            model.workspace.settings.icon = icon
            Icon.show(icon)
            Icon.keep(icon)
        } label: {
            VStack(spacing: 2) {
                if let picture = Icon.picture(icon) { Image(nsImage: picture).resizable().interpolation(.high).frame(width: 62, height: 62) }
                Text(icon.name).font(.system(size: 11, weight: isChosen ? .semibold : .regular)).lineLimit(1)
            }.padding(.vertical, 5).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 10).strokeBorder(isChosen ? SwiftUI.Color.accentColor : .clear, lineWidth: 2.5)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(icon.name).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func themes(_ title: String, _ choice: Binding<String>, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Theme.all.filter { $0.isDark == dark }) { theme in
                    Button { choice.wrappedValue = theme.name } label: {
                        let isChosen = choice.wrappedValue == theme.name
                        // A small Umbra in that theme.
                        VStack(spacing: 5) {
                            HStack(spacing: 4) {
                                VStack(alignment: .leading, spacing: 4) { ForEach([14, 18, 11], id: \.self) { Capsule().fill(theme.muted.color.opacity(0.6)).frame(width: $0, height: 3) }; Spacer(minLength: 0) }.padding(.top, 7).frame(width: 22)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 3) { Capsule().fill(theme.ansi[2].color).frame(width: 16, height: 3); Capsule().fill(theme.ansi[4].color).frame(width: 12, height: 3) }
                                    HStack(spacing: 3) { Capsule().fill(theme.text.color).frame(width: 24, height: 3); Capsule().fill(theme.ansi[3].color).frame(width: 9, height: 3) }
                                    HStack(spacing: 3) { Capsule().fill(theme.ansi[5].color).frame(width: 9, height: 3); RoundedRectangle(cornerRadius: 1).fill(theme.accent.color).frame(width: 4, height: 7) }
                                }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(RoundedRectangle(cornerRadius: 4).fill(theme.background.color))
                            }.padding(5).frame(height: 54).background(theme.chrome.color).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isChosen ? SwiftUI.Color.accentColor : theme.border.color, lineWidth: isChosen ? 2.5 : 1))
                            Text(theme.name).font(.system(size: 11, weight: isChosen ? .semibold : .regular)).lineLimit(1)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(theme.name).accessibilityAddTraits(choice.wrappedValue == theme.name ? .isSelected : [])
                }
            }
        }
    }
}

/// One of the three layouts, as a small picture of it.
struct LayoutTile: View {
    @EnvironmentObject var model: AppModel
    let layout: Layout
    var body: some View {
        let isChosen = model.workspace.settings.layout == layout, theme = model.workspace.settings.preview(layout, isDark: model.theme.isDark)
        let page = RoundedRectangle(cornerRadius: layout == .hop ? 7 : 4).fill(theme.background.color)
        func lines(_ widths: [CGFloat]) -> some View { VStack(alignment: .leading, spacing: 5) { ForEach(widths, id: \.self) { Capsule().fill(theme.text.color.opacity(0.45)).frame(width: $0, height: 3) } } }
        return Button { model.workspace.settings.use(layout) } label: {
            VStack(spacing: 5) {
                Group {
                    switch layout {
                    case .umbra: HStack(alignment: .top, spacing: 6) { lines([22, 28, 18]).padding(.top, 14); VStack(spacing: 5) { HStack(spacing: 4) { Capsule().fill(theme.text.color.opacity(0.45)).frame(width: 24, height: 5); Capsule().fill(theme.text.color.opacity(0.2)).frame(width: 24, height: 5); Spacer() }; page } }
                    case .eclipse: HStack(alignment: .top, spacing: 6) { VStack(alignment: .leading, spacing: 6) { HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(theme.text.color.opacity(0.2)).frame(width: 10, height: 10) } }; lines([34, 28, 31]) }.padding(.top, 10); page }
                    case .hop: VStack(spacing: 5) { UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).fill(.black).frame(width: 56, height: 12).padding(.top, -7); page }
                    }
                }.padding(7).frame(height: 78).frame(maxWidth: .infinity).background(theme.backdropFill).clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isChosen ? SwiftUI.Color.accentColor : theme.border.color, lineWidth: isChosen ? 2.5 : 1))
                Text(layout.name).font(.system(size: 12, weight: isChosen ? .semibold : .regular))
                Text(layout.words).font(.system(size: 11)).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(layout.name): \(layout.words)").accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Every key, and buttons to change them.
private struct ShortcutsPage: View {
    @EnvironmentObject var model: AppModel
    private var picker: ShortcutPicker { model.workspace.shortcuts }

    var body: some View {
        ForEach(Shortcut.Group.allCases, id: \.self) { group in
            let all = Shortcut.here.filter { $0.group == group && model.workspace.has($0) }
            Section(group.rawValue) { ForEach(all, id: \.self) { one in line(one) } }
        }
        Section("From any app") {
            HStack {
                Text("Drop-Down Terminal")
                Spacer()
                keys(model.workspace.settings.dropDownKey == .off ? nil : model.workspace.settings.dropDownKey.name)
                Button("Open Terminals") { model.settingsPage = .terminals }
            }
        }
        Section("Always the same") { Text(Shortcut.fixedWords).foregroundStyle(.secondary) }
        Section { HStack { Spacer(); Button("Reset All…") { picker.reset() }.disabled(!picker.canReset) } }
    }

    private func keys(_ words: String?) -> some View { Text(words ?? "None").foregroundStyle(words == nil ? .secondary : .primary).padding(.trailing, 6) }

    @ViewBuilder private func line(_ one: Shortcut) -> some View {
        let settings = model.workspace.settings, isPicking = picker.picking == one
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(one.title)
                Spacer()
                keys(settings.keys(for: one)?.title)
                if settings.isChanged(one), !isPicking { Button("Reset") { picker.useUsual(one) }.help("Back to \(one.usual?.title ?? "none")").accessibilityLabel("Reset \(one.title)") }
                Button("Change…") { picker.start(one) }.disabled(isPicking).accessibilityLabel("Change \(one.title)")
            }
            if isPicking {
                HStack {
                    Text(picker.words).foregroundStyle(picker.problem == nil ? model.theme.accent.color : .red).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if picker.wanted != nil { Button("Use It Here") { picker.take() } } else if settings.keys(for: one) != nil { Button("Use No Keys") { picker.useNone() } }
                    Button("Cancel") { picker.cancel() }
                }
            }
        }
    }
}

/// Its own view, so it's drawn again when it's chosen or left.
private struct SettingsRow: View {
    let page: SettingsPage, isChosen: Bool, light: UpdateLight, theme: Theme
    var body: some View {
        HStack {
            Image(systemName: page.icon).frame(width: 20).foregroundStyle(.secondary)
            Text(page.title).font(.system(size: 13, weight: isChosen ? .semibold : .regular))
            Spacer(minLength: 0)
            if light != .none, light != .good { UpdateMark(light: light, theme: theme) }
        }
    }
}

private extension SettingsPage {
    var icon: String {
        switch self {
        case .appearance: "paintpalette"
        case .layout: "macwindow"
        case .terminals: "terminal"
        case .shortcuts: "keyboard"
        case .alerts: "bell"
        case .apps: "square.grid.2x2"
        case .ai: "sparkles"
        case .updates: "arrow.down.circle"
        case .help: "lifepreserver"
        }
    }
}
