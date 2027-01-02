import Foundation

extension Folder {
    /// For a file's name. In order of time when sorted.
    static func stamp(_ date: Date = Date()) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return format.string(from: date)
    }
}

/// What's in each version, from CHANGELOG.md, which comes with the app.
public struct News: Equatable, Sendable, Identifiable {
    public let version: String, changes: [String]
    public var id: String { version }

    static func read(_ text: String) -> [News] {
        var all: [News] = []
        for part in text.components(separatedBy: "\n## ").dropFirst() {
            let version = part.prefix { $0 != "\n" }.trimmingCharacters(in: .whitespaces)
            all.append(News(version: version, changes: Updates.changes(String(part.dropFirst(version.count)))))
        }
        return all.filter { !$0.changes.isEmpty }
    }

    private static let all: [News] = {
        #if os(macOS)
        let file = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        #else
        // Beside the program, wherever that is: /usr/bin and /usr/share.
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? Updates.program
        let file: URL? = URL(fileURLWithPath: me).deletingLastPathComponent().appendingPathComponent("../share/umbra/CHANGELOG.md").standardizedFileURL
        #endif
        return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(read) ?? []
    }()

    /// Every version, newest first.
    public static var everything: [News] { all }
    static func since(_ old: String, _ all: [News]) -> [News] { all.filter { Updates.isNewer($0.version, than: old) } }
}

/// Which versions have run here. Before a new one first touches your settings, a copy of them is put by.
struct Versions: Codable, Equatable {
    var last = ""
    /// A new Umbra's setup screens are still to come.
    var wantsSetup: Bool?

    /// Umbra 0.4.0 and older didn't note theirs.
    static let unknown = "0.4.0"
    private static var store: Store<Versions> { Store(name: "versions") }

    /// Before anything's read. The version this one takes over from, if it's another and there was one.
    static func arrive(_ now: String = Umbra.version) -> String? {
        let known = store.load()
        guard known?.last != now else { return nil }
        let isUsed = Backup.names.contains { FileManager.default.fileExists(atPath: Folder.data.appendingPathComponent($0 + ".json").path) }
        if isUsed { do { try Backup.putBy("before \(now)") } catch { Log.add("Umbra couldn't keep a copy of your settings", error) } }
        let isNew = known == nil && !isUsed
        do { try store.save(Versions(last: now, wantsSetup: isNew || known?.wantsSetup == true ? true : nil)) } catch { Log.add("Umbra couldn't note its version", error) }
        return known?.last ?? (isUsed ? unknown : nil)
    }

    static var wantsSetup: Bool { store.load()?.wantsSetup == true }
    static func finishSetup() {
        guard var now = store.load(), now.wantsSetup != nil else { return }
        now.wantsSetup = nil
        do { try store.save(now) } catch { Log.add("Umbra couldn't note that setup is done", error) }
    }
}

/// Your settings, hosts, snippets, workspaces and saved web apps in one file. No passwords or keys: Umbra has none.
public struct Backup: Codable, Equatable, Sendable {
    static let kind = "umbra-backup"
    static let names = ["settings", "hosts", "snippets", "workspaces", "saved-web-apps"]
    static let kept = 5
    static var folder: URL { Folder.data.appendingPathComponent("backups") }

    var format = Backup.kind
    public var version = Umbra.version, made = Date()
    public var settings: Preferences?, hosts: [SavedHost]?, snippets: [Snippet]?, workspaces: [TabSet]?, webApps: [SavedWebApp]?

    /// From the files, without changing any. One that's damaged is left out.
    static func now() -> Backup {
        func read<T: Decodable>(_ name: String) -> T? { (try? Data(contentsOf: Folder.data.appendingPathComponent(name + ".json"))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        return Backup(settings: read("settings"), hosts: read("hosts"), snippets: read("snippets"), workspaces: read("workspaces"), webApps: read("saved-web-apps"))
    }

    func write(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func read(_ file: URL) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size < 20_000_000,
              let found = try? decoder.decode(Backup.self, from: Data(contentsOf: file)), found.format == kind else { throw Problem("That file isn't an Umbra backup.") }
        for host in found.hosts ?? [] { try SSH.check(SSHTarget(host)) }
        for target in (found.workspaces ?? []).flatMap(\.targets) { try SSH.check(target) }
        for one in found.webApps ?? [] { try one.check() }
        return found
    }

    /// A copy among Umbra's own. The last few are kept.
    static func putBy(_ why: String) throws {
        try Folder.prepare()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try now().write(to: folder.appendingPathComponent("\(Folder.stamp()) \(why).json"))
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in all.dropLast(kept) { try? FileManager.default.removeItem(at: old) }
    }

    /// "3 hosts, 12 snippets and 1 workspace"
    var words: String {
        func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
        // An older Umbra's has no workspaces or web apps in it.
        let all = [count(hosts?.count ?? 0, "host"), count(snippets?.count ?? 0, "snippet"), workspaces.map { count($0.count, "workspace") }, webApps.map { count($0.count, "saved web app") }].compactMap(\.self)
        return all.dropLast().joined(separator: ", ") + " and " + all.last!
    }
}
