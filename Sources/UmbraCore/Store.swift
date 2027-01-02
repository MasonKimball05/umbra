import Foundation

/// Where Umbra keeps its settings. UMBRA_HOME moves it, for tests.
public enum Folder {
    public static var home: String { NSHomeDirectory() }

    public static var data: URL {
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["UMBRA_HOME"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        #if os(macOS)
        return URL(fileURLWithPath: home + "/Library/Application Support/\(Umbra.name)")
        #else
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
        return URL(fileURLWithPath: config + "/umbra")
        #endif
    }

    /// Only you can open it: it holds the way in for AIs.
    public static func prepare() throws {
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data.path)
    }
}

public struct SavedHost: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    /// A host name, address or name from your SSH settings.
    public var address: String
    public var user = ""
    public var port: Int?
    /// Run once signed in, such as `tmux attach`.
    public var command = ""

    public init(name: String, address: String, user: String = "", port: Int? = nil, command: String = "") {
        self.name = name
        self.address = address
        self.user = user
        self.port = port
        self.command = command
    }
}

public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    public var command: String
    /// Whether to press Return as well.
    public var runs = false
    /// Whether to ask for its blanks. Not there in one saved before Umbra had blanks.
    public var asks: Bool? = true

    public init(name: String, command: String, runs: Bool = false) {
        self.name = name
        self.command = command
        self.runs = runs
    }
}

/// The icons to choose from. Each is a picture in Resources/icons, drawn by scripts/icons.swift.
public enum AppIcon: String, Codable, CaseIterable, Sendable {
    case earthshine, night, slim, block, blood, glow, dawn, daylight, teal
    public var name: String {
        switch self {
        case .earthshine: "Earthshine"; case .night: "Night"; case .slim: "Slim"; case .block: "Block Cursor"; case .blood: "Blood Moon"
        case .glow: "Glow"; case .dawn: "Dawn"; case .daylight: "Daylight"; case .teal: "Teal"
        }
    }
}

/// A few that other apps seldom use.
public enum DropDownKey: String, Codable, CaseIterable, Sendable {
    case off, optionGrave, controlGrave, controlOptionT, f12
    public var name: String { switch self { case .off: "Off"; case .optionGrave: "⌥`"; case .controlGrave: "⌃`"; case .controlOptionT: "⌃⌥T"; case .f12: "F12" } }
}

public struct Preferences: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, dark, light }
    public var appearance = Appearance.system
    public var darkTheme = "Umbra"
    public var lightTheme = "Corona"
    public private(set) var layout = Layout.umbra
    public var icon = AppIcon.earthshine
    public var fontName = ""
    public var fontSize = 13.0
    public var restoresTabs = true
    public var showsSidebar = true
    public var checksForUpdates = true
    /// On the Mac: new versions download by themselves and go in when Umbra quits.
    public var installsUpdates = false
    /// Has new shells say where commands start and end.
    public var marksCommands = true
    public var tellsWhenDone = true
    public var tellsWhenNeeded = true
    /// How long a command takes, in seconds, before its end is news.
    public var longCommand = 10
    /// The devices and hosts whose terminals outlast the connection, by address.
    public var lasting: [String] = []
    /// Those asked regularly how they're doing, by address. Empty for this one.
    public internal(set) var watched: [String] = []
    /// The devices and hosts you've set up command marks on, by address.
    var setUp: [String] = []
    /// A version you didn't want.
    public var skippedUpdate = ""
    /// Web pages go to Eclipse rather than your usual browser.
    public var pagesInEclipse = false
    /// The Space they open in. Empty for the one you're in.
    public var eclipseSpace = ""
    /// Hop shows Umbra's alerts, and Umbra those it doesn't.
    public var alertsInHop = false
    /// Hop may know your snippets' names, never what's in them.
    public var snippetsInHop = false
    /// Commands you run are kept, to find again.
    public var keepsHistory = false
    /// The key that shows the drop-down terminal from any app, on the Mac.
    public var dropDownKey = DropDownKey.off
    /// Only the ones you changed, each system's by itself. Empty for no keys.
    var shortcuts: [String: String] = [:]

    public init() {}

    /// Settings from an older or newer Umbra keep what's understood.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ other: T) -> T { (try? box.decodeIfPresent(T.self, forKey: key)) ?? other }
        appearance = value(.appearance, appearance)
        darkTheme = Theme.current(value(.darkTheme, darkTheme))
        lightTheme = Theme.current(value(.lightTheme, lightTheme))
        layout = value(.layout, layout)
        icon = value(.icon, icon)
        fontName = value(.fontName, fontName)
        fontSize = min(40, max(6, value(.fontSize, fontSize)))
        restoresTabs = value(.restoresTabs, restoresTabs)
        showsSidebar = value(.showsSidebar, showsSidebar)
        checksForUpdates = value(.checksForUpdates, checksForUpdates)
        installsUpdates = value(.installsUpdates, installsUpdates)
        marksCommands = value(.marksCommands, marksCommands)
        tellsWhenDone = value(.tellsWhenDone, tellsWhenDone)
        tellsWhenNeeded = value(.tellsWhenNeeded, tellsWhenNeeded)
        longCommand = min(3600, max(1, value(.longCommand, longCommand)))
        lasting = value(.lasting, lasting)
        watched = value(.watched, watched)
        setUp = value(.setUp, setUp)
        skippedUpdate = value(.skippedUpdate, skippedUpdate)
        pagesInEclipse = value(.pagesInEclipse, pagesInEclipse)
        eclipseSpace = value(.eclipseSpace, eclipseSpace)
        alertsInHop = value(.alertsInHop, alertsInHop)
        snippetsInHop = value(.snippetsInHop, snippetsInHop)
        keepsHistory = value(.keepsHistory, keepsHistory)
        dropDownKey = value(.dropDownKey, dropDownKey)
        shortcuts = value(.shortcuts, shortcuts)
    }

    /// The choices for `longCommand`.
    public static let lengths = [(5, "5 seconds"), (10, "10 seconds"), (30, "30 seconds"), (60, "1 minute"), (300, "5 minutes")]

    /// Its own themes come with it, unless you had picked others.
    public mutating func use(_ new: Layout) {
        if darkTheme == layout.themes.dark { darkTheme = new.themes.dark }
        if lightTheme == layout.themes.light { lightTheme = new.themes.light }
        layout = new
    }

    /// What picking it would look like.
    public func preview(_ layout: Layout, isDark: Bool) -> Theme { var one = self; one.use(layout); return one.theme(systemIsDark: isDark) }

    public func theme(systemIsDark: Bool) -> Theme {
        let dark = appearance == .system ? systemIsDark : appearance == .dark
        return (Theme.named(dark ? darkTheme : lightTheme) ?? Theme.all[dark ? 0 : 3]).shown(in: layout)
    }
}

/// One JSON file. A file that can't be read is kept beside the new one, never overwritten.
final class Store<Value: Codable> {
    let name: String
    /// Whether there was one that made no sense.
    private(set) var isDamaged = false
    init(name: String) { self.name = name }
    private var file: URL { Folder.data.appendingPathComponent(name + ".json") }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        let aside = file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        isDamaged = true
        Log.add("The file with your \(name) couldn't be read. It's kept as \(aside.lastPathComponent)")
        return nil
    }

    func remove() { try? FileManager.default.removeItem(at: file) }

    func save(_ value: Value) throws {
        try Folder.prepare()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
