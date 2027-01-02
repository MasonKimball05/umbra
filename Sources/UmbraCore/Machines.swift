import CPty
import Foundation

/// A computer Umbra can do something on without a terminal.
public struct Machine: Identifiable, Hashable, Sendable {
    /// nil for this one.
    public let target: SSHTarget?
    public let name: String, isOnline: Bool
    public var id: String { target?.label ?? "" }
}

/// Your snippet on several computers at once. Nothing there can ask you anything.
@MainActor public final class SnippetRuns {
    public struct Result: Identifiable, Sendable {
        public enum State: Equatable, Sendable { case running, stopping, stopped, ended(Int32), failed(String) }
        public let machine: Machine
        public var state = State.running
        public var text = "", isCut = false, seconds = 0.0
        public var id: String { machine.id }
        public var isGood: Bool { state == .ended(0) }
        public var isRunning: Bool { state == .running || state == .stopping }
        public var words: String {
            switch state {
            case .running: "Running"
            case .stopping: "Stopping"
            case .stopped: machine.target == nil ? "Stopped" : "Stopped here. It may go on there."
            case .ended(0): "Worked, in \(ShellCommand.time(seconds))"
            case .ended(let code): "Gave back code \(code), in \(ShellCommand.time(seconds))"
            case .failed(let why): why
            }
        }
        /// What to show for no output.
        public var shown: String { !text.isEmpty ? text : isRunning ? "Nothing printed yet." : "It printed nothing." }
    }

    public var snippet: Snippet? { didSet { if oldValue != snippet { if oldValue?.id != snippet?.id { values = [:] }; changed() } } }
    /// What you typed for its blanks. Only ever here, as it could be private.
    public private(set) var values: [String: String] = [:]
    /// By machine. Kept while Umbra is open.
    public private(set) var chosen: Set<String> = []
    public private(set) var results: [Result] = []
    /// The command those results are from.
    public private(set) var ran = ""
    /// Goes up with each run.
    public private(set) var round = 0
    private var running: [String: QuietCommand] = [:]
    private let changed: () -> Void
    init(changed: @escaping () -> Void) { self.changed = changed }

    public var isRunning: Bool { results.contains(where: \.isRunning) }
    public func choose(_ machine: Machine, _ isOn: Bool) { if isOn { chosen.insert(machine.id) } else { chosen.remove(machine.id) }; changed() }
    /// Umbra's own warning about it.
    public var risk: String? { Snippet.risk(preview) }
    public func fill(_ name: String, _ value: String) { guard values[name] != value else { return }; values[name] = value; changed() }
    func clear() { values = [:] }
    /// The command as it will be.
    public var preview: String { snippet?.preview(values) ?? "" }
    public var isReady: Bool { (try? snippet?.filled(values)) != nil }
    /// What's wrong, once every blank has something in it.
    public var problem: String? {
        guard let snippet, snippet.blanks.allSatisfy({ values[$0]?.isEmpty == false }) else { return nil }
        do { _ = try snippet.filled(values); return nil } catch { return error.localizedDescription }
    }

    public func run(on machines: [Machine]) {
        guard !isRunning, let snippet = try? snippet?.filled(values), !machines.isEmpty else { return }
        round += 1
        let this = round
        ran = snippet.command
        results = machines.map { Result(machine: $0) }
        running = [:]
        for machine in machines {
            do {
                let argv = try machine.target.map { try SSH.doing($0, snippet.command) } ?? [Session.shell, "-lc", snippet.command]
                start(QuietCommand(argv, folder: Folder.home), machine, this)
            } catch { set(machine.id) { $0.state = .failed(error.localizedDescription) } }
        }
        changed()
    }

    private func start(_ command: QuietCommand, _ machine: Machine, _ this: Int) {
        running[machine.id] = command
        let began = Date()
        command.start { [weak self] text, isCut in
            Main.run { if self?.round == this { self?.set(machine.id) { ($0.text, $0.isCut) = (text, isCut) } } }
        } ended: { [weak self] outcome in
            Main.run { self?.finish(machine, this, outcome, Date().timeIntervalSince(began)) }
        }
    }

