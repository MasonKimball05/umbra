import Foundation

/// The screens a new Umbra opens with. Each changes the same settings as the Settings window, and all of them can be skipped.
public enum SetupStep: Int, CaseIterable, Identifiable, Sendable {
    case welcome, look, devices, terminals, apps, ready
    public var id: Int { rawValue }

    /// In the list at the side.
    public var name: String {
        switch self {
        case .welcome: "Welcome"
        case .look: "Look"
        case .devices: "Devices"
        case .terminals: "Terminals"
        case .apps: "Apps and AI"
        case .ready: "Ready"
        }
    }
    public var title: String {
        switch self {
        case .welcome: "Welcome to Umbra"
        case .look: "Choose how Umbra looks"
        case .devices: "Your other devices"
        case .terminals: "What Umbra does for you"
        case .apps: "Other apps and AI"
        case .ready: "Umbra is ready"
        }
    }
    public var words: String {
        switch self {
        case .welcome: "A terminal for this computer and your other devices. Setting it up takes about a minute, and you can skip any part."
        case .look: "Umbra changes as you choose. There are more themes in Settings, under Appearance."
        case .devices: "Umbra opens terminals, files and web apps on them over SSH, with the keys and settings you already have."
        case .terminals: "You can change these at any time in Settings."
        case .apps: "Nothing here is needed. Umbra works well by itself."
        case .ready: "Here's where to find things."
        }
    }
    public var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }
    public var last: SetupStep? { SetupStep(rawValue: rawValue - 1) }

    /// On the first screen.
    public static let brings: [(title: String, words: String)] = [
        ("All your terminals together", "Tabs and splits, on this computer and the others, and a button when one needs you."),
        ("More than a terminal", "Files, web apps, saved snippets and a list of what you've run."),
        ("Private", "Your settings stay on this computer. Umbra has no account and sends nothing about you."),
    ]

    /// On the last one: what to do, and how.
    public static func places(_ settings: Preferences) -> [(title: String, words: String)] {
        func with(_ words: String, _ one: Shortcut) -> String { settings.keys(for: one).map { "\(words), \($0.title)" } ?? words }
        let side = settings.layout == .hop ? "The buttons beside the island" : "The list at the side"
        return [
            ("Find or do anything", with("Search or connect", .palette)),
            ("Open another terminal", with("The + button", .newTab)),
            ("Your devices, files and snippets", side),
            ("See every terminal", with("All Terminals", .allTerminals)),
            ("Change anything", with("Settings", .settings)),
        ]
    }
}

extension Workspace {
    /// Until you've finished the screens or skipped them.
    public var wantsSetup: Bool { Versions.wantsSetup }
    public func finishSetup() { Versions.finishSetup() }

    /// Your other computers, for the setup screens.
    public var setupDevices: [Device] { devices.filter { !$0.isMe && $0.takesSSH } }
    public var setupDevicesWords: String {
        if !setupDevices.isEmpty { return "Found on your Tailscale network:" }
        return isTailscaleOn && !devices.isEmpty ? "There are no other computers on your Tailscale network yet." : "With Tailscale on this computer, your devices show up here by themselves. You can also add a computer by its address."
    }

    /// From one line, such as me@server or server:2222. Says what's wrong, if it can't.
    public func addHost(_ text: String) -> String? {
        guard let target = Self.target(text) else { return "Type an address, such as me@server.example." }
        if hosts.contains(where: { SSHTarget($0) == target }) { return "\(target.label) is already saved." }
        do { try save(SavedHost(name: target.address, address: target.address, user: target.user, port: target.port)) } catch { return error.localizedDescription }
        return nil
    }
}

extension Umbra {
    /// The one for trying things out: beside the real one, with its own name, settings and links. It never updates itself.
    public static let isDev = Bundle.main.bundleIdentifier == "com.masonkimball.Umbra.dev"
    public static let name = isDev ? "Umbra Dev" : "Umbra"

    public static let devWords = "Umbra Dev doesn't update itself. scripts/build-dev.sh makes a new one."

    /// What Claude Code calls its connection to this one.
    static let connection = isDev ? "umbra-dev" : "umbra"
    /// What lets Claude Code use this Umbra. `folder` is where its programs are.
    public static func connect(_ folder: URL) -> String {
        "claude mcp add --scope user \(connection) -- '\(folder.appendingPathComponent("umbra-mcp").path)'"
    }
}
