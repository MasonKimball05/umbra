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
    /// Whether there's a history to keep them in.
    var wantsCommands = false
    /// What tmux calls it on the other computer, for one that outlasts the connection.
    var lasting: String?
    /// Whether it was there before Umbra opened.
    var isKept = false
    /// The terminal's text and background, for programs there that ask.
    var colors: () -> (RGB, RGB) = { (RGB(0xffffff), RGB(0)) }
    private var link: Link?
    /// What's known of the terminal there, from one connection to the next.
    private var made: Int?, pastes: Bool?
    private var attempts = 0, isRetrying = false, retry = 0
    private struct Link {
        var reader = TmuxReader(), questions = AnsweredQuestions(), answers: [[Data]]?, isAttached = false, isReady = false, end: String?
        /// ssh's own words while reconnecting. They matter only if it stops to ask something.
        var words = Data(), wordsCame = Date(), showsWords = true
        /// Keys from before it was ready.
        var typed = Data()
    }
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
    /// A command begins, or has ended.
    var ran: (ShellCommand) -> Void = { _ in }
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
    /// What the shell signs its words with, so printed text can't pass for them. Umbra gives it to a shell on this computer.
    /// Another computer's makes its own, and the first one counts there, but only where you've set it up.
    private var key: String?, typed: String?
    var isSetUp = false
    /// Whether its shell says what's typed.
    private(set) var saysCommands = false
    /// Where the shell says it is, on another computer.
    private(set) var said: (folder: String?, branch: String?) = (nil, nil)
    /// Its latest command in the history.
    var kept: String?
    /// Kept for once the shell has ended.
    private var lastFolder: String?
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
    /// The one Claude Code session that may use it. nil while it's shared: any AI here may.
    public internal(set) var attached: Attached?
    /// The one that was, until its connection ended. It can't use this terminal.
    public internal(set) var lost: Attached?
    public private(set) var openedBy: String?
    public var mode = AIMode.recommend { didSet { changed() } }
    public private(set) var notes = Notes()
    /// Where the commands in the notes say they're from, when another app sent them with a link. Not an AI, and it can't read this.
    public private(set) var suggestedBy: String?
    /// Anyone can write this into a link.
    public var suggestedSource: String? { suggestedBy.map { $0.isEmpty ? "It doesn't say where it's from." : "Says it's from \($0)" } }
    public var notesWords: String {
        mode == .run ? "AIs run commands here by themselves." : "Nothing runs until you press Run." + (suggestedBy == nil ? "" : " Any app or page can send this, so read each command first.")
    }
    /// Who may use it, for the bar above it.
    public var sharedWords: String {
        let who = attached.map { "“\($0.name)”" } ?? "AIs"
        return "\(who) can read this" + (mode == .run ? " and run commands" : "")
    }
    /// Shown while there's nothing in the notes.
    public var emptyNotes: String { "Ask \(attached.map { "“\($0.name)”" } ?? "an AI that's connected to Umbra, such as Claude Code,") for help with this terminal. What it suggests appears here." }
    public func isAttached(to one: ClaudeSession) -> Bool { attached != nil && attached?.key == one.key }
    /// Whether the Claude session you attached knows.
    public var attachedWords: String? {
        (attached ?? lost).map { one in
            switch one.told {
            case .telling: "Telling “\(one.name)”"
            case .sent: "Umbra told “\(one.name)”. It hasn't used this terminal yet."
            case .failed: "“\(one.name)” doesn't know yet."
            case .lost: "“\(one.name)” lost its connection, so it can't use this terminal."
            case .relinking: "Linking “\(one.name)” again"
            case .connected: "Connected to “\(one.name)”."
            }
        }
    }
    public var canRelink: Bool { (attached ?? lost).map { ![.telling, .relinking].contains($0.told) } ?? false }
    public var hasNotes: Bool { isShared || lost != nil || suggestedBy != nil }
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
    /// For alerts and other apps: your own name for it, its device or its folder. Never what a program calls itself, as many shells make that the command.
    var plainName: String {
        if !customTitle.isEmpty { return customTitle }
        if case .ssh(_, let name, _) = place { return name }
        guard let folder else { return "Terminal" }
        return folder == Folder.home ? "Home" : folder == "/" ? "/" : Path.name(folder)
    }
    /// The shell's own number, for one on this computer.
    var pid: Int32? { isRemote ? nil : pty?.pid }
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

    static func environment(key: String? = nil) -> [String: String] {
        var all = ProcessInfo.processInfo.environment
        // Belonging to whatever started Umbra, not to a new terminal.
        for name in ["UMBRA_KEY", "TERM_SESSION_ID", "TERM_PROGRAM_VERSION", "VTE_VERSION", "WINDOWID", "COLUMNS", "LINES", "TMUX", "TMUX_PANE", "STY", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN", "UMBRA_HOME", "UMBRA_SHELL", "UMBRA_ZDOTDIR"] { all[name] = nil }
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
        return key.map { ShellHook.environment(for: shell, all, key: $0) } ?? all
    }

    /// Starts it, or starts it again once it has ended.
    public func start(columns: Int, rows: Int) { start(columns: columns, rows: rows, again: false) }

    private func start(columns: Int, rows: Int, again: Bool) {
        guard pty == nil else { return resize(columns: columns, rows: rows) }
        resize(columns: columns, rows: rows)
        exitCode = nil
        problem = nil
        started = Date()
        // A command there went on without us.
        if !again { (key, typed, said, saysCommands) = (nil, nil, (nil, nil), false) }
        if !again { (hasMarks, showsPrompt, command, programStatus, workingSince, busySince, hasRested) = (false, false, nil, nil, nil, nil, false) }
        retry += 1
        link = lasting.map { _ in Link(showsWords: !again) }
        signals = SignalReader()
        do {
            let argv: [String], folder: String?
            switch place {
            case .local(let wanted):
                argv = program ?? [Self.shell, "-l"]
                folder = wanted.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? Folder.home
            case .ssh(let target, _, let command):
                argv = try lasting.map { try SSH.lasting(target, $0) } ?? SSH.shell(target, command: command)
                folder = Folder.home
            }
            let own = marksCommands && program == nil && !isRemote ? String(UInt64.random(in: 1...(.max))) : nil
            if own != nil { key = own }
            let pty = try Pty(argv, environment: Self.environment(key: own), folder: folder, columns: grid.columns, rows: grid.rows)
            self.pty = pty
            pty.start { [weak self] in self?.arrive($0) } exit: { [weak self] in self?.finish($0) }
        } catch {
            problem = error.localizedDescription
            Log.add("A terminal didn't start", error)
            exitCode = -1
            receive(Data("\u{1b}[31m\(error.localizedDescription)\u{1b}[0m\r\n".utf8))
        }
        changed()
    }

    /// The window's terminal has a size. Starts the shell the first time, and leaves one that has ended alone.
    public func appear(columns: Int, rows: Int) {
        if pty == nil && exitCode == nil { start(columns: columns, rows: rows) } else { resize(columns: columns, rows: rows) }
    }

    // MARK: Lasting

    private func arrive(_ data: Data) {
        guard link != nil else { return receive(data) }
        for event in link!.reader.read(data) {
            guard link != nil else { if case .plain(let words) = event { receive(words) }; continue }
            switch event {
            case .plain(let words):
                link!.words = Data((link!.words + words).suffix(1 << 14))
                link!.wordsCame = Date()
                if link!.showsWords { receive(words) }
                if link!.words.range(of: Data(Lasting.missing.utf8)) != nil, !link!.isAttached {
                    // An ordinary terminal after all.
                    let typed = link!.typed
                    link = nil
                    pty?.send(typed)
                }
            case .began:
                link!.isAttached = true
                pty?.send(Lasting.size(grid.columns, grid.rows) + Lasting.ask)
                // A tmux that can't say still has a terminal to use.
                let this = retry
                Main.after(8) { [weak self] in if let self, retry == this, link?.isAttached == true, !link!.isReady { useAsItIs() } }
            case .answer(let lines):
                if lines.first?.starts(with: Data("umbra-state ".utf8)) == true { link!.answers = [lines] } else if link!.answers != nil { link!.answers!.append(lines) }
                if let all = link!.answers, all.count == 4 { link!.answers = nil; draw(all) }
            case .output(let data):
                // What came before the picture is in it.
                guard link!.isReady else { continue }
                let data = link!.questions.without(data)
                for (ending, isOn) in [("h", true), ("l", false)] {
                    if let last = data.range(of: Data("\u{1b}[?2004\(ending)".utf8), options: .backwards), data.range(of: Data("\u{1b}[?2004\(isOn ? "l" : "h")".utf8), in: last.upperBound..<data.endIndex) == nil { pastes = isOn }
                }
                if !data.isEmpty { receive(data) }
            case .ended(let why): link!.end = why
            }
        }
    }

    /// Connected: shows the terminal as it is there, with what it printed meanwhile.
    private func draw(_ answers: [[Data]]) {
        guard let now = Lasting.Picture(answers) else { return }
        let isNew = made != nil && made != 0 && made != now.made, wasAway = made != nil
        link!.isReady = true
        (made, attempts, isRetrying) = (now.made, 0, false)
        let (text, background) = colors()
        pty?.send(Lasting.colors(text: text.description, background: background.description, pane: now.pane) + Lasting.keys(link!.typed))
        link!.typed = Data()
        if isNew {
            // What was here stays above it.
            (command, programStatus, pastes) = (nil, nil, nil)
            say("The other computer restarted or ended this terminal, so this is a new one.")
            show(Data((String(repeating: "\r\n", count: grid.rows) + "\u{1b}[H").utf8))
        } else { show(Data("\u{1b}c\u{1b}[3J".utf8)) }
        show(now.drawn(pastes: now.isAtPrompt || now.isFullScreen || pastes == true))
        if output != nil { marked?(.redrawn) }
        if wasAway, !isNew, isInCommand {
            if now.isAtPrompt {
                // It ended while we were away, so nobody said how.
                let seconds = command!.seconds
                endCommand(nil)
                happened(.ended(nil, seconds: seconds))
            } else { caught += Data("\r\n[Umbra was disconnected here, so some output is missing]\r\n".utf8) }
        }
        changed()
    }

    /// Without what's there already. Ctrl-L has the program draw it.
    private func useAsItIs() {
        (link!.isReady, made, attempts, isRetrying) = (true, made ?? 0, 0, false)
        pty?.send(Lasting.keys(Data([12]) + link!.typed))
        link!.typed = Data()
        changed()
    }

    /// The connection went, not the terminal. Tries again, less and less often.
    private func reconnect() {
        if attempts == 0 { say(made == nil ? "Umbra can't reach \(title) yet, and keeps trying. Press Return to try now." : "Connection lost. \(title) keeps this running, and Umbra is reconnecting. Press Return to try now.") }
        isRetrying = true
        let wait = [1, 2, 5, 10, 20, 30][min(attempts, 5)], this = retry
        attempts += 1
        Main.after(Double(wait)) { [weak self] in if let self, isRetrying, pty == nil, retry == this { start(columns: grid.columns, rows: grid.rows, again: true) } }
        changed()
    }

    /// ssh may have stopped to ask for a password while reconnecting.
    func watchConnection() {
        guard let link, isRetrying, !link.isAttached, !link.showsWords, !link.words.isEmpty, pty?.hidesTyping == true || Date().timeIntervalSince(link.wordsCame) > 2 else { return }
        self.link!.showsWords = true
        receive(link.words)
    }

    /// Whether it goes on without Umbra.
    var outlastsUmbra: Bool { lasting != nil && (link?.isAttached == true || isRetrying || isKept && link != nil) }
    public var isReconnecting: Bool { isRetrying }

    /// Ends it on the other computer too.
    func endThere() {
        guard outlastsUmbra, let lasting, case .ssh(let target, _, _) = place else { return hangUp() }
        (ended, isRetrying, made) = ({ _ in }, false, nil)
        if link?.isAttached == true, let pty {
            pty.send(Data("kill-session\n".utf8))
            Main.after(3) { pty.hangUp() }
        } else {
            pty?.hangUp()
            Main.background { if let argv = try? SSH.ending(target, lasting) { _ = try? Command.run(argv, seconds: 20) } } then: { _ in }
        }
    }

    /// To the program, wherever it is.
    private func put(_ data: Data) {
        guard let link else { pty?.send(data); return }
        // Until then only ssh listens, and only when it has asked something: a question has no line end.
        if !link.isAttached, pty?.hidesTyping == true || link.showsWords && ![nil, 10].contains(link.words.last) { pty?.send(data) } else if link.isReady { pty?.send(Lasting.keys(data)) } else { self.link!.typed += data }
    }

    func receive(_ data: Data) {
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
        show(data)
    }

    /// Without taking it for what a command printed.
    private func show(_ data: Data) {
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
            command!.text = typed
            typed = nil
            ran(command!)
            changed()
        // An empty line at the prompt also says it ended.
        case .commandEnded(let code):
            guard isInCommand else { return }
            endCommand(code)
            happened(.ended(code, seconds: command!.seconds))
        case .said(let words):
            // Only at a prompt, before anything here could print one of its own.
            if key == nil, words.command == nil, isRemote, isSetUp { key = words.key }
            guard words.key == key else { typed = nil; return }
            saysCommands = true
            if let command = words.command { typed = command.isEmpty ? nil : command } else {
                said = (words.folder.flatMap { $0.hasPrefix("/") ? Safety.plain($0, most: 1000) : nil }, words.branch.flatMap { $0.isEmpty ? nil : Safety.line($0, most: 100) })
            }
        case .prompt:
            showsPrompt = true
            // Another shell inside this one, such as over SSH. The command goes on, but there's no telling where it ends.
            if isInCommand { command = nil }
            if programStatus != nil { programStatus = nil; workingSince = nil; changed() }
        case .bell:
            // At a prompt it's only the shell's answer to a key.
            if !hasMarks || isInCommand { happened(.rang) }
        case .message(let words): happened(.asked(words))
        case .statusQuestion(let ending): if Self.answersStatus { put(Data("\u{1b}]7501;?\(ending)".utf8)) }
        case .status(let status): heed(status)
        }
        if output != nil, let mark = Self.mark(signal, command) { marked?(mark) }
    }

    private func endCommand(_ code: Int32?) {
        command?.ended = Date()
        command?.code = code
        commandsEnded += 1
        ran(command!)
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
        exitCode = code
        if let link, link.end == nil, made != nil || isKept && code == 255 {
            // Trying forever where it's refused could lock you out there.
            let words = String(decoding: link.words, as: UTF8.self)
            if !["Permission denied", "verification failed", "HAS CHANGED"].contains(where: words.contains) { return reconnect() }
            if !link.showsWords { receive(link.words) }
        }
        isRetrying = false
        (command, programStatus) = (nil, nil)
        for index in notes.steps.indices where notes.steps[index].status == .running { notes.steps[index].status = .ran }
        ended(code)
        changed()
    }

    /// Says how it ended, in the terminal, for one that stays open.
    func sayEnded() {
        let words = link?.end?.contains("detached") == true ? "This terminal was opened in another Umbra. Press Return to bring it back here." : program != nil ? "That didn't work. Press Return to try again, or close this tab." : isRemote ? "Disconnected from \(title). Press Return to connect again." : "The shell ended (\(exitCode ?? 0)). Press Return to start another."
        say(words)
    }

    private func say(_ words: String) {
        // Out of any full-screen program's screen and colors first. Leaving goes back to the saved place, so save this one.
        (newlines, received, lastOutput) = (newlines + 2, received + words.utf8.count, Date())
        show(Data("\u{1b}7\u{1b}[?1049l\u{1b}[?25h\u{1b}[0m\r\n\u{1b}[2m\(words)\u{1b}[0m\r\n".utf8))
    }

    /// What you type.
    public func send(_ data: Data) {
        guard pty != nil else {
            if exitCode != nil, data.contains(13) { start(columns: grid.columns, rows: grid.rows, again: isRetrying) }
            return
        }
        lastIsAIs = false
        put(data)
    }

    public func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0, (columns, rows) != grid else { return }
        grid = (columns, rows)
        pty?.resize(columns: columns, rows: rows)
        if link?.isAttached == true { pty?.send(Lasting.size(columns, rows)) }
        screen?.resize(columns: columns, rows: rows)
    }

    /// Whether it went wrong, rather than being left. A shell's code alone doesn't say: it's the last command's.
    var failed: Bool { link?.end?.isEmpty == false || isRemote && exitCode == 255 || exitCode != 0 && Date().timeIntervalSince(started) < 2 }

    public func hangUp() { (ended, isRetrying, made) = ({ _ in }, false, nil); pty?.hangUp() }

    public var isRunning: Bool { pty != nil }
    /// Reopened with your tabs. Its shell starts when you first look at it.
    public var isUnopened: Bool { pty == nil && exitCode == nil }
    /// A program you'd lose by closing this.
    public var isBusy: Bool { pty.map { isRemote || program != nil || $0.isAtPrompt == false } ?? false }
    var folder: String? { if case .local(let start) = place { folderNow ?? lastFolder ?? start } else { nil } }
    func keepFolder() { if !isRemote, let now = folderNow { lastFolder = now } }
    /// Until its first words, the shell may still be in Umbra's own folder.
    private var folderNow: String? { lastOutput == .distantPast ? nil : pty?.folder }
    /// Also on another computer, if its shell says.
    var whereabouts: (folder: String?, branch: String?) { isRemote ? said : (folder, nil) }
    /// Something an AI started, rather than you.
    /// Whether an AI typed the last thing here.
    private var lastIsAIs = false
    var isAIsCommand: Bool { notes.steps.contains { $0.status == .running && $0.byAI } }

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
        // Set up by an older Umbra, it doesn't say what's typed. Set up by another, it isn't trusted yet.
        if isRunning, hasMarks, isRemote, wantsCommands, !saysCommands { return true }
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
        lost = nil
        isShared = true
        let screen = Screen(columns: grid.columns, rows: grid.rows)
        screen.feed(recent)
        self.screen = screen
        changed()
    }

    /// From here on for that one only, on Recommend.
    func attach(_ one: Attached) {
        if isShared { stopSharing() }
        share()
        attached = isShared ? one : nil
        changed()
    }
    /// The same answer for a stranger as for a terminal that isn't shared.
    func mayUse(_ key: String?) -> Bool { isShared && (attached == nil || attached?.key == key) }

    /// Takes it all back, and interrupts anything the AI started.
    public func stopSharing() {
        // A step can count as over before a slow start, so what's still running counts too.
        if isAIsCommand || lastIsAIs && state == .running { put(Data([3])) }
        lastIsAIs = false
        isShared = false
        (attached, lost) = (nil, nil)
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
        guard pty != nil else { throw RunProblem.ended }
        if state == .waitingForPassword { throw RunProblem.password }
        if state == .running && !anyway { throw RunProblem.busy }
        lastSent = Date()
        lastIsAIs = false
        // Clears a half-typed line, so the two don't run together.
        put(Data((state == .running ? "" : "\u{15}").utf8) + Data(line.utf8) + Data([13]))
    }

    /// The Run button, or the AI where you allow it.
    public func run(step id: String, byAI: Bool = false, anyway: Bool = false) throws {
        guard let index = notes.steps.firstIndex(where: { $0.id == id }) else { throw Problem("That step isn't in the notes any more.") }
        try type(notes.steps[index].command, anyway: anyway)
        for other in notes.steps.indices where notes.steps[other].status == .running { notes.steps[other].status = .ran }
        notes.steps[index].status = .running
        notes.steps[index].byAI = byAI
        lastIsAIs = byAI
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
        suggestedBy = nil
        changed()
    }

    func suggest(_ new: Suggestion) {
        notes = Notes(steps: new.steps, changed: Date())
        suggestedBy = new.from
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
