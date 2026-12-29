import CPty
import Foundation

/// A program without a terminal. In place of Foundation's Process: on Linux that learns a program has ended from a file
/// the program holds open, which ssh closes as it starts. While one ssh ran, no other program was ever seen to end.
final class Child: @unchecked Sendable {
    private let argv: [String], environment: [String: String], folder: String?
    private let input: Pipe?, output: Pipe?, errors: Pipe?
    private let state = NSCondition()
    private var pid: pid_t = 0, code: Int32?

    /// With no input there's nothing to read. With no output it goes where Umbra's own does.
    init(_ argv: [String], environment: [String: String]? = nil, folder: String? = nil, input: Pipe? = nil, output: Pipe? = nil, errors: Pipe? = nil) {
        self.argv = argv
        self.environment = environment ?? ProcessInfo.processInfo.environment
        (self.folder, self.input, self.output, self.errors) = (folder, input, output, errors)
    }

    func run() throws {
        var arguments = argv.map { strdup($0) } + [nil]
        var variables = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            (arguments + variables).forEach { free($0) }
            // The program's ends are only the program's.
            try? input?.fileHandleForReading.close()
            try? output?.fileHandleForWriting.close()
            if errors !== output { try? errors?.fileHandleForWriting.close() }
        }
        let (pid, why) = Launch.alone { () -> (pid_t, Int32) in
            let pid = cpty_start(&arguments, &variables, folder, input?.fileHandleForReading.fileDescriptor ?? -1, output?.fileHandleForWriting.fileDescriptor ?? -1, errors?.fileHandleForWriting.fileDescriptor ?? -1)
            return (pid, errno)
        }
        guard pid > 0 else { throw Problem("Couldn't start \(argv.first ?? "it"): \(String(cString: strerror(why)))") }
        state.withLock { self.pid = pid }
        Thread.detachNewThread { [self] in
            // Never waits inside the lock: whoever wants to end the program needs it.
            while true {
                cpty_await(pid)
                let hasEnded = state.withLock { () -> Bool in
                    let now = cpty_reap(pid, 0)
                    guard now != -2 else { return false }
                    code = now
                    state.broadcast()
                    return true
                }
                if hasEnded { return }
                usleep(2000)
            }
        }
    }

    var isRunning: Bool { state.withLock { pid > 0 && code == nil } }

    /// To it, or to everything it started as well.
    func send(_ signal: Int32, all: Bool = false) { state.withLock { if pid > 0, code == nil { kill(all ? -pid : pid, signal) } } }
    /// Asks it to end.
    func end() { send(SIGTERM) }

    /// Its code when it has ended. 128 and more: the signal that ended it.
    @discardableResult func wait() -> Int32 { state.withLock { while code == nil { state.wait() }; return code! } }
}
