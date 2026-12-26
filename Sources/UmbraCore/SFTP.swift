import Foundation

/// The SFTP protocol (version 3) over a program's input and output, normally `ssh -s host sftp`. ssh does the signing in.
final class SFTP: @unchecked Sendable {
    enum Kind: UInt8 {
        case hello = 1, version, open, close, read, write, look, openFolder = 11, readFolder, remove, makeFolder, removeFolder, realPath, stat, rename
        case status = 101, handle, data, names, attributes
        case extended = 200
    }

    struct Attributes { var size: UInt64?; var permissions: UInt32?; var modified: UInt32? }
    struct Failure: Error { var code: UInt32; var message: String }

    /// One question's answer, which may come after others.
    final class Ticket: @unchecked Sendable {
        fileprivate let ready = DispatchSemaphore(value: 0)
        fileprivate var answer: Result<(Kind, Reader), Error>?
    }

    struct Reader {
        private var data: Data
        init(_ data: Data) { self.data = data }
        var isEmpty: Bool { data.isEmpty }
        mutating func byte() throws -> UInt8 {
            guard let first = data.first else { throw Problem("The other computer sent something unreadable.") }
            data = data.dropFirst()
            return first
        }
        mutating func number() throws -> UInt32 { try (0..<4).reduce(UInt32(0)) { sum, _ in try sum << 8 | UInt32(byte()) } }
        mutating func long() throws -> UInt64 { try UInt64(number()) << 32 | UInt64(number()) }
        mutating func bytes() throws -> Data {
            let count = Int(try number())
            guard count <= data.count else { throw Problem("The other computer sent something unreadable.") }
            defer { data = data.dropFirst(count) }
            return Data(data.prefix(count))
        }
        mutating func text() throws -> String { String(decoding: try bytes(), as: UTF8.self) }
        mutating func attributes() throws -> Attributes {
            let flags = try number()
            var found = Attributes()
            if flags & 1 != 0 { found.size = try long() }
            if flags & 2 != 0 { _ = try long() }
            if flags & 4 != 0 { found.permissions = try number() }
            if flags & 8 != 0 { _ = try number(); found.modified = try number() }
            if flags & 0x8000_0000 != 0 { for _ in 0..<(try number()) { _ = try bytes(); _ = try bytes() } }
            return found
        }
    }

    private let process = Process()
    private let input = Launch.pipe(), output = Launch.pipe(), errors = Launch.pipe()
    private let lock = NSLock()
    private let sending = NSLock()
    private var tickets: [UInt32: Ticket] = [:]
    private var next: UInt32 = 1
    private var closed: Error?
    private var said = Data()
    private var extensions: Set<String> = []
    private let explain: @Sendable (String) -> Error

