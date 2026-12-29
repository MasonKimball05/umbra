import Foundation

public struct Entry: Hashable, Identifiable, Sendable {
    public enum Kind: Sendable { case folder, file, link, other }
    public var name: String
    public var kind: Kind
    public var size: UInt64
    public var modified: Date?
    var permissions: UInt32?
    /// Its user and group.
    var owner: UInt64?
    /// How many names it has, where that's known.
    var links = 1
    public var id: String { name }
    public var isHidden: Bool { name.hasPrefix(".") }

    /// A name from another computer that could point outside its folder isn't used.
    static func isSafe(_ name: String) -> Bool { !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0") }
}

public enum Path {
    public static func join(_ folder: String, _ name: String) -> String { folder.hasSuffix("/") ? folder + name : folder + "/" + name }
    public static func parent(_ path: String) -> String { let up = (path as NSString).deletingLastPathComponent; return up.isEmpty ? "/" : up }
    public static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}

protocol FileReader { func next() throws -> Data?; func close() }
protocol FileWriter { func write(_ data: Data) throws; func close() throws }

/// A device's files. Everything here waits, so call it off the window's thread.
protocol FileSystem: AnyObject, Sendable {
    /// Two places on the same device have the same name here.
    var place: String { get }
    func home() throws -> String
    func list(_ folder: String) throws -> [Entry]
    /// Follows links. nil when nothing's there.
    func entry(_ path: String) throws -> Entry?
    func makeFolder(_ path: String) throws
    func rename(_ from: String, _ to: String, replacing: Bool) throws
    func remove(_ file: String) throws
    /// Where it really is, past any links.
    func real(_ path: String) throws -> String
    func setPermissions(_ path: String, _ permissions: UInt32) throws
    /// Writes over a file that's there, from its start.
    func overwriter(_ path: String) throws -> FileWriter
    func reader(_ path: String) throws -> FileReader
    func writer(_ path: String, permissions: UInt32?) throws -> FileWriter
}

extension Entry {
    init?(name: String, permissions: UInt32, size: UInt64, modified: Date?) {
        guard Entry.isSafe(name) else { return nil }
        let kind: Kind = switch permissions & 0o170000 { case 0o040000: .folder; case 0o100000: .file; case 0o120000: .link; default: .other }
        self.init(name: name, kind: kind, size: size, modified: modified, permissions: permissions & 0o777)
    }
}

final class LocalFiles: FileSystem {
    let place = "this computer"

    private func failure(_ path: String) -> Problem { Problem("\(Path.name(path)): \(String(cString: strerror(errno)))") }

    func home() -> String { Folder.home }

    private func look(_ path: String, name: String, following: Bool) -> Entry? {
        var info = stat()
        guard (following ? stat(path, &info) : lstat(path, &info)) == 0 else { return nil }
        #if os(macOS)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        var entry = Entry(name: name, permissions: UInt32(info.st_mode), size: UInt64(max(0, info.st_size)), modified: Date(timeIntervalSince1970: Double(time.tv_sec)))
        entry?.owner = UInt64(info.st_uid) << 32 | UInt64(info.st_gid)
        entry?.links = Int(info.st_nlink)
        return entry
    }

