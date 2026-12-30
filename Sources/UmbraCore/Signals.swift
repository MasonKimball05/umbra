import Foundation

/// What a shell or program says about itself in between its output. Anything that can print can send these, so they only ever inform.
enum Signal: Equatable {
    case prompt, commandStarted, commandEnded(Int32?)
    /// What Umbra's own script adds to those. It comes just before the signal it's in.
    case said(ShellWords)
    case bell
    case message(String)
    case status(ProgramStatus)
    /// A program asks whether this terminal takes its status, ending its question this way.
    case statusQuestion(ending: String)
}

/// Where a shell is, or what was typed. `key` is the shell's own, which text that's only printed can't know.
struct ShellWords: Equatable {
    var key: String, folder: String?, branch: String?, command: String?

    init(key: String, folder: String? = nil, branch: String? = nil, command: String? = nil) { (self.key, self.folder, self.branch, self.command) = (key, folder, branch, command) }

    init?(_ words: [Substring]) {
        var fields: [Substring: String] = [:]
        for word in words.dropFirst() { if let equal = word.firstIndex(of: "=") { fields[word[..<equal]] = String(word[word.index(after: equal)...]).removingPercentEncoding ?? "" } }
        guard let key = fields["umbra"], !key.isEmpty else { return nil }
        self.init(key: key, folder: fields["dir"], branch: fields["branch"], command: fields["cmd"])
    }
}

/// A program such as Claude Code saying how it's doing (the Program Status Protocol, OSC 7501).
public struct ProgramStatus: Equatable, Sendable {
    public enum State: String, Sendable { case idle, working, done, blocked, error, clear }
    public var state: State
    /// Empty for the program itself, and a name for one of its parts.
    public var id = ""
    public var app = ""
    public var message = ""

    init(state: State, id: String = "", app: String = "", message: String = "") { self.state = state; self.id = id; self.app = app; self.message = message }

