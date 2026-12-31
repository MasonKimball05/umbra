import Foundation

/// One part of an update, for the row of marks by the bar.
public struct UpdateStep: Equatable, Sendable {
    /// `yours` waits for you.
    public enum State: Sendable { case waiting, working, paused, yours, done, failed }
    public let title: String, state: State
    /// For screen readers.
    public var spoken: String {
        let words = switch state { case .waiting: "not yet"; case .working: "now"; case .paused: "paused"; case .yours: "waiting for you"; case .done: "done"; case .failed: "didn't work" }
        return "\(title): \(words)"
    }
}

/// How it all stands, as one mark.
public enum UpdateLight: Sendable { case none, new, working, paused, yours, good, bad }

/// A button by the status, the same in the bar and in Settings.
public struct UpdateAction {
    public let title: String, isMain: Bool, run: @MainActor () -> Void
}

/// What the bar under the window, the update's own window and Settings show.
extension Updater {
    #if os(macOS)
    static let parts = ["Download", "Check", "Restart"]
    #else
    static let parts = ["Download", "Check", "Install", "Restart"]
    #endif

    /// Empty when nothing's under way.
    public var steps: [UpdateStep] {
        switch state {
        case .downloading: Self.steps(at, progress.isPaused ? .paused : .working)
        case .stopped: Self.steps(at, .failed)
        case .installing: Self.steps(2, .working)
        case .ready, .installed: Self.steps(Self.parts.count - 1, .yours)
        default: []
        }
    }
    static func steps(_ at: Int, _ now: UpdateStep.State) -> [UpdateStep] {
        parts.enumerated().map { UpdateStep(title: $1, state: $0 < at ? .done : $0 == at ? now : .waiting) }
    }

    public var light: UpdateLight {
        switch state {
        case .idle: .none
        case .checking, .installing: .working
        case .downloading: progress.isPaused ? .paused : .working
        case .latest: .good
        case .found: .new
        case .ready, .installed: .yours
        case .stopped, .failed: .bad
        }
    }

    public var headline: String {
        switch state {
        case .idle: "You have Umbra \(Umbra.version)"
        case .checking: "Checking for updates…"
        case .latest: "Umbra is up to date"
        case .found(let new): "Umbra \(new.version) is available"
        case .downloading(let new): "Umbra \(new.version): \(progress.title)"
        case .stopped(let new, _): "Umbra \(new.version) isn't installed"
        case .ready(let new): "Umbra \(new.version) is ready"
        case .installing(let new): "Installing Umbra \(new.version)…"
        case .installed(let new): "Umbra \(new.version) is installed"
        case .failed: "The check didn't work"
        }
    }
    public var detail: String {
        switch state {
        case .idle, .checking: ""
        case .latest: "You have \(Umbra.version)." + (lastHeard.map { " Checked " + Self.when($0) + "." } ?? "")
        case .found: "You have \(Umbra.version)."
        case .downloading: progress.detail
        case .stopped(_, let why), .failed(let why): why
        case .ready: "It goes in when you quit Umbra, or restart now."
        case .installing: "Ubuntu may ask for your password in the tab “\(Self.tab)”."
        case .installed: "Restart Umbra to use it."
        }
    }
    /// Whether a window that wide has room for words in the bar. Without the moving part there's more.
    public func hasRoom(_ width: Int) -> Bool { width >= Look.wordyUpdate - (isMoving ? 0 : 180) }
    public func hasRoomForSteps(_ width: Int) -> Bool { width >= Look.stepsUpdate - (isMoving ? 0 : 120) }
    /// For the bar, which has less room.
    public var brief: String { if case .downloading = state, !progress.left.isEmpty { progress.left } else { detail } }
    static let tab = "Updating Umbra"
    static func when(_ date: Date) -> String {
        let format = DateFormatter()
        format.timeStyle = .short
        if Calendar.current.isDateInToday(date) { return "today at " + format.string(from: date) }
        format.dateStyle = .medium
        return format.string(from: date)
    }

    /// Whether there are steps to show at all, and whether one is moving.
    public var hasBar: Bool { !steps.isEmpty }
    public var isMoving: Bool { switch state { case .downloading, .installing: true; default: false } }
    /// The button at the top. The bar has its own, and tells more.
    public var topButton: String? { showsBar ? nil : button }
    /// From 0 to 1, or nil while that can't be told, and it only moves.
    public var fraction: Double? { if case .downloading = state, at == 0 { progress.fraction } else { nil } }

    /// Under the terminals, once you've asked for an update. One that comes by itself stays out of the way.
    public var showsBar: Bool { hasBar && isAsked && hidden != headlineKind }
    /// Until it gets to something else.
    public func hideBar() { hidden = headlineKind }
    var headlineKind: String { switch state { case .downloading: "downloading"; case .stopped: "stopped"; case .ready: "ready"; case .installing: "installing"; case .installed: "installed"; default: "" } }

    public var actions: [UpdateAction] {
        func one(_ title: String, main: Bool = false, _ run: @escaping @MainActor () -> Void) -> UpdateAction { UpdateAction(title: title, isMain: main, run: run) }
        switch state {
        case .checking: return []
        case .idle, .latest, .failed: return [one("Check Now") { [weak self] in self?.check(asked: true) }]
        case .found: return [one("Update…", main: true) { [weak self] in self?.show() }]
        case .downloading:
            let pause = one(progress.isPaused ? "Resume" : "Pause") { [weak self] in self?.pause() }
            return [one("Cancel Download") { [weak self] in self?.cancel() }] + (progress.canPause ? [pause] : [])
        case .stopped: return [hasTab ? one("Show the Tab", main: true) { [weak self] in self?.show() } : one("Try Again", main: true) { [weak self] in self?.install() }]
        case .installing: return [one("Show the Tab", main: true) { [weak self] in self?.show() }]
        case .ready, .installed: return [one("Restart Now", main: true) { [weak self] in self?.restart() }]
        }
    }
}

/// The pages of Settings, in their order.
public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case appearance, layout, terminals, shortcuts, alerts, apps, ai, updates, help
    public var id: Self { self }
    public var title: String {
        switch self {
        case .appearance: "Appearance"
        case .layout: "Layout and Icon"
        case .terminals: "Terminals"
        case .shortcuts: "Shortcuts"
        case .alerts: "Alerts"
        case .apps: "Your Other Apps"
        case .ai: "AI"
        case .updates: "Updates"
        case .help: "Backup and Help"
        }
    }
    /// What's there, for the palette.
    public var words: String {
        switch self {
        case .appearance: "Themes and text"
        case .layout: "Where things are, and Umbra's icon"
        case .terminals: "Tabs, command history, the drop-down and lasting connections"
        case .shortcuts: "See every key, and change them"
        case .alerts: "When Umbra tells you something"
        case .apps: "Hop, Eclipse and Perihelion"
        case .ai: "Let Claude Code use Umbra"
        case .updates: "New versions of Umbra"
        case .help: "Backups, logs, feedback and what's new"
        }
    }
}