    init(_ argv: [String], explain: @escaping @Sendable (String) -> Error = { Problem($0.isEmpty ? "The connection closed." : $0) }) throws {
        self.explain = explain
        process.executableURL = URL(fileURLWithPath: argv[0])
        process.arguments = Array(argv.dropFirst())
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try Launch.alone { try process.run() }
        let heard = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            while let part = Self.read(errors.fileHandleForReading.fileDescriptor, upTo: 4096), !part.isEmpty { lock.withLock { said = (said + part).suffix(8192) } }
            heard.signal()
        }
        do {
            try write(Data([Kind.hello.rawValue]) + Self.number(3))
            guard let first = readPacket(), first.first == Kind.version.rawValue else { throw Problem("") }
            var reader = Reader(first.dropFirst())
            _ = try reader.number()
            while !reader.isEmpty { extensions.insert(try reader.text()); _ = try reader.bytes() }
        } catch {
            process.terminate()
            _ = heard.wait(timeout: .now() + 1)
            throw explain(lock.withLock { String(decoding: said, as: UTF8.self) })
        }
        Thread.detachNewThread { [self] in
            while let packet = readPacket() {
                var reader = Reader(packet)
                guard let code = try? reader.byte(), let kind = Kind(rawValue: code), let id = try? reader.number() else { break }
                let ticket = lock.withLock { tickets.removeValue(forKey: id) }
                if kind == .status, let code = try? reader.number(), code != 0 {
                    ticket?.answer = .failure(Failure(code: code, message: (try? reader.text()) ?? ""))
                } else {
                    ticket?.answer = .success((kind, reader))
                }
                ticket?.ready.signal()
            }
            process.terminate()
            _ = heard.wait(timeout: .now() + 1)
            let waiting = lock.withLock {
                closed = closed ?? explain(String(decoding: said, as: UTF8.self))
                defer { tickets = [:] }
                return Array(tickets.values)
            }
            for ticket in waiting { ticket.answer = .failure(closed!); ticket.ready.signal() }
        }
    }

    deinit { stop() }

    func stop() {
        lock.withLock { closed = closed ?? Problem("The connection was closed.") }
        if process.isRunning { process.terminate() }
    }

    var isOpen: Bool { lock.withLock { closed == nil } }

    // MARK: Packets

    static func number(_ value: UInt32) -> Data { Data([UInt8(value >> 24), UInt8(value >> 16 & 255), UInt8(value >> 8 & 255), UInt8(value & 255)]) }
    static func long(_ value: UInt64) -> Data { number(UInt32(value >> 32)) + number(UInt32(value & 0xffff_ffff)) }
    static func bytes(_ value: Data) -> Data { number(UInt32(value.count)) + value }
    static func text(_ value: String) -> Data { bytes(Data(value.utf8)) }

    private static func read(_ fd: Int32, upTo count: Int) -> Data? {
        var buffer = [UInt8](repeating: 0, count: count)
        while true {
            let got = Foundation.read(fd, &buffer, count)
            if got < 0 && errno == EINTR { continue }
            return got < 0 ? nil : Data(buffer[0..<got])
        }
    }

    private func readExactly(_ count: Int) -> Data? {
        var data = Data(capacity: count)
        while data.count < count {
            guard let part = Self.read(output.fileHandleForReading.fileDescriptor, upTo: count - data.count), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }

    private func readPacket() -> Data? {
        guard let head = readExactly(4) else { return nil }
        let count = head.reduce(0) { $0 << 8 | Int($1) }
        // Anything longer isn't SFTP, such as a greeting printed by a shell's startup file.
        guard 1...(1 << 20) ~= count else { return nil }
        return readExactly(count)
    }

    private func write(_ body: Data) throws {
        let packet = Self.bytes(body)
        try sending.withLock {
            try packet.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Foundation.write(input.fileHandleForWriting.fileDescriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw lock.withLock { closed } ?? Problem("The connection closed.") }
                    sent += count
                }
            }
        }
    }

    func ask(_ kind: Kind, _ body: Data) throws -> Ticket {
        let ticket = Ticket()
        let id = try lock.withLock {
            if let closed { throw closed }
            next &+= 1
            tickets[next] = ticket
            return next
        }
        try write(Data([kind.rawValue]) + Self.number(id) + body)
        return ticket
    }

    func answer(_ ticket: Ticket) throws -> (Kind, Reader) {
        ticket.ready.wait()
        return try ticket.answer!.get()
    }

    @discardableResult func call(_ kind: Kind, _ body: Data) throws -> (Kind, Reader) { try answer(ask(kind, body)) }

    func handle(_ kind: Kind, _ body: Data) throws -> Data {
        var reader = try call(kind, body).1
        return try reader.bytes()
    }

    /// Replaces what's there in one step where the server can.
    func rename(_ from: String, _ to: String, replacing: Bool) throws {
        let paths = Self.text(from) + Self.text(to)
        if replacing, extensions.contains("posix-rename@openssh.com") { try call(.extended, Self.text("posix-rename@openssh.com") + paths) } else {
            if replacing { _ = try? call(.remove, Self.text(to)) }
            try call(.rename, paths)
        }
    }
}
