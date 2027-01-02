import Foundation

/// Names from your SSH settings. Only names, host names and users are looked at, never keys.
public struct SSHConfig: Sendable, Equatable {
    public struct Host: Sendable, Equatable {
        public var alias: String
        public var address: String
    }
    public var hosts: [Host] = []

    public init(_ text: String) {
        var current: [Int] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.replacingOccurrences(of: "=", with: " ").split(whereSeparator: \.isWhitespace).map { $0.replacingOccurrences(of: "\"", with: "") }
            guard words.count > 1, !words[0].hasPrefix("#") else { continue }
            switch words[0].lowercased() {
            case "host":
                current = []
                for alias in words.dropFirst() where SSH.isAddress(alias) {
                    current.append(hosts.count)
                    hosts.append(Host(alias: alias, address: alias))
                }
            case "match": current = []
            case "hostname": for index in current where hosts[index].address == hosts[index].alias { hosts[index].address = words[1] }
            default: break
            }
        }
    }

    public static func load() -> SSHConfig { SSHConfig((try? String(contentsOfFile: ProcessInfo.processInfo.environment["UMBRA_SSH_CONFIG"] ?? Folder.home + "/.ssh/config", encoding: .utf8)) ?? "") }

    /// Your own name for a device, since it brings your user name and key with it.
    public func alias(for addresses: [String]) -> String? {
        let wanted = Set(addresses.map { $0.lowercased() })
        return (hosts.first { wanted.contains($0.alias.lowercased()) } ?? hosts.first { wanted.contains($0.address.lowercased()) })?.alias
    }
}

/// Somewhere to sign in to.
public struct SSHTarget: Codable, Hashable, Sendable {
    public var address: String
    public var user = ""
    public var port: Int?
    public init(address: String, user: String = "", port: Int? = nil) { self.address = address; self.user = user; self.port = port }
    public init(_ host: SavedHost) { self.init(address: host.address, user: host.user, port: host.port) }
    public var label: String { (user.isEmpty ? "" : user + "@") + address + (port.map { ":\($0)" } ?? "") }
}

public enum SSH {
    static let program = "/usr/bin/ssh"
    /// Another settings file, for trying Umbra without touching your own.
    static let start = [program] + (ProcessInfo.processInfo.environment["UMBRA_SSH_CONFIG"].map { ["-F", $0] } ?? [])