    func list(_ folder: String) throws -> [Entry] {
        guard let folderPointer = opendir(folder) else { throw failure(folder) }
        defer { closedir(folderPointer) }
        var found: [Entry] = []
        while let item = readdir(folderPointer) {
            let name = withUnsafePointer(to: &item.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            guard Entry.isSafe(name), var entry = look(Path.join(folder, name), name: name, following: false) else { continue }
            if entry.kind == .link, look(Path.join(folder, name), name: name, following: true)?.kind == .folder { entry.size = 0 }
            found.append(entry)
        }
        return found
    }

    func entry(_ path: String) throws -> Entry? { look(path, name: path == "/" ? "root" : Path.name(path), following: true) }
    func makeFolder(_ path: String) throws { if mkdir(path, 0o755) != 0 { throw failure(path) } }

    func rename(_ from: String, _ to: String, replacing: Bool) throws {
        if !replacing, try entry(to) != nil { throw Problem("There's already something called \(Path.name(to)).") }
        if Foundation.rename(from, to) != 0 { throw failure(to) }
    }

    func remove(_ file: String) throws { if unlink(file) != 0 { throw failure(file) } }

    func real(_ path: String) throws -> String {
        guard let found = realpath(path, nil) else { throw failure(path) }
        defer { free(found) }
        return String(cString: found)
    }
    func setPermissions(_ path: String, _ permissions: UInt32) throws { if chmod(path, mode_t(permissions)) != 0 { throw failure(path) } }
    func overwriter(_ path: String) throws -> FileWriter {
        let fd = open(path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        guard fd >= 0 else { throw failure(path) }
        return Handle(fd, path)
    }

    private final class Handle: FileReader, FileWriter {
        let fd: Int32, path: String
        init(_ fd: Int32, _ path: String) { self.fd = fd; self.path = path }
        func next() throws -> Data? {
            var buffer = [UInt8](repeating: 0, count: 1 << 18)
            let count = Foundation.read(fd, &buffer, buffer.count)
            guard count >= 0 else { throw Problem("\(Path.name(path)): \(String(cString: strerror(errno)))") }
            return count == 0 ? nil : Data(buffer[0..<count])
        }
        func write(_ data: Data) throws {
            try data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Foundation.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                    guard count > 0 else { throw Problem("\(Path.name(path)): \(String(cString: strerror(errno)))") }
                    sent += count
                }
            }
        }
        func close() { _ = Foundation.close(fd) }
    }

    func reader(_ path: String) throws -> FileReader {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw failure(path) }
        return Handle(fd, path)
    }

    func writer(_ path: String, permissions: UInt32?) throws -> FileWriter {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(permissions ?? 0o644) | 0o200)
        guard fd >= 0 else { throw failure(path) }
        return Handle(fd, path)
    }
}

final class RemoteFiles: FileSystem {
    let place: String
    private let sftp: SFTP

    init(_ argv: [String], place: String, explain: @escaping @Sendable (String) -> Error) throws {
        self.place = place
        sftp = try SFTP(argv, explain: explain)
    }

    convenience init(_ target: SSHTarget) throws {
        try self.init(SSH.files(target), place: target.label) { SSH.explain($0, target) }
    }

    var isOpen: Bool { sftp.isOpen }
    func stop() { sftp.stop() }

    private func doing<T>(_ path: String, _ work: () throws -> T) throws -> T {
        do { return try work() } catch let failure as SFTP.Failure {
            let words = [2: "it isn't there any more", 3: "you don't have permission", 8: "\(place) can't do that"][failure.code] ?? failure.message
            throw Problem("\(Path.name(path)): \(words)")
        }
    }

    func home() throws -> String { try real(".") }
    func real(_ path: String) throws -> String {
        try doing(path) {
            var reader = try sftp.call(.realPath, SFTP.text(path)).1
            _ = try reader.number()
            return try reader.text()
        }
    }
    func setPermissions(_ path: String, _ permissions: UInt32) throws { _ = try doing(path) { try sftp.call(.set, SFTP.text(path) + SFTP.number(4) + SFTP.number(permissions)) } }
    func overwriter(_ path: String) throws -> FileWriter {
        // Write, and empty it first. No attributes sent.
        try doing(path) { Writing(sftp, try sftp.handle(.open, SFTP.text(path) + SFTP.number(0x2 | 0x10) + SFTP.number(0))) }
    }

    func list(_ folder: String) throws -> [Entry] {
        try doing(folder) {
            let handle = try sftp.handle(.openFolder, SFTP.text(folder))
            defer { _ = try? sftp.call(.close, SFTP.bytes(handle)) }
            var found: [Entry] = []
            while true {
                do {
                    var reader = try sftp.call(.readFolder, SFTP.bytes(handle)).1
                    for _ in 0..<(try reader.number()) {
                        let name = try reader.text()
                        _ = try reader.bytes()
                        if let entry = Self.entry(name, try reader.attributes()) { found.append(entry) }
                    }
                } catch let end as SFTP.Failure where end.code == 1 { return found }
            }
        }
    }

    private static func entry(_ name: String, _ found: SFTP.Attributes) -> Entry? {
        var entry = Entry(name: name, permissions: found.permissions ?? 0o100644, size: found.size ?? 0, modified: found.modified.map { Date(timeIntervalSince1970: Double($0)) })
        entry?.owner = found.owner
        return entry
    }

