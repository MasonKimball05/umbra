import Foundation

public struct Step: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable, CaseIterable { case todo, running, ran, done, failed, skipped }
    public var id: String
    public var command: String
    public var why: String
    public var status = Status.todo
    /// Whether an AI ran it, rather than you.
    public var byAI = false
    /// Umbra's own warning, whatever the AI says.
    public var risk: String? { Safety.risk(command) }
    /// What the shell says it gave back.
    public var code: Int32?
    public var ranWords: String { (byAI ? "Ran by the AI" : "Ran") + (code.map { $0 == 0 ? " and worked" : " and gave back code \($0)" } ?? "") }
}

/// The panel beside a session: what an AI makes of things, and what it suggests next.
public struct Notes: Equatable, Sendable {
    public var summary = ""
    public var steps: [Step] = []
    public var author = ""
    public var changed: Date?
}

/// What an AI may do in one session. Only you set it, in the window.
public enum AIMode: String, Sendable, CaseIterable { case recommend, run }

/// One terminal: a shell here, or on another device.
@MainActor public final class Session: Identifiable {
    public enum Place: Codable, Equatable, Sendable {
        case local(folder: String?)
        case ssh(SSHTarget, name: String, command: String)
    }

    public nonisolated let id: String
    public let place: Place
    /// Runs this instead of a shell. It isn't reopened with your tabs.
    var program: [String]?
    var marksCommands = false
    public private(set) var exitCode: Int32?
    public private(set) var problem: String?
    /// What the program calls itself.
    public var programTitle = "" { didSet { if oldValue != programTitle { changed() } } }
    public var customTitle = "" { didSet { changed() } }
    /// The window's terminal takes output here.
    public var output: ((Data) -> Void)? {
        didSet {
            guard let output, !early.isEmpty else { return }
            let data = Self.withoutMarker(early)
            early = Data()
            var reader = SignalReader(), from = data.startIndex
            for (end, signal) in reader.read(data) {
                guard let mark = Self.mark(signal, nil) else { continue }
                output(data[from..<data.startIndex + end])
                from = data.startIndex + end
                marked?(mark)
            }
            output(data[from...])
        }
    }
    /// Where commands start and end, each right after the output before it. Set this before `output`.
    public var marked: ((CommandMark) -> Void)?

    /// zsh marks an unfinished line and wipes the mark by filling the line. In a terminal of another width than it started with, the mark would stay.
    static func withoutMarker(_ data: Data) -> Data {
        guard let mark = data.range(of: Data("\u{1b}[1m\u{1b}[7m%\u{1b}[27m\u{1b}[1m\u{1b}[0m".utf8)) else { return data }
        let after = data[mark.upperBound...].drop { $0 == 32 }
        return after.starts(with: Data("\r \r".utf8)) ? data[..<mark.lowerBound] + after.dropFirst(3) : data
    }
    var changed: () -> Void = {}
    var ended: (Int32) -> Void = { _ in }
    /// Its tab is gone.
    var closed: () -> Void = {}

    // Commands and alerts
    var happened: (Happening) -> Void = { _ in }
    enum Happening: Equatable { case ended(Int32?, seconds: Double), asked(String), done(String, isGood: Bool, seconds: Double), rang }
    public internal(set) var attention: Attention? { didSet { if oldValue != attention { changed() } } }
    var lastNotice = Date.distantPast
    /// The latest command, from a shell that says.
    public private(set) var command: ShellCommand?
    /// How a program such as Claude Code says it's doing.
    public private(set) var programStatus: ProgramStatus?
    /// Whether this shell says where its commands start and end.
    public private(set) var hasMarks = false
    /// It said where its prompt is, so it'll say the rest once a command runs.
    private var showsPrompt = false
    private(set) var commandsEnded = 0
    private(set) var readCommands = 0
    /// Set by an app whose terminal doesn't answer programs asking about their status itself.
    nonisolated(unsafe) public static var answersStatus = false
    private var signals = SignalReader()
    private var caught = Data()
    private var workingSince: Date?, busySince: Date?, hasRested = false

