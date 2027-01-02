import Foundation

/// Keys pressed together, such as ⇧⌘T. Kept as words: "cmd+shift+t".
public struct Keys: Hashable, Sendable {
    public struct Held: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Held(rawValue: 1), alt = Held(rawValue: 2), shift = Held(rawValue: 4), command = Held(rawValue: 8)
        /// In the order each system writes them.
        static let names: [(held: Held, word: String, sign: String, title: String)] = [(.control, "ctrl", "⌃", "Ctrl"), (.alt, "alt", "⌥", "Alt"), (.shift, "shift", "⇧", "Shift"), (.command, "cmd", "⌘", "Super")]
    }
    public let held: Held
    /// A letter or sign as it is without Shift, or one of `named`, or f1 to f12.
    public let key: String

    static let named = ["up": "↑", "down": "↓", "left": "←", "right": "→", "pageup": "Page Up", "pagedown": "Page Down", "home": "Home", "end": "End"]
    var isFunction: Bool { key.count > 1 && key.first == "f" }

    /// nil for a key that can't be part of a shortcut, such as Return.
    public init?(_ held: Held, _ key: String) {
        // Plus and equals are one key on many keyboards, and people press it with Shift or without.
        let key = key == "=" || key == "plus" ? "+" : key.lowercased()
        let isSign = key.unicodeScalars.count == 1 && key.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 && !(0xf700...0xf8ff).contains($0.value) && !$0.properties.isWhitespace && $0.properties.generalCategory != .control }
        guard isSign || Self.named[key] != nil || (1...12).contains(where: { key == "f\($0)" }) else { return nil }
        self.key = key
        self.held = key == "+" ? held.subtracting(.shift) : held
    }
    init?(_ text: String) {
        var parts = text.components(separatedBy: "+")
        guard let last = parts.popLast() else { return nil }
        var held = Held()
        for part in parts { guard let one = Held.names.first(where: { $0.word == part }) else { return nil }; held.insert(one.held) }
        self.init(held, last)
    }
    var text: String { (Held.names.filter { held.contains($0.held) }.map(\.word) + [key == "+" ? "plus" : key]).joined(separator: "+") }

    /// As menus show it.
    public var title: String {
        let last = Self.named[key] ?? key.uppercased(), all = Held.names.filter { held.contains($0.held) }
        #if os(macOS)
        return all.map(\.sign).joined() + last
        #else
        return (all.map(\.title) + [last]).joined(separator: "+")
        #endif
    }
}

/// Everything a key can do that you may give another key.
public enum Shortcut: String, CaseIterable, Sendable {
    case newTab, reopenTab, splitSide, splitStacked, close, closeTab, nextTab, previousTab, nextSplit, previousSplit
    case find, findNext, findPrevious, previousCommand, nextCommand, copyLastOutput, clear
    case palette, allTerminals, nextForYou, history, files, saveFile, webApps, health, runs, newHost, saveTabs
    case attachClaude, shareAI, askHop, openInPerihelion, showErrors
    case sidebar, notes, bigger, smaller, actualSize, settings

    public enum Group: String, CaseIterable, Sendable { case tabs = "Tabs and splits", terminal = "In a terminal", places = "Find and open", apps = "AI and your other apps", window = "Window" }
    public var group: Group {
        switch self {
        case .newTab, .reopenTab, .splitSide, .splitStacked, .close, .closeTab, .nextTab, .previousTab, .nextSplit, .previousSplit: .tabs
        case .find, .findNext, .findPrevious, .previousCommand, .nextCommand, .copyLastOutput, .clear: .terminal
        case .palette, .allTerminals, .nextForYou, .history, .files, .saveFile, .webApps, .health, .runs, .newHost, .saveTabs: .places
        case .attachClaude, .shareAI, .askHop, .openInPerihelion, .showErrors: .apps
        case .sidebar, .notes, .bigger, .smaller, .actualSize, .settings: .window
        }
    }

    /// The one for something in the search.
    static func named(_ title: String) -> Shortcut? {
        let others: [String: Shortcut] = ["Find in Terminal": .find, "Close Terminal": .close, "Show Sidebar": .sidebar, "Hide Sidebar": .sidebar, "Run a Snippet on Several Devices": .runs]
        return others[title] ?? here.first { $0.menuTitle.replacingOccurrences(of: "…", with: "") == title }
    }