    /// Letters, digits, dots, dashes and colons, not starting with a dash, so it can't be taken as an option or a pattern.
    public static func isAddress(_ text: String) -> Bool { text.range(of: #"^[A-Za-z0-9_\[:][A-Za-z0-9._:%\]-]*$"#, options: .regularExpression) != nil }
    public static func isUser(_ text: String) -> Bool { text.range(of: #"^[A-Za-z0-9_][A-Za-z0-9._\\@-]*$"#, options: .regularExpression) != nil }

    static func check(_ target: SSHTarget) throws {
        guard isAddress(target.address) else { throw Problem("“\(target.address)” isn't a host name or address.") }
        guard target.user.isEmpty || isUser(target.user) else { throw Problem("“\(target.user)” isn't a user name.") }
        guard target.port.map({ 1...65535 ~= $0 }) ?? true else { throw Problem("A port is a number from 1 to 65535.") }
    }

    private static func options(_ target: SSHTarget) -> [String] {
        (target.user.isEmpty ? [] : ["-l", target.user]) + (target.port.map { ["-p", String($0)] } ?? [])
    }

    public static func shell(_ target: SSHTarget, command: String = "") throws -> [String] {
        try check(target)
        let alive = ["-o", "ServerAliveInterval=30", "-o", "ServerAliveCountMax=4"]
        return start + alive + options(target) + (command.isEmpty ? ["--", target.address] : ["-t", "--", target.address, command])
    }

    /// One that goes on without the connection. It notices sooner when that's gone.
    static func lasting(_ target: SSHTarget, _ name: String) throws -> [String] {
        try check(target)
        guard Lasting.isName(name) else { throw Problem("That isn't a terminal Umbra can go back to.") }
        return start + ["-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2"] + options(target) + ["-t", "--", target.address, Lasting.command(name)]
    }
    static func ending(_ target: SSHTarget, _ name: String) throws -> [String] {
        try check(target)
        guard Lasting.isName(name) else { throw Problem("That isn't one of Umbra's terminals.") }
        return start + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"] + options(target) + ["--", target.address, Lasting.ending(name)]
    }

    /// No questions: there's nowhere to type an answer, so it needs a key.
    public static func files(_ target: SSHTarget) throws -> [String] {
        try check(target)
        return start + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2"] + options(target) + ["-s", "--", target.address, "sftp"]
    }

    private static let quiet = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2", "-o", "RemoteCommand=none"]

    /// A command without a terminal, run by your own shell there with what it sets up when you sign in.
    static func doing(_ target: SSHTarget, _ command: String) throws -> [String] {
        try check(target)
        return start + quiet + options(target) + ["--", target.address, "exec sh -c 'exec \"${SHELL:-/bin/sh}\" -lc \"$1\"' sh " + quoted(command)]
    }

    /// One of Umbra's own, in a plain shell, whichever you use there.
    static func asking(_ target: SSHTarget, _ script: String) throws -> [String] {
        try check(target)
        return start + quiet + options(target) + ["--", target.address, "exec /bin/sh -c " + quoted(script)]
    }

    /// Only a port: from one on this computer that only this computer can reach, to one there.
    /// Its own connection, so it's over when this ends.
    static func forward(_ target: SSHTarget, from local: Int, to host: String, _ port: Int) throws -> [String] {
        try check(target)
        guard 1...65535 ~= local, 1...65535 ~= port else { throw Problem("A port is a number from 1 to 65535.") }
        guard isAddress(host) else { throw Problem("“\(host)” isn't an address.") }
        let there = host.contains(":") ? "[\(host)]" : host
        return start + ["-N"] + quiet + ["-o", "ExitOnForwardFailure=yes", "-o", "ControlMaster=no", "-o", "ControlPath=none"] + options(target) + ["-L", "127.0.0.1:\(local):\(there):\(port)", "--", target.address]
    }
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    /// What ssh said, as something to do.
    static func explain(_ words: String, _ target: SSHTarget) -> Problem {
        let last = words.split(whereSeparator: \.isNewline).map(String.init).last { !$0.hasPrefix("**") } ?? ""
        let name = target.label
        if words.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") { return Problem("\(name) isn't the computer it was last time. Check why before connecting: its key changed.") }
        if words.contains("Host key verification failed") { return Problem("You haven't connected to \(name) before. Open a terminal to it first and check its key, then try again.") }
        if words.contains("Permission denied") { return Problem("\(name) didn't accept your SSH key. Umbra needs a key for this; passwords only work in a terminal.") }
        if words.contains("timed out") || words.contains("No route") || words.contains("is down") { return Problem("\(name) didn't answer. It may be off or offline.") }
        if words.contains("refused") { return Problem("\(name) is on but isn't accepting SSH.") }
        if words.contains("subsystem request failed") { return Problem("\(name) doesn't offer file access over SSH.") }
        return Problem(last.isEmpty ? "The connection to \(name) closed." : last)
    }
}

/// Your other devices, through the `tailscale` command and its own sign-in.
public struct Device: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Its short name on your tailnet.
    public var host: String
    public var address: String
    public var system: String
    public var isOnline: Bool
    public var isMe: Bool

    public var takesSSH: Bool { ["macOS", "linux", "windows"].contains(system) }
    public var kind: String { ["macOS": "Mac", "iOS": "iPhone or iPad", "android": "Android", "windows": "Windows", "linux": "Linux", "tvOS": "Apple TV"][system] ?? system }

    public func target(_ config: SSHConfig) -> SSHTarget { SSHTarget(address: config.alias(for: [host, address]) ?? host) }
}

public enum Tailnet {
    private struct Status: Decodable {
        struct Node: Decodable {
            var ID: String?
            var HostName: String?
            var DNSName: String?
            var OS: String?
            var UserID: Int?
            var TailscaleIPs: [String]?
            var Online: Bool?
            var ShareeNode: Bool?
        }
        var BackendState: String?
        var `Self`: Node?
        var Peer: [String: Node]?
    }

    static let programs = ["/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/usr/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]
    static var program: String? { programs.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// From `tailscale status --json`: this one first, then those that are on. nil when Tailscale is off.
    static func devices(_ data: Data) -> [Device]? {
        guard let status = try? JSONDecoder().decode(Status.self, from: data), status.BackendState == "Running", let me = status.`Self` else { return nil }
        // Computers other people have shared with you aren't yours to send things to.
        let others = (status.Peer ?? [:]).values.filter { $0.UserID == me.UserID && $0.ShareeNode != true }.compactMap { device($0, isMe: false) }
        return [device(me, isMe: true)].compactMap { $0 } + others.sorted { ($0.isOnline ? 0 : 1, $0.name.lowercased()) < ($1.isOnline ? 0 : 1, $1.name.lowercased()) }
    }

    private static func device(_ node: Status.Node, isMe: Bool) -> Device? {
        let host = (node.DNSName ?? "").split(separator: ".").first.map(String.init) ?? ""
        guard SSH.isAddress(host), let address = node.TailscaleIPs?.first, SSH.isAddress(address) else { return nil }
        // An iPhone calls itself localhost; its name on the tailnet says more.
        let name = node.HostName.flatMap { $0.isEmpty || $0 == "localhost" ? nil : $0 } ?? host
        return Device(id: node.ID ?? host, name: name, host: host, address: address, system: node.OS ?? "", isOnline: node.Online == true || isMe, isMe: isMe)
    }

    /// Off the window's thread.
    public static func load() -> [Device]? {
        guard let program, let result = try? Command.run([program, "status", "--json"], seconds: 8), result.code == 0 else { return nil }
        return devices(result.output)
    }

    /// For devices with no SSH, such as an iPhone: they arrive in its Files app.
    public static func send(_ paths: [String], to device: Device) throws {
        guard let program else { throw Problem("Tailscale isn't installed.") }
        guard !paths.isEmpty, paths.allSatisfy({ $0.hasPrefix("/") }) else { throw Problem("Choose files to send.") }
        let result = try Command.run([program, "file", "cp"] + paths + [device.host + ":"], seconds: 3600)
        guard result.code == 0 else { throw Problem(result.problem.isEmpty ? "Tailscale couldn't send that." : result.problem) }
    }
}

enum Command {
    struct Result { var code: Int32; var output: Data; var problem: String }

    /// Runs a program without a shell and collects what it prints.
    static func run(_ argv: [String], seconds: Double) throws -> Result {
        let (out, err) = (Launch.pipe(), Launch.pipe()), child = Child(argv, output: out, errors: err)
        try child.run()
        let late = DispatchWorkItem { child.end() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: late)
        defer { late.cancel() }
        let words = Collected()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { words.data = err.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        let output = out.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        return Result(code: child.wait(), output: output, problem: String(decoding: words.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private final class Collected: @unchecked Sendable { var data = Data() }
}