    func entry(_ path: String) throws -> Entry? {
        do {
            var reader = try sftp.call(.stat, SFTP.text(path)).1
            return Self.entry(path == "/" ? "root" : Path.name(path), try reader.attributes())
        } catch let failure as SFTP.Failure where failure.code == 2 { return nil }
        catch let failure as SFTP.Failure { return try doing(path) { throw failure } }
    }

    func makeFolder(_ path: String) throws { _ = try doing(path) { try sftp.call(.makeFolder, SFTP.text(path) + SFTP.number(0)) } }

    func rename(_ from: String, _ to: String, replacing: Bool) throws {
        if !replacing, try entry(to) != nil { throw Problem("There's already something called \(Path.name(to)).") }
        try doing(to) { try sftp.rename(from, to, replacing: replacing) }
    }

    func remove(_ file: String) throws { _ = try doing(file) { try sftp.call(.remove, SFTP.text(file)) } }

    // Many small questions at once, since each one crosses the network and back.
    private static let piece: UInt32 = 32768
    private static let atOnce = 64

    private final class Reading: FileReader {
        let sftp: SFTP, handle: Data
        var asked: [(UInt64, SFTP.Ticket)] = []
        var offset: UInt64 = 0
        var isDone = false
        init(_ sftp: SFTP, _ handle: Data) { self.sftp = sftp; self.handle = handle }

        private func ask(_ at: UInt64, _ count: UInt32) throws -> SFTP.Ticket { try sftp.ask(.read, SFTP.bytes(handle) + SFTP.long(at) + SFTP.number(count)) }

        func next() throws -> Data? {
            while !isDone, asked.count < RemoteFiles.atOnce {
                asked.append((offset, try ask(offset, RemoteFiles.piece)))
                offset += UInt64(RemoteFiles.piece)
            }
            guard !asked.isEmpty else { return nil }
            var (at, ticket) = asked.removeFirst()
            var whole = Data()
            do {
                while whole.count < RemoteFiles.piece {
                    var reader = try sftp.answer(ticket).1
                    let part = try reader.bytes()
                    whole += part
                    at += UInt64(part.count)
                    // Servers may give less than was asked for.
                    if whole.count < RemoteFiles.piece { ticket = try ask(at, RemoteFiles.piece - UInt32(whole.count)) }
                }
            } catch let end as SFTP.Failure where end.code == 1 {
                isDone = true
                for (_, rest) in asked { _ = try? sftp.answer(rest) }
                asked = []
            }
            return whole.isEmpty ? nil : whole
        }

        func close() {
            for (_, rest) in asked { _ = try? sftp.answer(rest) }
            _ = try? sftp.call(.close, SFTP.bytes(handle))
        }
    }

    private final class Writing: FileWriter {
        let sftp: SFTP, handle: Data
        var asked: [SFTP.Ticket] = []
        var offset: UInt64 = 0
        init(_ sftp: SFTP, _ handle: Data) { self.sftp = sftp; self.handle = handle }

        func write(_ data: Data) throws {
            var rest = data[...]
            while !rest.isEmpty {
                let part = rest.prefix(Int(RemoteFiles.piece))
                rest = rest.dropFirst(part.count)
                if asked.count >= RemoteFiles.atOnce { _ = try sftp.answer(asked.removeFirst()) }
                asked.append(try sftp.ask(.write, SFTP.bytes(handle) + SFTP.long(offset) + SFTP.bytes(Data(part))))
                offset += UInt64(part.count)
            }
        }

        func close() throws {
            var problem: Error?
            for ticket in asked { do { _ = try sftp.answer(ticket) } catch { problem = problem ?? error } }
            asked = []
            do { try sftp.call(.close, SFTP.bytes(handle)) } catch { problem = problem ?? error }
            if let problem { throw problem }
        }
    }

    func reader(_ path: String) throws -> FileReader {
        try doing(path) { Reading(sftp, try sftp.handle(.open, SFTP.text(path) + SFTP.number(1) + SFTP.number(0))) }
    }

    func writer(_ path: String, permissions: UInt32?) throws -> FileWriter {
        // Write, create, and only if it's new. Permissions are the only attribute sent.
        try doing(path) { Writing(sftp, try sftp.handle(.open, SFTP.text(path) + SFTP.number(0x2 | 0x8 | 0x20) + SFTP.number(4) + SFTP.number((permissions ?? 0o644) | 0o200))) }
    }
}