    /// As the Mac's menus say it. The dots mean that something opens first.
    public var menuTitle: String {
        switch self {
        case .newTab: "New Tab"; case .reopenTab: "Reopen Closed Tab"; case .splitSide: "Split Side by Side"; case .splitStacked: "Split Top and Bottom"
        case .close: "Close"; case .closeTab: "Close Tab"; case .nextTab: "Next Tab"; case .previousTab: "Previous Tab"; case .nextSplit: "Next Split"; case .previousSplit: "Previous Split"
        case .find: "Find…"; case .findNext: "Find Next"; case .findPrevious: "Find Previous"; case .previousCommand: "Previous Command"; case .nextCommand: "Next Command"
        case .copyLastOutput: "Copy Last Output"; case .clear: "Clear"
        case .palette: "Command Palette…"; case .allTerminals: "All Terminals…"; case .nextForYou: "Next One That Needs Me"; case .history: "Command History…"; case .files: "Browse Files"
        case .saveFile: "Save File"; case .webApps: "Web Apps on Your Devices…"; case .health: "Device Health…"; case .runs: "Run on Several Devices…"; case .newHost: "New Host…"; case .saveTabs: "Save Tabs as Workspace…"
        case .attachClaude: "Attach a Claude Session…"; case .shareAI: "Share with AIs…"; case .askHop: "Ask Claude in Hop"; case .openInPerihelion: "Open in Perihelion"; case .showErrors: "Show Errors in Perihelion"
        case .sidebar: "Sidebar"; case .notes: "Notes"; case .bigger: "Bigger"; case .smaller: "Smaller"; case .actualSize: "Actual Size"; case .settings: "Settings…"
        }
    }
    public var title: String {
        switch self {
        case .close: "Close Terminal or File"
        case .sidebar: "Show or Hide the Sidebar"
        case .notes: "Show or Hide the Notes"
        case .bigger: "Bigger Text"
        case .smaller: "Smaller Text"
        case .actualSize: "Usual Text Size"
        default: menuTitle.replacingOccurrences(of: "…", with: "")
        }
    }

    /// The ones this system has.
    public static let here: [Shortcut] = {
        #if os(macOS)
        allCases
        #else
        // The find bar has its own buttons and keys for these.
        allCases.filter { ![.findNext, .findPrevious].contains($0) }
        #endif
    }()

    public var usual: Keys? {
        #if os(macOS)
        let text = switch self {
        case .newTab: "cmd+t"; case .reopenTab: "shift+cmd+t"; case .splitSide: "cmd+d"; case .splitStacked: "shift+cmd+d"; case .close: "cmd+w"; case .closeTab: "shift+cmd+w"
        case .nextTab: "shift+cmd+]"; case .previousTab: "shift+cmd+["; case .nextSplit: "alt+cmd+right"; case .previousSplit: "alt+cmd+left"
        case .find: "cmd+f"; case .findNext: "cmd+g"; case .findPrevious: "shift+cmd+g"; case .previousCommand: "cmd+up"; case .nextCommand: "cmd+down"; case .copyLastOutput: "shift+cmd+c"; case .clear: "cmd+k"
        case .palette: "shift+cmd+p"; case .allTerminals: "shift+cmd+m"; case .nextForYou: "shift+cmd+j"; case .history: "shift+cmd+y"; case .files: "shift+cmd+e"; case .saveFile: "cmd+s"
        case .webApps: "shift+cmd+b"; case .runs: "shift+cmd+r"; case .newHost: "shift+cmd+n"
        case .shareAI: "shift+cmd+a"; case .askHop: "shift+cmd+h"; case .openInPerihelion: "shift+cmd+l"
        case .sidebar: "ctrl+cmd+s"; case .notes: "alt+cmd+0"; case .bigger: "cmd+plus"; case .smaller: "cmd+-"; case .actualSize: "cmd+0"; case .settings: "cmd+,"
        case .health, .saveTabs, .showErrors, .attachClaude: ""
        }
        #else
        let text = switch self {
        case .newTab: "ctrl+shift+t"; case .reopenTab: "ctrl+shift+z"; case .splitSide: "ctrl+shift+d"; case .splitStacked: "ctrl+shift+s"; case .close: "ctrl+shift+w"
        case .nextTab: "ctrl+pagedown"; case .previousTab: "ctrl+pageup"; case .nextSplit: "ctrl+shift+right"; case .previousSplit: "ctrl+shift+left"
        case .find: "ctrl+shift+f"; case .previousCommand: "ctrl+shift+up"; case .nextCommand: "ctrl+shift+down"; case .copyLastOutput: "ctrl+shift+o"; case .clear: "ctrl+shift+k"
        case .palette: "ctrl+shift+p"; case .allTerminals: "ctrl+shift+m"; case .nextForYou: "ctrl+shift+j"; case .history: "ctrl+shift+y"; case .files: "ctrl+shift+e"; case .saveFile: "ctrl+s"
        case .webApps: "ctrl+shift+b"; case .runs: "ctrl+shift+r"; case .newHost: "ctrl+shift+n"
        case .shareAI: "ctrl+shift+a"; case .askHop: "ctrl+shift+h"; case .openInPerihelion: "ctrl+shift+l"
        case .sidebar: "f9"; case .notes: "f10"; case .bigger: "ctrl+plus"; case .smaller: "ctrl+-"; case .actualSize: "ctrl+0"; case .settings: "ctrl+,"
        case .closeTab, .findNext, .findPrevious, .health, .saveTabs, .showErrors, .attachClaude: ""
        }
        #endif
        return Keys(text)
    }