    private var pty: Pty?
    private var early = Data()
    private var started = Date()
    private var grid = (columns: 80, rows: 24)
    /// The latest output, so a session shared later still has its history.
    private var recent = Data()

    // For the AI
    public private(set) var isShared = false
    public private(set) var openedBy: String?
    public var mode = AIMode.recommend { didSet { changed() } }
    public private(set) var notes = Notes()
    private var screen: Screen?
    private(set) var newlines = 0
    private(set) var received = 0
    private(set) var lastOutput = Date.distantPast
    private var lastSent = Date.distantPast
    private(set) var readNewlines = 0
    private(set) var readReceived = 0

    init(id: String, place: Place, openedBy: String? = nil) {
        self.id = id
        self.place = place
        self.openedBy = openedBy
        if openedBy != nil { share() }
    }

    public var title: String {
        if !customTitle.isEmpty { return customTitle }
        switch place {
        case .ssh(_, let name, _): return name
        case .local: return programTitle.isEmpty ? Self.shellName : programTitle
        }
    }
    public var isRemote: Bool { if case .ssh = place { true } else { false } }

    // MARK: Running

    static var shell: String {
        let chosen = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        if FileManager.default.isExecutableFile(atPath: chosen) { return chosen }
        #if os(macOS)
        return "/bin/zsh"
        #else
        return "/bin/bash"
        #endif
    }
    static var shellName: String { Path.name(shell) }

    static func environment(marks: Bool = false) -> [String: String] {
        var all = ProcessInfo.processInfo.environment
        // Belonging to whatever started Umbra, not to a new terminal.
        for name in ["TERM_SESSION_ID", "TERM_PROGRAM_VERSION", "VTE_VERSION", "WINDOWID", "COLUMNS", "LINES", "TMUX", "TMUX_PANE", "STY", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "UMBRA_HOME", "UMBRA_SHELL", "UMBRA_ZDOTDIR"] { all[name] = nil }
        all["TERM"] = "xterm-256color"
        all["COLORTERM"] = "truecolor"
        all["TERM_PROGRAM"] = "Umbra"
        // An app opened from the Dock has no language set, which would break accents.
        if all["LANG"] == nil && all["LC_ALL"] == nil {
            #if os(macOS)
            all["LANG"] = "en_US.UTF-8"
            #else
            all["LANG"] = "C.UTF-8"
            #endif
        }
        return marks ? ShellHook.environment(for: shell, all) : all
    }

    /// Starts it, or starts it again once it has ended.
    public func start(columns: Int, rows: Int) {
        guard pty == nil else { return resize(columns: columns, rows: rows) }
        resize(columns: columns, rows: rows)
        exitCode = nil
        problem = nil
        started = Date()
        (hasMarks, showsPrompt, command, programStatus, workingSince, busySince, hasRested) = (false, false, nil, nil, nil, nil, false)
        signals = SignalReader()
        do {
            let argv: [String], folder: String?
            switch place {
            case .local(let wanted):
                argv = program ?? [Self.shell, "-l"]
                folder = wanted.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? Folder.home
            case .ssh(let target, _, let command):
                argv = try SSH.shell(target, command: command)
                folder = Folder.home
            }
            let pty = try Pty(argv, environment: Self.environment(marks: marksCommands && program == nil && !isRemote), folder: folder, columns: grid.columns, rows: grid.rows)
            self.pty = pty
            pty.start { [weak self] in self?.receive($0) } exit: { [weak self] in self?.finish($0) }
        } catch {
            problem = error.localizedDescription
            exitCode = -1
            receive(Data("\u{1b}[31m\(error.localizedDescription)\u{1b}[0m\r\n".utf8))
        }
        changed()
    }

    /// The window's terminal has a size. Starts the shell the first time, and leaves one that has ended alone.
    public func appear(columns: Int, rows: Int) {
        if pty == nil && exitCode == nil { start(columns: columns, rows: rows) } else { resize(columns: columns, rows: rows) }
    }