    private func finish(_ machine: Machine, _ this: Int, _ outcome: Swift.Result<Int32, Error>, _ seconds: Double) {
        guard round == this else { return }
        running[machine.id] = nil
        set(machine.id) { result in
            result.seconds = seconds
            if result.state == .stopping { result.state = .stopped; return }
            switch outcome {
            case .success(let code):
                // 255 is ssh's own code, and then the words are its own too.
                if code == 255, let target = machine.target { result.state = .failed(SSH.explain(result.text, target).message) } else { result.state = .ended(code) }
            case .failure(let error): result.state = .failed(error.localizedDescription)
            }
        }
    }

    private func set(_ id: String, _ change: (inout Result) -> Void) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        change(&results[index])
        changed()
    }

    public func stop() {
        for (id, command) in running { set(id) { $0.state = .stopping }; command.stop() }
    }
}

/// A program with no terminal and no input. What it prints is kept as plain text, the latest part if there's a lot.
final class QuietCommand: @unchecked Sendable {
    static let most = 200_000
    private let pipe = Launch.pipe(), child: Child, lock = NSLock()
    private var kept = Data(), isCut = false, told = Date.distantPast, isStopped = false

    @MainActor init(_ argv: [String], folder: String) {
        var environment = Session.environment()
        // Nobody is there to turn the pages.
        for (name, value) in [("TERM", "dumb"), ("PAGER", "cat"), ("GIT_PAGER", "cat")] { environment[name] = value }
        child = Child(argv, environment: environment, folder: folder, output: pipe, errors: pipe)
    }

    /// Both are called on other threads. The last of the text comes before the end.
    func start(told tell: @escaping @Sendable (String, Bool) -> Void, ended: @escaping @Sendable (Result<Int32, Error>) -> Void) {
        Thread.detachNewThread { [self] in
            // A stop that came before it began.
            guard !lock.withLock({ isStopped }) else { return ended(.success(143)) }
            do { try child.run() } catch { return ended(.failure(error)) }
            if lock.withLock({ isStopped }) { stop() }
            let read = DispatchSemaphore(value: 0)
            Thread.detachNewThread { [self] in
                let fd = pipe.fileHandleForReading.fileDescriptor
                var buffer = [UInt8](repeating: 0, count: 65536)
                while true {
                    let count = Foundation.read(fd, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { break }
                    take(Data(buffer[0..<count]), tell)
                }
                read.signal()
            }
            let code = child.wait()
            // Something it left running may hold on to its output.
            _ = read.wait(timeout: .now() + 1)
            let (text, isCut) = lock.withLock { (kept, self.isCut) }
            tell(PlainText.read(text), isCut)
            ended(.success(code))
        }
    }

    private func take(_ data: Data, _ tell: (String, Bool) -> Void) {
        let now: (Data, Bool)? = lock.withLock {
            kept += data
            if kept.count > Self.most {
                let end = kept.suffix(Self.most)
                kept = Data(end[(end.firstIndex(of: 10).map { $0 + 1 } ?? end.startIndex)...])
                isCut = true
            }
            guard Date().timeIntervalSince(told) > 0.25 else { return nil }
            told = Date()
            return (kept, isCut)
        }
        if let now { tell(PlainText.read(now.0), now.1) }
    }

    func stop() {
        lock.withLock { isStopped = true }
        // Held still first. If only the command that's running ended, the shell would go on to the next line.
        for signal in [SIGSTOP, SIGTERM, SIGCONT] { child.send(signal, all: true) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [child] in child.send(SIGKILL, all: true) }
    }
}

enum PlainText {
    nonisolated(unsafe) private static let codes = try! Regex(#"\x1b(\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\)?|[PX^_][^\x1b]*(\x1b\\)?|[ -/]*[0-~])"#)

    /// Without colors, moves and anything unseen. A line written over shows what was written last.
    static func read(_ data: Data) -> String {
        let text = String(decoding: data, as: UTF8.self).replacing(codes, with: "").replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let last = line.split(separator: "\r").last ?? ""
            return String(String.UnicodeScalarView(last.unicodeScalars.filter { $0 == "\t" || $0 == "\u{200D}" || Safety.isVisible($0) }))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}