    /// Keys that always do the same.
    static let fixed: [(name: String, keys: [String])] = {
        #if os(macOS)
        [("Quit", ["cmd+q"]), ("Hide", ["cmd+h"]), ("Hide Others", ["alt+cmd+h"]), ("Minimize", ["cmd+m"]), ("Full Screen", ["ctrl+cmd+f"]), ("Next Window", ["cmd+`", "shift+cmd+`"]),
         ("Copy", ["cmd+c"]), ("Paste", ["cmd+v"]), ("Cut", ["cmd+x"]), ("Select All", ["cmd+a"]), ("Undo", ["cmd+z"]), ("Redo", ["shift+cmd+z"]), ("Tab 1 to 8", (1...8).map { "cmd+\($0)" }), ("Last Tab", ["cmd+9"])]
        #else
        [("Copy", ["ctrl+shift+c"]), ("Paste", ["ctrl+shift+v"]), ("Find in a file", ["ctrl+f"]), ("Tab 1 to 8", (1...8).map { "alt+\($0)" }), ("Last Tab", ["alt+9"])]
        #endif
    }()
    /// Those, for Settings.
    public static let fixedWords = fixed.map { one in
        let all = one.keys.compactMap { Keys($0)?.title }
        return "\(one.name): \(all.count > 2 ? "\(all[0]) to \(all[all.count - 1])" : all[0])"
    }.joined(separator: ", ") + "."

    /// Where it's kept. A backup can go from a Mac to Ubuntu, where the keys are others.
    var id: String {
        #if os(macOS)
        "mac.\(rawValue)"
        #else
        "ubuntu.\(rawValue)"
        #endif
    }

    /// What's wrong with the keys by themselves: what you type, and what shells use, has to reach the terminal.
    func refusal(_ keys: Keys) -> String? {
        #if os(macOS)
        return keys.held.contains(.command) || keys.isFunction ? nil : "Hold ⌘ too, or use one of F1 to F12. Terminals need the others."
        #else
        if keys.held.contains(.command) { return "Your desktop keeps the Super key for itself. Hold Ctrl and Shift instead." }
        if keys.isFunction || (keys.held.contains(.control) && !keys.held.isDisjoint(with: [.shift, .alt])) { return nil }
        // Only in a file, where no shell needs them.
        if keys.held == .control, self == .saveFile || ["+", "-", "0", ",", ".", ";", "pageup", "pagedown"].contains(keys.key) { return nil }
        return "Hold Ctrl and Shift too, or use one of F1 to F12. Terminals need the others."
        #endif
    }
}

extension Preferences {
    /// What it's on now. nil for nothing.
    public func keys(for one: Shortcut) -> Keys? {
        if let saved = shortcuts[one.id] {
            if saved.isEmpty { return nil }
            if let keys = Keys(saved), problem(with: keys, for: one) == nil { return keys }
        }
        // Your choice for something else comes before what's usual, also when a new version brings a new one.
        guard let usual = one.usual, !Shortcut.here.contains(where: { $0 != one && shortcuts[$0.id] == usual.text }), problem(with: usual, for: one) == nil else { return nil }
        return usual
    }
    public func isChanged(_ one: Shortcut) -> Bool { keys(for: one) != one.usual }
    public func shortcut(on keys: Keys, except one: Shortcut? = nil) -> Shortcut? {
        // What you'd type is never one.
        guard keys.isFunction || !keys.held.subtracting(.shift).isEmpty else { return nil }
        return Shortcut.here.first { $0 != one && self.keys(for: $0) == keys }
    }