    private func receive(_ data: Data) {
        received += data.count
        newlines += data.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
        lastOutput = Date()
        var from = data.startIndex
        for (end, signal) in signals.read(data) {
            let end = data.startIndex + end
            pass(data[from..<end])
            from = end
            heed(signal)
        }
        if from < data.endIndex { pass(data[from...]) }
    }

    private func pass(_ data: Data) {
        if isInCommand {
            caught.append(data)
            if caught.count > 2 << 20 { caught = Data(caught.suffix(1 << 20)) }
        }
        recent.append(data)
        if recent.count > 1 << 20 {
            let kept = recent.suffix(1 << 19)
            recent = Data(kept[(kept.firstIndex(of: 10).map { $0 + 1 } ?? kept.startIndex)...])
        }
        screen?.feed(data)
        if let output { output(data) } else { early.append(data) }
    }

    /// Between a command's start and its end.
    var isInCommand: Bool { command.map { $0.ended == nil } ?? false }

    private static func mark(_ signal: Signal, _ command: ShellCommand?) -> CommandMark? {
        switch signal {
        case .prompt: .prompt
        case .commandStarted: .started
        case .commandEnded(let code): .ended(code, seconds: command?.seconds)
        default: nil
        }
    }

    private func heed(_ signal: Signal) {
        switch signal {
        case .commandStarted:
            hasMarks = true
            (command, caught, busySince) = (ShellCommand(), Data(), nil)
            changed()
        // An empty line at the prompt also says it ended.
        case .commandEnded(let code):
            guard isInCommand else { return }
            endCommand(code)
            happened(.ended(code, seconds: command!.seconds))
        case .prompt:
            showsPrompt = true
            // Another shell inside this one, such as over SSH. The command goes on, but there's no telling where it ends.
            if isInCommand { command = nil }
            if programStatus != nil { programStatus = nil; workingSince = nil; changed() }
        case .bell:
            // At a prompt it's only the shell's answer to a key.
            if !hasMarks || isInCommand { happened(.rang) }
        case .message(let words): happened(.asked(words))
        case .statusQuestion(let ending): if Self.answersStatus { pty?.send(Data("\u{1b}]7501;?\(ending)".utf8)) }
        case .status(let status): heed(status)
        }
        if output != nil, let mark = Self.mark(signal, command) { marked?(mark) }
    }

    private func endCommand(_ code: Int32?) {
        command?.ended = Date()
        command?.code = code
        commandsEnded += 1
        // Only what ran since it was typed.
        if let index = notes.steps.firstIndex(where: { $0.status == .running }), command!.started >= lastSent {
            notes.steps[index].status = .ran
            notes.steps[index].code = code
        }
        changed()
    }

    private func heed(_ new: ProgramStatus) {
        // Its parts matter only when one needs you.
        guard new.id.isEmpty || new.state == .blocked || programStatus?.id == new.id else { return }
        let old = programStatus
        programStatus = new.state == .clear || new.state == .idle ? nil : new
        if new.state == .working, workingSince == nil { workingSince = Date() }
        if new.state != .blocked, old?.state == .blocked, attention == .waiting { attention = nil }
        switch new.state {
        case .blocked: if old?.state != .blocked { happened(.asked(new.message)) }
        case .done, .error:
            if let since = workingSince { happened(.done(new.app, isGood: new.state == .done, seconds: Date().timeIntervalSince(since))) }
            workingSince = nil
        case .idle, .clear: workingSince = nil
        case .working: break
        }
        changed()
    }

    /// For a shell that says nothing: when a program ran and the shell is back.
    func watch() {
        guard !hasMarks, !isRemote, program == nil, let pty, let isAtPrompt = pty.isAtPrompt else { return }
        if isAtPrompt {
            if let since = busySince { happened(.ended(nil, seconds: Date().timeIntervalSince(since))) }
            (busySince, hasRested) = (nil, true)
        } else if hasRested, busySince == nil { busySince = Date() }
    }