    init?(_ text: Substring) {
        var fields: [Substring: Substring] = [:]
        for pair in text.split(separator: ":") {
            guard let equal = pair.firstIndex(of: "=") else { continue }
            fields[pair[..<equal]] = pair[pair.index(after: equal)...]
        }
        guard let state = fields["state"].flatMap({ State(rawValue: String($0)) }) else { return nil }
        self.state = state
        id = String(fields["id"] ?? "")
        app = Safety.line(String(fields["app"] ?? ""), most: 32)
        var words = String(fields["msg"] ?? fields["title"] ?? "")
        while words.count % 4 != 0 { words += "=" }
        message = Data(base64Encoded: words).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Finds signals in a program's output, which may be cut anywhere. It changes nothing in the output.
struct SignalReader {
    private enum Place { case text, escape, command, commandEscape, other, otherEscape }
    private var place = Place.text
    private var held: [UInt8] = []
    private static let most = 16384

    /// Each signal, with how many bytes come before its end.
    mutating func read(_ data: Data) -> [(end: Int, signal: Signal)] {
        var found: [(Int, Signal)] = []
        data.withUnsafeBytes { bytes in
            for (index, byte) in bytes.enumerated() {
                switch place {
                case .text:
                    if byte == 0x1b { place = .escape } else if byte == 7 { found.append((index + 1, .bell)) }
                case .escape:
                    switch byte {
                    case 0x5d: place = .command; held.removeAll(keepingCapacity: true)
                    // Pictures and the like, where a 7 isn't a bell.
                    case 0x50, 0x58, 0x5e, 0x5f: place = .other
                    case 0x1b: break
                    default: place = .text
                    }
                case .command:
                    switch byte {
                    case 7: place = .text; found += Self.signals(held, "\u{7}").map { (index + 1, $0) }
                    case 0x1b: place = .commandEscape
                    case 0x18, 0x1a: place = .text
                    default: if held.count <= Self.most { held.append(byte) }
                    }
                case .commandEscape:
                    if byte == 0x5c {
                        place = .text
                        found += Self.signals(held, "\u{1b}\\").map { (index + 1, $0) }
                    } else { place = byte == 0x5d ? .command : byte == 0x1b ? .escape : .text; held.removeAll(keepingCapacity: true) }
                case .other: if byte == 0x1b { place = .otherEscape } else if byte == 0x18 || byte == 0x1a { place = .text }
                case .otherEscape: place = byte == 0x5c ? .text : byte == 0x1b ? .otherEscape : .other
                }
            }
        }
        return found
    }

    private static func signals(_ held: [UInt8], _ ending: String) -> [Signal] {
        guard let one = signal(held, ending) else { return [] }
        guard one == .prompt || one == .commandStarted, let words = ShellWords(String(decoding: held, as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false).dropFirst().map { $0 }) else { return [one] }
        return [.said(words), one]
    }

    private static func signal(_ held: [UInt8], _ ending: String) -> Signal? {
        guard held.count <= most, let first = held.first, (48...57).contains(first) else { return nil }
        let parts = String(decoding: held, as: UTF8.self).split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let rest = parts[1]
        switch parts[0] {
        case "133":
            let words = rest.split(separator: ";", omittingEmptySubsequences: false)
            switch words.first {
            case "A": return .prompt
            case "C": return .commandStarted
            case "D": return .commandEnded(words.count > 1 ? Int32(words[1]) : nil)
            default: return nil
            }
        // 9;4 is how far along something is, not a message.
        case "9": return rest.range(of: #"^[0-9]+(;|$)"#, options: .regularExpression) != nil ? nil : .message(String(rest))
        case "777":
            let words = rest.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
            guard words.first == "notify", words.count > 1 else { return nil }
            return .message(String(words.last!))
        case "99":
            let words = rest.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            guard words.count == 2, !words[1].isEmpty else { return nil }
            let how = words[0].split(separator: ":")
            // Buttons, pictures and questions about support aren't words to show.
            guard !how.contains(where: { $0.hasPrefix("p=") && $0 != "p=title" && $0 != "p=body" }) else { return nil }
            if how.contains("e=1") { return Data(base64Encoded: String(words[1])).map { .message(String(decoding: $0, as: UTF8.self)) } }
            return .message(String(words[1]))
        case "7501": return rest == "?" ? .statusQuestion(ending: ending) : ProgramStatus(rest).map(Signal.status)
        default: return nil
        }
    }
}

/// One command in a shell that says where they start and end.
public struct ShellCommand: Equatable, Sendable {
    public internal(set) var started = Date()
    public internal(set) var ended: Date?
    /// What the shell says it gave back; 0 is success.
    public internal(set) var code: Int32?
    /// As you typed it, from a shell that says. It can hold a secret.
    var text: String?
    var seconds: Double { (ended ?? Date()).timeIntervalSince(started) }

    /// “failed (code 1) after 12 s”
    public var words: String {
        guard ended != nil else { return "running for \(Self.time(seconds))" }
        return (code.map { $0 == 0 ? "worked" : "failed (code \($0))" } ?? "finished") + " after \(Self.time(seconds))"
    }

    static func time(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        if seconds < 10 { return String(format: "%.1f s", seconds) }
        if whole < 60 { return "\(whole) s" }
        return whole < 3600 ? "\(whole / 60) min \(whole % 60) s" : "\(whole / 3600) h \(whole % 3600 / 60) min"
    }
}

/// Why a tab wants you. It goes once you've looked.
public enum Attention: Int, Sendable, CaseIterable {
    case finished, failed, waiting
    public var words: String { switch self { case .finished: "Done"; case .failed: "Failed"; case .waiting: "Needs you" } }
}

/// What the system shows when you're looking elsewhere.
public struct Notice: Equatable, Sendable {
    /// The terminal it's about, which a click goes to.
    public var session: String
    public var title: String
    public var words: String
}

/// Where a command begins or ends, passed to the window's terminal in step with the output.
public enum CommandMark: Equatable, Sendable { case prompt, started, ended(Int32?, seconds: Double?)
    /// Everything was written again, so lines may have moved.
    case redrawn
}

/// The lines of a terminal on screen, counted from the first it ever had.
@MainActor public protocol TerminalRows: AnyObject {
    var columns: Int { get }
    /// Without the empty end. Empty for one it doesn't have.
    func text(_ row: Int) -> String
    /// Everything it holds, and the number of the first line.
    var all: (first: Int, lines: [String]) { get }
}

/// Which line each command is on. A terminal of another width wraps its lines again, so each is known by its words too.
@MainActor public final class CommandMarks {
    public struct Entry: Equatable {
        public fileprivate(set) var row: Int
        fileprivate var words: String
        public fileprivate(set) var isDone = false
        public fileprivate(set) var code: Int32?
        public fileprivate(set) var seconds: Double?
        public var tip: String { (code.map { $0 == 0 ? "Worked" : "Failed (code \($0))" } ?? "Finished") + (seconds.map { " after \(ShellCommand.time($0))" } ?? "") }
    }
    public private(set) var entries: [Entry] = []
    private var prompt: Int?

    public init() {}

    public func heed(_ mark: CommandMark, at row: Int, in terminal: TerminalRows) {
        switch mark {
        case .prompt: prompt = row
        case .redrawn:
            prompt = nil
            refit(in: terminal)
        case .started:
            // A prompt may begin with an empty line, and clearing the screen moves it.
            let lines = prompt.map { $0 < row ? Array($0..<row) : [] } ?? []
            let first = lines.suffix(40).first { !terminal.text($0).isEmpty } ?? row - 1
            let words = terminal.text(first)
            guard !words.isEmpty else { return }
            entries.removeAll { $0.row >= first }
            entries.append(Entry(row: first, words: words))
            if entries.count > 1000 { entries.removeFirst(200) }
        case .ended(let code, let seconds):
            guard let last = entries.indices.last, !entries[last].isDone else { return }
            entries[last].isDone = true
            entries[last].code = code
            entries[last].seconds = seconds
        }
    }

    /// Only a line that's full may hold just the start of the words. A bare prompt isn't the command that was typed at one.
    private static func same(_ now: String, _ words: String, _ columns: Int) -> Bool { now.hasPrefix(words) || now.count >= columns - 2 && !now.isEmpty && words.hasPrefix(now) }

    /// Those still where they were, in part of the terminal.
    public func shown(_ part: Range<Int>, in terminal: TerminalRows) -> [Entry] {
        entries.reversed().prefix { $0.row >= part.lowerBound }.filter { $0.isDone && part.contains($0.row) && Self.same(terminal.text($0.row), $0.words, terminal.columns) }
    }

    /// Finds them again after the lines moved. The last one is looked for first, from the end.
    public func refit(in terminal: TerminalRows) {
        guard entries.contains(where: { !Self.same(terminal.text($0.row), $0.words, terminal.columns) }) else { return }
        let (first, lines) = terminal.all, columns = terminal.columns
        var end = lines.count, kept: [Entry] = []
        for entry in entries.reversed() {
            guard let at = lines[..<end].lastIndex(where: { Self.same($0, entry.words, columns) }) else { continue }
            var moved = entry
            moved.row = first + at
            kept.append(moved)
            end = at
        }
        entries = kept.reversed()
    }

    /// The line of the command before or after the one at the top. nil past the last, where the end is.
    public func next(_ step: Int, from top: Int, in terminal: TerminalRows) -> Int? {
        refit(in: terminal)
        return step < 0 ? entries.last { $0.row < top }?.row ?? entries.first?.row : entries.first { $0.row > top }?.row
    }
}