    /// “New tab (⌘T)”, or only the words.
    public func tip(_ words: String, _ one: Shortcut) -> String { keys(for: one).map { "\(words) (\($0.title))" } ?? words }

    /// Why it can't be on those.
    func problem(with keys: Keys, for one: Shortcut) -> String? {
        if let fixed = Shortcut.fixed.first(where: { $0.keys.contains { Keys($0) == keys } }) { return "\(keys.title) is always used for \(fixed.name)." }
        #if os(macOS)
        if dropDownKey == .f12, keys == Keys("f12") { return "F12 shows the drop-down terminal. You can change that under Terminals." }
        #endif
        return one.refusal(keys)
    }

    /// Whatever had those keys is left with none.
    mutating func set(_ keys: Keys?, for one: Shortcut) {
        if let keys, let other = shortcut(on: keys, except: one) { shortcuts[other.id] = "" }
        shortcuts[one.id] = keys == one.usual ? nil : keys?.text ?? ""
    }
    /// This system's.
    mutating func forgetShortcuts() { for one in Shortcut.allCases { shortcuts[one.id] = nil } }
}

/// Changing them, in Settings. It draws nothing itself.
@MainActor public final class ShortcutPicker {
    private unowned let workspace: Workspace
    /// Waits for keys to be pressed.
    public private(set) var picking: Shortcut?
    /// What was wrong with the last ones.
    public private(set) var problem: String?
    /// They're something else's.
    public private(set) var wanted: Keys?

    init(_ workspace: Workspace) { self.workspace = workspace }

    public func start(_ one: Shortcut) { (picking, problem, wanted) = (one, nil, nil); workspace.changed() }
    public func cancel() { guard picking != nil else { return }; (picking, problem, wanted) = (nil, nil, nil); workspace.changed() }

    /// What to say while it waits.
    public var words: String {
        if let wanted, let other = workspace.settings.shortcut(on: wanted, except: picking) { return "\(wanted.title) is \(other.title) now. Use it here instead?" }
        return [problem, "Press the new keys. Escape cancels."].compactMap(\.self).joined(separator: " ")
    }

    /// nil for a key that can't be used.
    public func press(_ keys: Keys?) {
        guard let picking else { return }
        wanted = nil
        guard let keys else { problem = "That key can't be a shortcut."; return workspace.changed() }
        problem = workspace.settings.problem(with: keys, for: picking)
        if problem != nil { return workspace.changed() }
        if workspace.settings.shortcut(on: keys, except: picking) != nil { wanted = keys; return workspace.changed() }
        use(keys)
    }
    /// The answer to that question.
    public func take() { if let wanted { use(wanted) } }
    /// For Return. false when nothing was asked.
    public func answer() -> Bool { guard wanted != nil else { return false }; take(); return true }
    public func useNone() { use(nil) }
    /// Asks first when something else has them by now.
    public func useUsual(_ one: Shortcut) { start(one); if let usual = one.usual { press(usual) } else { use(nil) } }

    public var canReset: Bool { Shortcut.here.contains { workspace.settings.isChanged($0) } }
    public func reset() {
        workspace.window?.confirm("Reset every shortcut?", "The ones you changed go back to how Umbra came.", yes: "Reset") { [weak self] in
            self?.cancel()
            self?.workspace.settings.forgetShortcuts()
        }
    }

    private func use(_ keys: Keys?) {
        guard let one = picking else { return }
        (picking, problem, wanted) = (nil, nil, nil)
        var now = workspace.settings
        now.set(keys, for: one)
        if now == workspace.settings { workspace.changed() } else { workspace.settings = now }
    }
}

extension Workspace {
    /// Whether it can do anything on this computer, or it has keys you gave it.
    public func has(_ one: Shortcut) -> Bool {
        switch one {
        case .askHop: apps.contains(.hop) || settings.isChanged(one)
        case .openInPerihelion, .showErrors: apps.contains(.perihelion) || settings.isChanged(one)
        default: true
        }
    }
}