    /// What the latest command printed, or has so far. nil when the shell doesn't say.
    public func lastOutputText(hidesSecrets: Bool, most: Int = 1 << 20) -> String? {
        guard command != nil else { return nil }
        // As it would look, without what a progress bar wrote over.
        let screen = Screen(columns: grid.columns, rows: grid.rows, scrollback: 50000)
        screen.feed(Self.withoutLastMarker(caught))
        return screen.read(most: most, hidesSecrets: hidesSecrets).text
    }

    /// zsh's mark for an unfinished line comes after what the command printed.
    private static func withoutLastMarker(_ data: Data) -> Data {
        guard let mark = data.range(of: Data("\u{1b}[1m\u{1b}[7m%\u{1b}[27m\u{1b}[1m\u{1b}[0m".utf8), options: .backwards), data.distance(from: mark.upperBound, to: data.endIndex) < 1200 else { return data }
        return withoutMarker(data[mark.lowerBound...]).count < data[mark.lowerBound...].count ? data[..<mark.lowerBound] : data
    }

    private func finish(_ code: Int32) {
        pty = nil
        (command, programStatus) = (nil, nil)
        exitCode = code
        for index in notes.steps.indices where notes.steps[index].status == .running { notes.steps[index].status = .ran }
        ended(code)
        changed()
    }

    /// Says how it ended, in the terminal, for one that stays open.
    func sayEnded() {
        let words = program != nil ? "That didn't work. Press Return to try again, or close this tab." : isRemote ? "Disconnected from \(title). Press Return to connect again." : "The shell ended (\(exitCode ?? 0)). Press Return to start another."
        // Out of any full-screen program's screen and colors first. Leaving goes back to the saved place, so save this one.
        receive(Data("\u{1b}7\u{1b}[?1049l\u{1b}[?25h\u{1b}[0m\r\n\u{1b}[2m\(words)\u{1b}[0m\r\n".utf8))
    }

    /// What you type.
    public func send(_ data: Data) {
        guard let pty else {
            if exitCode != nil, data.contains(13) { start(columns: grid.columns, rows: grid.rows) }
            return
        }
        pty.send(data)
    }

