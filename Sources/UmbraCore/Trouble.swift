import CPty
import Foundation

/// What went wrong, kept on this computer in `logs`. Nothing is sent, and nothing from your terminals is written.
public enum Log {
    static let most = 500_000
    static var folder: URL { Folder.data.appendingPathComponent("logs") }
    private static let lock = NSLock()

    /// Off in tests and in `umbra-mcp`.
    nonisolated(unsafe) static var isOn = false

    public static func add(_ what: String, _ error: Error? = nil) {
        guard isOn else { return }
        lock.withLock {
            let file = folder.appendingPathComponent("errors.log"), files = FileManager.default
            guard (try? prepare()) != nil else { return }
            if let size = try? files.attributesOfItem(atPath: file.path)[.size] as? Int, size > most {
                let old = folder.appendingPathComponent("errors.old.log")
                try? files.removeItem(at: old)
                try? files.moveItem(at: file, to: old)
            }
            if !files.fileExists(atPath: file.path) { files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            let line = Safety.line(error.map { "\(what): \($0.localizedDescription)" } ?? what, most: 1000)
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("\(Date().formatted(.iso8601)) \(line)\n".utf8))
        }
    }

    /// The folder, for you to look in.
    public static func prepare() throws { try Folder.prepare(); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    public static var path: String { try? prepare(); return folder.path }
}

/// Umbra's own crashes. Being told to quit, by you, the system or a restart, isn't one.
public enum Crash {
    /// Whether the last Umbra crashed.
    public private(set) nonisolated(unsafe) static var isRecent = false
    private static let kept = 5

    /// Once, as the app starts.
    public static func begin() {
        Log.isOn = true
        guard (try? Log.prepare()) != nil else { return }
        isRecent = putBy()
        let file = open(now.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        if file >= 0 { ccrash_watch(file, "Umbra \(Umbra.version), \(Feedback.system)") }
    }

    private static var now: URL { Log.folder.appendingPathComponent("crash.log") }

    /// Keeps what the last crash wrote, if there was one.
    static func putBy() -> Bool {
        let files = FileManager.default, about = try? files.attributesOfItem(atPath: now.path)
        guard let size = about?[.size] as? Int, size > 0 else { return false }
        let stamp = Folder.stamp((about?[.modificationDate] as? Date) ?? Date())
        try? files.moveItem(at: now, to: Log.folder.appendingPathComponent("crash \(stamp).log"))
        for old in all().dropLast(kept) { try? files.removeItem(at: old) }
        return true
    }

    /// Oldest first.
    static func all() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: Log.folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("crash ") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// A report for Umbra's maker. You see all of it, and only you can send it.
public enum Feedback {
    static let issues = "https://github.com/MasonKimball05/umbra/issues/new"
    /// GitHub and browsers take addresses up to about 8,000 letters.
    static let longest = 7500

    /// This computer's own name. Foundation's asks the network, which can take half a minute.
    static var computer: String {
        var name = [CChar](repeating: 0, count: 256)
        guard gethostname(&name, 255) == 0 else { return "" }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).split(separator: ".").first.map(String.init) ?? ""
    }

    static var system: String {
        #if arch(arm64)
        let chip = "arm64"
        #else
        let chip = "amd64"
        #endif
        #if os(macOS)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(chip))"
        #else
        let about = (try? String(contentsOfFile: "/etc/os-release", encoding: .utf8)) ?? ""
        let name = about.split(separator: "\n").first { $0.hasPrefix("PRETTY_NAME=") }.map { $0.dropFirst(12).filter { $0 != "\"" } } ?? "Linux"
        let shown = ProcessInfo.processInfo.environment["XDG_SESSION_TYPE"].map { ", " + $0 } ?? ""
        return "\(name) (\(chip)\(shown))"
        #endif
    }

    /// The versions, then what the logs have from the last two weeks.
    static func details(hiding names: [String], now: Date = Date()) -> String {
        func recent(_ file: URL) -> String? {
            guard let date = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, now.timeIntervalSince(date) < 14 * 86400,
                  let text = try? String(contentsOf: file, encoding: .utf8), !text.isEmpty else { return nil }
            return text
        }
        var parts = ["Umbra \(Umbra.version)\n\(system)"]
        if let crash = Crash.all().last, let text = recent(crash) { parts.append("Last crash (\(crash.deletingPathExtension().lastPathComponent.dropFirst(6))):\n" + text.split(separator: "\n").prefix(45).joined(separator: "\n")) }
        if let errors = recent(Log.folder.appendingPathComponent("errors.log")) { parts.append("Recent errors:\n" + errors.split(separator: "\n").suffix(30).joined(separator: "\n")) }
        return clean(parts.joined(separator: "\n\n"), hiding: names)
    }

    /// Without what's yours: your account's name, other computers, addresses and secrets. Umbra's own versions look like addresses, but stay.
    static func clean(_ text: String, hiding names: [String], home: String = Folder.home) -> String {
        var text = Safety.hideSecrets(text).replacingOccurrences(of: home, with: "~")
        for (pattern, new) in [(#"(https?://[^\s?#"'<>]+)[?#][^\s"'<>]*"#, "$1?…"), (#"[\w.+-]+@[\w-]+(\.[\w-]+)+"#, "[email]"), (#"(?<![\d.]|Umbra |umbra_|/v)\d{1,3}(\.\d{1,3}){3}(?![\d.])"#, "[address]"), (#"(?i)(?<![\w:])(([0-9a-f]{1,4}:){7}[0-9a-f]{1,4}|[0-9a-f]{1,4}(:[0-9a-f]{1,4})*::([0-9a-f]{1,4}(:[0-9a-f]{1,4})*)?)(?![\w:])"#, "[address]")] {
            text = text.replacingOccurrences(of: pattern, with: new, options: .regularExpression)
        }
        // After the addresses, which have names in them.
        let me = (home as NSString).lastPathComponent
        for (name, instead) in names.map({ ($0, "[computer]") }) + [(me, "[you]")] where name.count > 2 && name != "root" {
            text = text.replacingOccurrences(of: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}])"#, with: instead, options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    public static func title(_ said: String, crashed: Bool) -> String {
        let first = said.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map { String($0.prefix(80)) }
        return (crashed ? "Crash: " : "Feedback: ") + (first ?? "Umbra \(Umbra.version)")
    }

    /// What you wrote, then the details just as they were shown.
    public static func report(_ said: String, _ details: String?) -> String {
        let said = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return (said.isEmpty ? "(nothing written)" : said) + (details.map { "\n\n---\n```\n\($0.replacingOccurrences(of: "```", with: "'''"))\n```" } ?? "")
    }

    /// A new issue on GitHub with it filled in, cut to what an address can hold. You send it there.
    public static func issue(_ title: String, _ body: String) -> String {
        func address(_ body: String) -> String {
            let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            return issues + "?title=\(title.addingPercentEncoding(withAllowedCharacters: plain) ?? "")&body=\(body.addingPercentEncoding(withAllowedCharacters: plain) ?? "")"
        }
        var short = body, isCut = false
        while address(short + end).count > longest, short.count > 100 { short = String(short.prefix(short.count * 9 / 10)); isCut = true }
        return address(isCut ? short + end : body)
    }
    private static let end = "\n…\n```\n(Cut short. “Copy Report” in Umbra has all of it.)"
}
