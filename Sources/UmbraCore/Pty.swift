import CPty
import Foundation

/// Starting programs, one at a time. A terminal's far end is open here for a moment while its program starts, and another program started just then would keep it, so the terminal would never end.
enum Launch {
    private static let lock = NSLock()
    /// Writing to something that has closed is an error to handle, not the end of Umbra.
    private static let pipesMayBreak: Void = { _ = signal(SIGPIPE, SIG_IGN) }()
    static func letPipesBreak() { pipesMayBreak }
    /// A pipe no other program can hold on to. Its reader learns it's over only when every writer has let go.
    static func pipe() -> Pipe {
        alone {
            let pipe = Pipe()
            for end in [pipe.fileHandleForReading, pipe.fileHandleForWriting] { _ = fcntl(end.fileDescriptor, F_SETFD, FD_CLOEXEC) }
            return pipe
        }
    }
    /// The one wanted, if nothing has it, or another. Taken for a moment to find out, so a program started just then would hold on to it.
    static func freePort(_ wanted: Int) -> Int { alone { Int(cnet_free_port(Int32(wanted))) } }
    static func alone<T>(_ start: () throws -> T) rethrows -> T { letPipesBreak(); return try lock.withLock(start) }
}

/// A program in a pseudo-terminal. Umbra holds the terminal's end, so the window and an AI see the same bytes.
public final class Pty: @unchecked Sendable {
    /// Output waiting for a busy window. Past this the program is made to wait, as in any terminal.
    static let most = 1 << 17

    public let pid: pid_t
    private let master: Int32
    private let writing = DispatchQueue(label: "umbra.pty.write")
    private let state = NSCondition()
    private var pending = Data()
    private var isScheduled = false
    private var isOpen = true

    public init(_ argv: [String], environment: [String: String], folder: String? = nil, columns: Int, rows: Int) throws {
        var arguments = argv.map { strdup($0) } + [nil]
        var variables = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + variables).forEach { free($0) } }
        var fd: Int32 = -1
        pid = Launch.alone { cpty_spawn(&fd, &arguments, &variables, folder, Int32(clamping: columns), Int32(clamping: rows)) }
        guard pid > 0 else { throw Problem("Couldn't start \(argv.first ?? "the shell"): \(String(cString: strerror(errno)))") }
        master = fd
    }

    /// Both are called on the window's thread. Output comes before the exit code.
    public func start(output: @escaping @MainActor @Sendable (Data) -> Void, exit: @escaping @MainActor @Sendable (Int32) -> Void) {
        Thread.detachNewThread { [self] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = read(master, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                state.lock()
                while pending.count > Self.most { state.wait() }
                pending.append(contentsOf: buffer[0..<count])
                let schedule = !isScheduled
                isScheduled = true
                state.unlock()
                if schedule { Main.run { output(self.take()) } }
            }
            let code = cpty_reap(pid, 1)
            state.lock()
            isOpen = false
            state.unlock()
            writing.async { [self] in close(master) }
            Main.run { exit(code) }
        }
    }

    private func take() -> Data {
        state.lock()
        defer { state.signal(); state.unlock() }
        isScheduled = false
        let data = pending
        pending = Data()
        return data
    }

    private func whileOpen<T>(_ other: T, _ work: () -> T) -> T {
        state.lock()
        defer { state.unlock() }
        return isOpen ? work() : other
    }

    public func send(_ data: Data) {
        writing.async { [self] in
            guard whileOpen(false, { true }) else { return }
            data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = write(master, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return }
                    sent += count
                }
            }
        }
    }

    public func resize(columns: Int, rows: Int) { whileOpen(()) { _ = cpty_resize(master, Int32(clamping: columns), Int32(clamping: rows)) } }

    /// Whether the program started here is waiting itself, rather than one it started. nil when it can't be told.
    public var isAtPrompt: Bool? {
        let answer = whileOpen(-1) { cpty_at_prompt(master, pid) }
        return answer < 0 ? nil : answer == 1
    }

    public var hidesTyping: Bool { whileOpen(false) { cpty_hides_typing(master) == 1 } }

    public var folder: String? {
        var path = [CChar](repeating: 0, count: 4096)
        return whileOpen(false) { cpty_folder(pid, &path, Int32(path.count)) == 0 } ? String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : nil
    }

    /// What closing a terminal's window does.
    public func hangUp() { whileOpen(()) { kill(pid, SIGHUP); kill(-pid, SIGHUP) } }
}
