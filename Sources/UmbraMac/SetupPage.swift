import AppKit
import SwiftUI
import UmbraCore

/// What a new Umbra opens with: a few short screens, each of which can be skipped.
struct SetupPage: View {
    static var title: String { "Set Up \(Umbra.name)" }
    @EnvironmentObject var model: AppModel
    @State private var step = SetupStep.welcome
    @State private var address = ""
    @State private var problem: String?
    /// Whether macOS lets Umbra show alerts. nil until you've been asked.
    @State private var mayAlert: Bool?

    private var settings: Binding<Preferences> { Binding { model.workspace.settings } set: { model.workspace.settings = $0 } }

    var body: some View {
        let theme = model.theme
        HStack(alignment: .top, spacing: 24) {
            steps(theme).frame(width: 140)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(step == .ready ? "\(Umbra.name) is ready" : step.title).font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(step.words).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                }
                ScrollView { VStack(alignment: .leading, spacing: 14) { screen(theme) }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4) }.id(step)
                buttons(theme)
            }
        }
        .onAppear { model.alertPermission(asks: false) { mayAlert = $0 } }
    }

    private func go(_ to: SetupStep) { (step, problem) = (to, nil) }
    private func finish() { model.workspace.finishSetup(); model.pages.close(Self.title); model.comeForward() }

    private func steps(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SetupStep.allCases) { one in
                let isHere = one == step, isDone = one.rawValue < step.rawValue
                Button { go(one) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isDone ? "checkmark.circle.fill" : isHere ? "circle.inset.filled" : "circle").foregroundStyle(isDone || isHere ? theme.accent.color : theme.muted.color).accessibilityHidden(true)
                        Text(one.name).fontWeight(isHere ? .semibold : .regular).foregroundStyle(isHere ? theme.text.color : theme.muted.color)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 8).frame(height: 30).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(isHere ? theme.raised.color : .clear)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(one.name).accessibilityValue(isDone ? "Done" : "").accessibilityAddTraits(isHere ? .isSelected : [])
            }
        }
    }

    private func buttons(_ theme: Theme) -> some View {
        HStack(spacing: 8) {
            if step != .ready { Button("Skip Setup") { finish() }.quiet(theme).help("You can open it again from the Help menu") }
            Spacer()
            if let last = step.last { Button("Back") { go(last) }.quiet(theme) }
            if let next = step.next {
                // While you type an address, Return adds it.
                Button("Continue") { go(next) }.main(theme).keyboardShortcut(address.isEmpty || step != .devices ? .defaultAction : nil)
            } else { Button("Start Using \(Umbra.name)") { finish() }.main(theme).keyboardShortcut(.defaultAction) }
        }
    }

    @ViewBuilder private func screen(_ theme: Theme) -> some View {
        switch step {
        case .welcome: welcome(theme)
        case .look: look(theme)
        case .devices: devices(theme)
        case .terminals: terminals(theme)
        case .apps: apps(theme)
        case .ready: list(SetupStep.places(model.workspace.settings), theme)
        }
    }

    @ViewBuilder private func welcome(_ theme: Theme) -> some View {
        if Mover.isNeeded() {
            card(theme) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Move Umbra to Applications?").fontWeight(.semibold)
                        Text("It's easier to find there, and it can update itself. Umbra opens again from there, and you can delete the copy you downloaded.").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                        if let problem { bad(problem, theme) }
                    }
                    Spacer(minLength: 0)
                    Button("Move and Reopen") { problem = model.moveToApplications() }.main(theme)
                }
            }
        }
        if let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().frame(width: 84, height: 84).accessibilityHidden(true) }
        list(SetupStep.brings, theme)
    }

    @ViewBuilder private func look(_ theme: Theme) -> some View {
        Picker("Dark or light", selection: settings.appearance) { Text("Same as macOS").tag(Preferences.Appearance.system); Text("Dark").tag(Preferences.Appearance.dark); Text("Light").tag(Preferences.Appearance.light) }.pickerStyle(.segmented)
        Text("Where things go").fontWeight(.semibold)
        HStack(spacing: 12) { ForEach(Layout.allCases, id: \.self) { LayoutTile(layout: $0) } }
        HStack(spacing: 10) {
            Text("Text size: \(Int(model.workspace.settings.fontSize))")
            Stepper("Text size", value: settings.fontSize, in: 6...40).labelsHidden()
            Spacer()
            Button("More Themes…") { model.showSettings(.appearance) }.quiet(theme)
        }
    }

    @ViewBuilder private func devices(_ theme: Theme) -> some View {
        let workspace = model.workspace
        Text(workspace.setupDevicesWords).foregroundStyle(workspace.setupDevices.isEmpty ? theme.muted.color : theme.text.color).fixedSize(horizontal: false, vertical: true)
        ForEach(workspace.setupDevices) { one in line(PlacesList.icon(one), one.name, one.isOnline ? one.kind : "\(one.kind), offline", theme) }
        if !workspace.hosts.isEmpty { Text("Saved by you:") }
        ForEach(workspace.hosts) { one in line("server.rack", one.name, SSHTarget(one).label, theme) }
        VStack(alignment: .leading, spacing: 6) {
            Text("Add a computer").fontWeight(.semibold)
            HStack(alignment: .bottom, spacing: 8) {
                Field(title: "Address", text: $address, hint: "me@server.example").onSubmit(add)
                Button("Add", action: add).quiet(theme).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let problem { bad(problem, theme) }
        }
    }
    private func add() {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        problem = model.workspace.addHost(address)
        if problem == nil { address = "" }
    }

    @ViewBuilder private func terminals(_ theme: Theme) -> some View {
        choice("Mark each command as worked or failed", "A tick or a cross beside each command, in new tabs.", settings.marksCommands, theme)
        choice("Reopen my tabs when Umbra opens", "In the same folders and on the same devices.", settings.restoresTabs, theme)
        choice("Keep a history of the commands I run", Workspace.historyWords, settings.keepsHistory, theme)
        choice("Tell me when a long command finishes or fails", "Only when you're looking elsewhere.", settings.tellsWhenDone, theme)
        choice("Tell me when a program needs me", "Such as Claude Code, waiting for an answer.", settings.tellsWhenNeeded, theme)
        if model.workspace.settings.tellsWhenDone || model.workspace.settings.tellsWhenNeeded {
            HStack {
                Text(mayAlert == true ? "macOS lets Umbra show alerts." : mayAlert == false ? "macOS doesn't let Umbra show alerts. You can change that in System Settings, under Notifications." : "macOS asks you once whether Umbra may show alerts.").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if mayAlert == nil { Button("Allow Alerts…") { model.alertPermission(asks: true) { mayAlert = $0 } }.quiet(theme) }
            }
        }
        VStack(alignment: .leading, spacing: 3) {
            Picker("Drop-down terminal key", selection: settings.dropDownKey) { ForEach(DropDownKey.allCases, id: \.self) { Text($0.name).tag($0) } }.fixedSize()
            Text("Brings a terminal over whatever app you're in.").foregroundStyle(theme.muted.color)
            if model.isDropKeyTaken { bad("Another app has that key. Choose a different one.", theme) }
        }
    }

    @ViewBuilder private func apps(_ theme: Theme) -> some View {
        let workspace = model.workspace, connect = Umbra.connect(Bundle.main.executableURL!.deletingLastPathComponent())
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude Code").fontWeight(.semibold)
            Text("It can open terminals in Umbra and suggest commands. It sees only the terminals it opens, and the ones you share or attach it to. To allow that, run this once in a terminal:").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            card(theme) {
                HStack(alignment: .top) {
                    Text(connect).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Copy") { model.copy(connect) }.quiet(theme)
                }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Hop, Eclipse and Perihelion").fontWeight(.semibold)
            Text(workspace.apps.isEmpty ? "Umbra works with these apps. None of them is on this computer." : workspace.appsWords).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            if workspace.apps.contains(.eclipse) { Toggle("Open web pages in Eclipse", isOn: settings.pagesInEclipse) }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("Updates").fontWeight(.semibold)
            if Umbra.isDev { Text(Umbra.devWords).foregroundStyle(theme.muted.color) } else {
                Toggle("Check for updates once a day", isOn: settings.checksForUpdates)
                Toggle("Download updates and install them when I quit", isOn: settings.installsUpdates).disabled(!workspace.settings.checksForUpdates)
            }
        }
    }

    // MARK: Parts

    private func list(_ all: [(title: String, words: String)], _ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(all, id: \.title) { one in
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.title).fontWeight(.semibold)
                    Text(one.words).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
        }
    }
    private func line(_ icon: String, _ name: String, _ words: String, _ theme: Theme) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(theme.accent.color).frame(width: 22).accessibilityHidden(true)
            Text(name)
            Spacer()
            Text(words).foregroundStyle(theme.muted.color)
        }
    }
    private func choice(_ title: String, _ words: String, _ isOn: Binding<Bool>, _ theme: Theme) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(words).font(.system(size: 12)).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true) }
        }.toggleStyle(.checkbox)
    }
    private func bad(_ words: String, _ theme: Theme) -> some View { Text(words).foregroundStyle(theme.ansi[1].color).fixedSize(horizontal: false, vertical: true) }
    private func card<Content: View>(_ theme: Theme, @ViewBuilder _ content: () -> Content) -> some View {
        content().padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.panelRadius)).fill(theme.chrome.color))
    }
}