    public func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0, (columns, rows) != grid else { return }
        grid = (columns, rows)
        pty?.resize(columns: columns, rows: rows)
        screen?.resize(columns: columns, rows: rows)
    }

    /// Whether it went wrong, rather than being left. A shell's code alone doesn't say: it's the last command's.
    var failed: Bool { isRemote && exitCode == 255 || exitCode != 0 && Date().timeIntervalSince(started) < 2 }

    public func hangUp() { ended = { _ in }; pty?.hangUp() }

    public var isRunning: Bool { pty != nil }
    /// A program you'd lose by closing this.
    public var isBusy: Bool { pty.map { isRemote || program != nil || $0.isAtPrompt == false } ?? false }
    var folder: String? { if case .local(let start) = place { pty?.folder ?? start } else { nil } }

    /// For session restore.
    var restored: Place { if case .local = place { .local(folder: folder) } else { place } }

    // MARK: AI

    public enum State: String, Sendable { case atPrompt = "at_prompt", running, waitingForPassword = "waiting_for_password", unknown, ended }
    public var state: State {
        guard let pty else { return .ended }
        if pty.hidesTyping { return .waitingForPassword }
        // Over SSH the shell is on the other side, where it can't be asked.
        if isRemote { return .unknown }
        return pty.isAtPrompt.map { $0 ? .atPrompt : .running } ?? .unknown
    }

    /// Another computer whose shell doesn't say where commands start and end yet.
    /// Also in bash on this computer, where a ~/.bashrc that sets PROMPT_COMMAND drops Umbra's part. The Mac's own bash is too old.
    public var canSetUp: Bool {
        guard isRunning, !hasMarks else { return false }
        #if os(macOS)
        return isRemote
        #else
        return isRemote || !showsPrompt && state == .atPrompt && Self.shellName == "bash"
        #endif
    }

    /// Not where an update is asking for your password.
    public var canShare: Bool { !isShared && program == nil }

    /// Lets AIs on this computer read this session, history included, and write in its notes.
    public func share() {
        guard canShare else { return }
        isShared = true
        let screen = Screen(columns: grid.columns, rows: grid.rows)
        screen.feed(recent)
        self.screen = screen
        changed()
    }

    /// Takes it all back, and interrupts anything the AI started.
    public func stopSharing() {
        if notes.steps.contains(where: { $0.status == .running && $0.byAI }) { pty?.send(Data([3])) }
        isShared = false
        screen = nil
        mode = .recommend
        changed()
    }

    func read(from start: Int?, most: Int) -> Screen.Reading {
        readNewlines = newlines
        readReceived = received
        readCommands = commandsEnded
        return screen?.read(from: start, most: most) ?? Screen.Reading(text: "", next: 0, isFullScreen: false, skipped: 0)
    }

    var marks: (Int, Int, Int) {
        get { (readNewlines, readReceived, readCommands) }
        set { (readNewlines, readReceived, readCommands) = newValue }
    }

    var quiet: Double { Date().timeIntervalSince(max(lastOutput, lastSent)) }

    public enum RunProblem: LocalizedError {
        case busy, password, ended
        public var errorDescription: String? {
            switch self {
            case .busy: "Another program is running in this terminal, so the command would be typed into it."
            case .password: "This terminal is waiting for a password."
            case .ended: "This terminal has ended."
            }
        }
    }

    /// Types a command and presses Return. `anyway` is for you, when you know what's running.
    func type(_ command: String, anyway: Bool = false) throws {
        let line = try Safety.checkCommand(command)
        guard let pty else { throw RunProblem.ended }
        if state == .waitingForPassword { throw RunProblem.password }
        if state == .running && !anyway { throw RunProblem.busy }
        lastSent = Date()
        // Clears a half-typed line, so the two don't run together.
        pty.send(Data((state == .running ? "" : "\u{15}").utf8) + Data(line.utf8) + Data([13]))
    }

    /// The Run button, or the AI where you allow it.
    public func run(step id: String, byAI: Bool = false, anyway: Bool = false) throws {
        guard let index = notes.steps.firstIndex(where: { $0.id == id }) else { throw Problem("That step isn't in the notes any more.") }
        try type(notes.steps[index].command, anyway: anyway)
        for other in notes.steps.indices where notes.steps[other].status == .running { notes.steps[other].status = .ran }
        notes.steps[index].status = .running
        notes.steps[index].byAI = byAI
        notes.steps[index].code = nil
        changed()
    }

    public func setStatus(step id: String, _ status: Step.Status) {
        guard let index = notes.steps.firstIndex(where: { $0.id == id }) else { return }
        notes.steps[index].status = status
        changed()
    }

    /// The AI's new notes. Steps it keeps keep what happened to them, unless their command changed.
    func setNotes(_ new: Notes) {
        var new = new
        for index in new.steps.indices {
            guard let old = notes.steps.first(where: { $0.id == new.steps[index].id }) else { continue }
            if old.command == new.steps[index].command {
                new.steps[index].byAI = old.byAI
                new.steps[index].code = old.code
                if new.steps[index].status == .todo || old.status == .running { new.steps[index].status = old.status }
            }
        }
        notes = new
        changed()
    }

    func addStep(_ step: Step) { notes.steps.append(step); changed() }

    /// Called now and then: a step is over once the shell is waiting again.
    func tick() {
        guard let index = notes.steps.firstIndex(where: { $0.status == .running }), quiet > 0.5, !isInCommand else { return }
        if state == .atPrompt || (state == .unknown && newlines > readNewlines && quiet > 4) {
            notes.steps[index].status = .ran
            changed()
        }
    }
}
