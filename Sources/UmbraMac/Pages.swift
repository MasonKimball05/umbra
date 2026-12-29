import AppKit
import SwiftUI
import UmbraCore

/// A window of its own beside the main one, such as an update, what's new or a report.
@MainActor final class Pages {
    private unowned let model: AppModel
    private var windows: [String: NSWindow] = [:]
    init(_ model: AppModel) { self.model = model }

    /// The one that's open already comes to the front, with what's typed in it.
    func show<Content: View>(_ title: String, _ size: NSSize, _ content: Content) {
        let window = windows[title].flatMap { $0.isVisible || $0.isMiniaturized ? $0 : nil } ?? {
            let new = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            new.title = title
            new.isReleasedWhenClosed = false
            new.contentMinSize = NSSize(width: 440, height: 300)
            let view = NSHostingView(rootView: Page(content: content).environmentObject(model))
            // The window has its own size, and long text scrolls in it.
            view.sizingOptions = []
            new.contentView = view
            new.setContentSize(size)
            new.center()
            windows[title] = new
            return new
        }()
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
    }
    func close(_ title: String) { windows[title]?.close() }
    func closeAll() { for window in windows.values { window.close() } }
}

/// In Umbra's theme.
private struct Page<Content: View>: View {
    @EnvironmentObject var model: AppModel
    let content: Content
    var body: some View {
        let theme = model.theme
        content.font(.system(size: 13)).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(theme.text.color).background(theme.background.color).tint(theme.accent.color)
            .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }
}

private struct Changes: View {
    @EnvironmentObject var model: AppModel
    let changes: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(changes.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(model.theme.muted.color).accessibilityHidden(true)
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UpdatePage: View {
    static let title = "Umbra Update"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let updater = model.workspace.updater, theme = model.theme
        VStack(alignment: .leading, spacing: 14) {
            if let new = updater.release {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Umbra \(new.version)").font(.system(size: 19, weight: .semibold))
                    Text("You have \(Umbra.version).").foregroundStyle(theme.muted.color)
                }
                ScrollView { Changes(changes: new.changes) }.frame(maxHeight: .infinity)
                status(updater, theme)
                buttons(updater, theme, new)
            } else {
                // Skipped, or a newer look found nothing.
                Text(updater.words)
                Spacer()
            }
        }.textSelection(.enabled)
    }

    @ViewBuilder private func status(_ updater: Updater, _ theme: Theme) -> some View {
        switch updater.state {
        case .downloading:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: updater.progress.fraction ?? 0)
                Text(updater.progress.title).fontWeight(.medium).monospacedDigit()
                Text(updater.progress.detail).foregroundStyle(theme.muted.color).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        case .stopped(_, let why): words(why, theme.ansi[1])
        case .ready: words("It's downloaded and checked, and goes in when you quit Umbra. Or restart now: \(updater.cost)", theme.text)
        default: if let problem = updater.problem { words(problem, theme.muted) }
        }
    }
    private func words(_ text: String, _ color: RGB) -> some View { Text(text).foregroundStyle(color.color).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private func buttons(_ updater: Updater, _ theme: Theme, _ new: Release) -> some View {
        HStack(spacing: 8) {
            switch updater.state {
            case .downloading:
                Spacer()
                Button("Cancel Download") { updater.cancel() }.quiet(theme)
                if updater.progress.canPause { Button(updater.progress.isPaused ? "Resume" : "Pause") { updater.pause() }.quiet(theme) }
            case .ready:
                Button("Skip This Version") { updater.skip(); close() }.quiet(theme)
                Spacer()
                Button("When I Quit") { close() }.quiet(theme)
                Button("Restart Now") { updater.restart() }.main(theme)
            default:
                Button("Skip This Version") { updater.skip(); close() }.quiet(theme)
                Spacer()
                Button("Later") { close() }.quiet(theme).keyboardShortcut(.cancelAction)
                if updater.problem != nil { Button("Open Release Page") { model.open(new.page) }.main(theme) } else { Button(isStopped(updater) ? "Try Again" : "Update") { updater.install() }.main(theme).keyboardShortcut(.defaultAction) }
            }
        }
    }
    private func isStopped(_ updater: Updater) -> Bool { if case .stopped = updater.state { true } else { false } }
    private func close() { model.pages.close(Self.title) }
}

struct NewsPage: View {
    static let title = "What's New in Umbra"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if News.everything.isEmpty { Text("This copy of Umbra came without its list of changes.") }
                    ForEach(News.everything) { one in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 8) {
                                Text(one.version).font(.system(size: 16, weight: .semibold))
                                if one.version == Umbra.version { Text("You have this one").foregroundStyle(theme.accent.color) }
                            }
                            Changes(changes: one.changes)
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            HStack { Spacer(); Button("Close") { model.pages.close(Self.title) }.main(theme).keyboardShortcut(.cancelAction) }
        }.textSelection(.enabled)
    }
}

struct FeedbackPage: View {
    static let title = "Send Feedback", afterCrash = "Report a Crash"
    @EnvironmentObject var model: AppModel
    let hasCrashed: Bool, details: String
    @State private var said = ""
    @State private var includes = true
    @State private var isOpen = false
    @State private var isCopied = false
    @FocusState private var isTyping: Bool

    var body: some View {
        let theme = model.theme, shape = RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius))
        VStack(alignment: .leading, spacing: 12) {
            Text(hasCrashed ? "What were you doing when Umbra quit?" : "What went wrong, or what would you like?").font(.system(size: 15, weight: .semibold))
            TextEditor(text: $said).focused($isTyping).font(.system(size: 13)).scrollContentBackground(.hidden).padding(6).frame(minHeight: 90)
                .background(shape.fill(theme.chrome.color)).overlay(shape.strokeBorder((isTyping ? theme.accent : theme.border).color)).accessibilityLabel("Your report")
            HStack {
                Toggle("Include technical details: versions, and recent errors and crashes", isOn: $includes)
                Spacer()
                Button(isOpen ? "Hide Details" : "See Details") { isOpen.toggle() }.quiet(theme).disabled(!includes)
            }
            if isOpen, includes {
                ScrollView { Text(details).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .frame(minHeight: 110).background(shape.fill(theme.chrome.color)).overlay(shape.strokeBorder(theme.border.color))
            }
            Text("Umbra sends nothing itself. GitHub opens in your browser with this filled in, and you post it there, where anyone can read it. Nothing from your terminals is in the details.").font(.system(size: 12)).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button(isCopied ? "Copied" : "Copy Report") { model.copy(Feedback.title(said, crashed: hasCrashed) + "\n\n" + report); isCopied = true }.quiet(theme)
                Button("Open GitHub Issue") { model.open(Feedback.issue(Feedback.title(said, crashed: hasCrashed), report)) }.main(theme)
            }
        }.onAppear { isTyping = true }.onChange(of: said) { isCopied = false }.onChange(of: includes) { isCopied = false }
    }
    private var report: String { Feedback.report(said, includes ? details : nil) }
}
