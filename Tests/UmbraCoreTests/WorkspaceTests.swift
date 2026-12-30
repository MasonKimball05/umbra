import Foundation
import Testing
@testable import UmbraCore

@MainActor final class FakeWindow: WorkspaceWindow {
    var theme = Theme.all[0]
    var asked: [String] = [], says = true, closed = false
    func workspaceChanged() {}
    func showFind() {}
    func showSettings(_ page: SettingsPage?) { shown.append("settings \(page?.rawValue ?? "")") }
    func edit(host: SavedHost?) {}
    func edit(snippet: Snippet?) {}
    func tell(_ title: String, _ words: String) { told.append(title) }
    func confirm(_ title: String, _ words: String, yes: String, then: @escaping @MainActor () -> Void) { asked.append(title); if says { then() } }
    func closeWindow() { closed = true }
    func choose(_ title: String, _ words: String, _ buttons: [String], then: @escaping @MainActor (Int) -> Void) { asked.append(title); then(answer) }
    func open(_ page: String) { opened = page }
    var schemes: Set<String> = [], selection: String?
    func opens(scheme: String) -> Bool { schemes.contains(scheme) }
    var isInFront = false, notices: [Notice] = [], copied = "", told: [String] = []
    func notify(_ notice: Notice) { notices.append(notice) }
    func forget(notice session: String) { notices.removeAll { $0.session == session } }
    func copy(_ text: String) { copied = text }
    func jump(_ step: Int) {}
    func openNotes() { shown.append("notes") }
    var answer = 0, opened = "", shown: [String] = [], file: String?
    func open(folder: String) { opened = folder }
    func showUpdate() { shown.append("update") }
    func showNews() { shown.append("news") }
    func showWebApps() { shown.append("web apps") }
    func showRuns() { shown.append("runs") }
    var typed: String?
    func askText(_ title: String, _ words: String, _ start: String, then: @escaping @MainActor (String) -> Void) { asked.append(title); if let typed { then(typed) } }
    func showFeedback(crashed: Bool) { shown.append(crashed ? "crash" : "feedback") }
    func pickFile(saving name: String?, in folder: String, then: @escaping @MainActor (String) -> Void) { if let file { then(file) } }
}

/// These share one folder of settings, so they take turns.
@MainActor @Suite(.serialized) struct WorkspaceTests {
    init() throws {
        let home = NSTemporaryDirectory() + "umbra-ws-\(getpid())"
        try? FileManager.default.removeItem(atPath: home)
        setenv("UMBRA_HOME", home, 1)
        setenv("SHELL", "/bin/sh", 1)
        // sh reads this, so the prompt is the same everywhere.
        setenv("PS1", "$ ", 1)
    }

    private func soon(_ seconds: Double = 8, _ test: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return true }; try await Task.sleep(for: .milliseconds(30)) }
        return test()
    }

    @Test func splitting() {
        var split = Split.one("a").splitting("a", .sideBySide, with: "b").splitting("b", .stacked, with: "c")
        #expect(split == .two(.sideBySide, .one("a"), .two(.stacked, .one("b"), .one("c"))))
        split = split.removing("b")!
        #expect(split == .two(.sideBySide, .one("a"), .one("c")))
        #expect(split.removing("a")?.removing("c") == nil)
    }

    @Test func tabsComeBackWhereTheyWere() async throws {
        let first = Workspace()
        let session = first.newTab(.local(folder: "/usr"))
        session.start(columns: 80, rows: 24)
        session.customTitle = "Work"
        first.split(.stacked)
        first.newTab(.ssh(SSHTarget(address: "mini"), name: "mini", command: ""))
        session.send(Data("cd /usr/bin\r".utf8))
        #expect(try await soon { session.folder == "/usr/bin" })
        first.saveTabs()
        first.end()
        let second = Workspace()
        second.begin()
        defer { second.end() }
        #expect(second.tabs.count == 2)
        let back = second.tabs[0].split!.sessions.map { second.sessions[$0]! }
        #expect(back.count == 2 && back[0].place == .local(folder: "/usr/bin") && back[0].customTitle == "Work")
        #expect(second.sessions[second.tabs[1].focused]!.title == "mini")
    }

    @Test func closingAsksWhenSomethingRuns() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        let session = workspace.newTab()
        session.start(columns: 80, rows: 24)
        #expect(try await soon { session.state == .atPrompt })
        session.send(Data("sleep 30\r".utf8))
        #expect(try await soon { session.isBusy })
        window.says = false
        workspace.close()
        #expect(window.asked.count == 1 && workspace.tabs.count == 1)
        window.says = true
        workspace.close()
        #expect(workspace.tabs.isEmpty && window.closed)
    }

    @Test func leavingClosesAndFailingStays() async throws {
        let workspace = Workspace()
        let bad = workspace.newTab(), good = workspace.newTab()
        for session in [bad, good] { session.start(columns: 80, rows: 24) }
        good.send(Data("exit 0\r".utf8))
        bad.send(Data("exit 4\r".utf8))
        #expect(try await soon { workspace.tabs.count == 1 && bad.exitCode == 4 })
        bad.send(Data("\r".utf8))
        #expect(bad.isRunning)
        workspace.end()
    }

    @Test func settingsThatCantBeReadAreKept() throws {
        try Folder.prepare()
        let file = Folder.data.appendingPathComponent("hosts.json")
        try Data("{oops".utf8).write(to: file)
        try Data(#"{"fontSize":900,"darkTheme":"Nord","appearance":"plaid"}"#.utf8).write(to: Folder.data.appendingPathComponent("settings.json"))
        let workspace = Workspace()
        #expect(workspace.settings.darkTheme == "Nord" && workspace.settings.fontSize == 40 && workspace.settings.appearance == .system)
        try workspace.save(SavedHost(name: "", address: "mini"))
        #expect(workspace.hosts.map(\.name) == ["mini"])
        #expect(throws: Problem.self) { try workspace.save(SavedHost(name: "x", address: "-oBad")) }
        let kept = try FileManager.default.contentsOfDirectory(atPath: Folder.data.path).filter { $0.contains("unreadable") }
        #expect(kept.count == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func thePaletteFindsThings() {
        let workspace = Workspace()
        #expect(workspace.actions("nt").first?.title == "New Tab")
        #expect(workspace.actions("theme umb").first?.title == "Theme: Umbra")
        #expect(workspace.actions("me@mini").first?.title == "Connect to me@mini")
        #expect(workspace.actions("zzzz").isEmpty)
        let window = FakeWindow()
        workspace.window = window
        let light = Theme.named("Corona")!
        workspace.use(light)
        #expect(workspace.settings.theme(systemIsDark: true).name == "Corona")
    }

    // MARK: AI

    /// As an AI would, through the socket and off the window's thread.
    private func ask(_ bridge: MCPBridge, _ tool: String, _ arguments: JSON = [:]) async throws -> (String, Bool) {
        try await withCheckedThrowingContinuation { done in
            Thread.detachNewThread {
                guard case .success(let result) = bridge.callForTests(["name": .string(tool), "arguments": arguments]) else { return done.resume(throwing: Problem("no answer")) }
                done.resume(returning: (result["content"].array?.first?["text"].string ?? "", result["isError"].bool ?? true))
            }
        }
    }

    @Test func anAIRecommendsAndYouRun() async throws {
        let workspace = Workspace()
        workspace.settings.restoresTabs = false
        workspace.begin()
        defer { workspace.end() }
        #expect(workspace.aiProblem == nil)
        let bridge = MCPBridge(output: -1)
        let private_ = workspace.session!
        #expect(try await ask(bridge, "list_sessions").0.contains("no sessions"))
        #expect(try await ask(bridge, "read_output", ["session": .string(private_.id)]).1, "a private terminal can't be read")

        let opened = try await ask(bridge, "open_session", ["title": "Build", "folder": "/usr"])
        #expect(!opened.1 && opened.0.contains("mode recommend"))
        let session = try #require(workspace.sessions.values.first { $0.openedBy != nil })
        let id = JSON.string(session.id)
        #expect(workspace.session === private_, "it doesn't take over the window")

        let steps: JSON = [["id": "1", "command": "pwd; echo password=hunter2secret", "why": "Look"], ["id": "2", "command": "rm -rf build"]]
        #expect(try await ask(bridge, "set_notes", ["session": id, "summary": "Start\u{1b}[2J here", "steps": steps]).1 == false)
        #expect(session.notes.summary == "Start[2J here" && session.notes.steps.map(\.risk) == [nil, "Deletes files"])
        let bad = try await ask(bridge, "set_notes", ["session": id, "steps": [["id": "1", "command": "ls\nrm x"]]])
        #expect(bad.1 && session.notes.steps.count == 2, "a hidden second line is refused and the notes stay")
        let refused = try await ask(bridge, "run_command", ["session": id, "command": "touch /tmp/nope"])
        #expect(refused.1 && refused.0.contains("recommend") && session.notes.steps.count == 2)

        // You press Run while it waits.
        #expect(try await soon { session.state == .atPrompt })
        async let waiting = ask(bridge, "wait_for_output", ["session": id, "seconds": 10])
        try await Task.sleep(for: .milliseconds(300))
        try session.run(step: "1")
        let seen = try await waiting
        #expect(!seen.1 && seen.0.contains("/usr") && seen.0.contains("password=[hidden]") && !seen.0.contains("hunter2"), "\(seen.0)")
        #expect(try await soon { session.notes.steps[0].status == .ran && !session.notes.steps[0].byAI })

        // Revising keeps what happened.
        _ = try await ask(bridge, "set_notes", ["session": id, "steps": [["id": "1", "command": "pwd; echo password=hunter2secret"], ["id": "3", "command": "ls"]]])
        #expect(session.notes.steps.map(\.status) == [.ran, .todo])

        session.stopSharing()
        #expect(try await ask(bridge, "read_output", ["session": id]).1)
    }

    @Test func anAIRunsOnlyWhereYouSayAndNeverIntoPasswords() async throws {
        let workspace = Workspace()
        workspace.settings.restoresTabs = false
        workspace.begin()
        defer { workspace.end() }
        let bridge = MCPBridge(output: -1)
        let session = workspace.session!
        session.start(columns: 80, rows: 24)
        #expect(try await soon { session.state == .atPrompt })
        session.send(Data("echo before\r".utf8))
        try await Task.sleep(for: .milliseconds(300))
        session.share()
        session.mode = .run
        let id = JSON.string(session.id)
        #expect(try await ask(bridge, "read_output", ["session": id]).0.contains("before"), "sharing includes the history")
        let ran = try await ask(bridge, "run_command", ["session": id, "command": "echo $((40+2))"])
        #expect(!ran.1, "\(ran.0) \(session.state) \(session.read(from: nil, most: 900).text)")
        let seen = try await ask(bridge, "wait_for_output", ["session": id, "seconds": 10])
        #expect(seen.0.contains("42") && session.notes.steps.count == 1 && session.notes.steps[0].byAI)

        #expect(try await ask(bridge, "run_command", ["session": id, "command": "sleep 20"]).1 == false)
        #expect(try await soon { session.state == .running })
        #expect(try await ask(bridge, "run_command", ["session": id, "command": "echo x"]).1, "not into a running program")
        session.stopSharing()
        #expect(try await soon { session.state == .atPrompt }, "stopping interrupts what the AI started")
        #expect(session.mode == .recommend)

        session.share()
        session.mode = .run
        session.send(Data("stty -echo; read x; stty echo\r".utf8))
        #expect(try await soon { session.state == .waitingForPassword })
        #expect(try await ask(bridge, "run_command", ["session": id, "command": "echo x"]).1, "not into a password")
    }

    @Test func withUmbraClosedTheAIIsTold() async throws {
        let (words, isError) = try await ask(MCPBridge(output: -1), "list_sessions")
        #expect(isError && words.contains("isn't open"))
    }

    @Test func theProtocol() throws {
        let bridge = MCPBridge(output: -1)
        guard case .success(let hello) = bridge.handle("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code"]]) else { throw Problem("refused") }
        #expect(hello["protocolVersion"].string == "2025-06-18" && hello["serverInfo"]["name"].string == "umbra")
        guard case .success(let tools) = bridge.handle("tools/list", .null) else { throw Problem("refused") }
        #expect(tools["tools"].array?.count == 6)
        if case .success = bridge.handle("resources/list", .null) { Issue.record("not offered") }
        #expect(!AITools.names.contains { $0.contains("mode") || $0.contains("share") })
    }

    @Test func aNewVersionWaitsToBePressed() throws {
        let workspace = Workspace(), window = FakeWindow(), updater = workspace.updater
        workspace.window = window
        let new = Release(version: "9.1.0", changes: ["Faster"], file: URL(string: Updates.place)!, name: "x", digest: "")
        updater.heard(.failure(Problem("Offline")), asked: false)
        #expect(updater.state == .idle && updater.button == nil)
        updater.heard(.failure(Problem("Offline")), asked: true)
        #expect(updater.words == "Offline")
        updater.heard(.success(nil), asked: true)
        #expect(updater.state == .latest && updater.button == nil)
        updater.heard(.success(new), asked: false)
        #expect(updater.button == "Update" && window.asked.isEmpty)
        updater.show()
        #expect(window.shown == ["update"] && updater.release == new)
        // This copy is a test, so it can't install one.
        updater.install()
        #expect(window.told == ["Umbra can't install this itself"] && updater.state == .found(new))
        updater.skip()
        #expect(updater.button == nil && workspace.settings.skippedUpdate == "9.1.0")
        updater.heard(.success(new), asked: false)
        #expect(updater.button == nil)
        updater.heard(.success(new), asked: true)
        #expect(updater.button == "Update")
    }

    @Test func anUpdateSaysWhereItIs() async throws {
        let workspace = Workspace(), window = FakeWindow(), updater = workspace.updater
        workspace.window = window
        defer { workspace.end() }
        workspace.newTab()
        let new = Release(version: "9.1.0", changes: ["Faster"], file: URL(string: Updates.place)!, name: "x", digest: "")
        #expect(updater.steps.isEmpty && !updater.showsBar && updater.light == .none && updater.actions.map(\.title) == ["Check Now"])
        updater.heard(.success(nil), asked: true)
        #expect(updater.light == .good && updater.detail.contains("Checked today at "))
        updater.heard(.success(new), asked: true)
        #expect(updater.light == .new && updater.actions.map(\.title) == ["Update…"] && !updater.showsBar)

        // One that comes by itself has no bar.
        updater.install(["/bin/sh", "-c", "sleep 0.3; exit 1"], new)
        #expect(updater.hasBar && !updater.showsBar && updater.fraction == nil)
        updater.isAsked = true
        #expect(updater.showsBar && updater.topButton == nil && updater.button == "Updating…" && updater.actions.map(\.title) == ["Show the Tab"])
        updater.hideBar()
        #expect(!updater.showsBar && updater.topButton == "Updating…")
        // It didn't work: it says so, and points at its tab.
        workspace.session!.start(columns: 80, rows: 24)
        #expect(try await soon { updater.light == .bad })
        #expect(updater.showsBar && updater.steps.contains { $0.state == .failed } && updater.button == "Update" && updater.actions.map(\.title) == ["Show the Tab"])
        let tab = workspace.session!.id
        workspace.newTab()
        updater.install()
        #expect(workspace.session?.id == tab && window.shown.isEmpty)
        // A daily look doesn't take it away.
        updater.check(asked: false)
        #expect(updater.light == .bad)
        workspace.close()
        #expect(updater.state == .found(new) && !updater.hasTab && updater.steps.isEmpty)

        updater.install(["/bin/sh", "-c", "exit 0"], new)
        workspace.session!.start(columns: 80, rows: 24)
        #expect(try await soon { updater.state == .installed(new) })
        #expect(updater.light == .yours && !updater.isMoving && updater.steps.last?.state == .yours && updater.steps.dropLast().allSatisfy { $0.state == .done } && updater.actions.map(\.title) == ["Restart Now"])
        #expect(Updater.steps(1, .failed).map(\.spoken).prefix(2) == ["Download: done", "Check: didn't work"] && Updater.steps(0, .paused)[1].state == .waiting)
    }

    @Test func settingsHasPages() {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        #expect(Set(SettingsPage.allCases.map(\.title)).count == SettingsPage.allCases.count)
        for page in SettingsPage.allCases {
            let found = workspace.actions("Settings: \(page.title)")
            #expect(found.first?.title == "Settings: \(page.title)")
            found.first?.run()
        }
        #expect(window.shown == SettingsPage.allCases.map { "settings \($0.rawValue)" })
    }

    @Test func theInstallerHasItsOwnTab() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        workspace.newTab()
        var worked: [Bool] = [], closed = false
        func run(_ script: String) -> Session { workspace.runInstaller(["/bin/sh", "-c", script], title: "Updating Umbra") { worked.append($0) } closed: { closed = true }; return workspace.session! }
        let bad = run("sleep 0.2; exit 100")
        bad.start(columns: 80, rows: 24)
        #expect(bad.isBusy)
        #expect(try await soon { worked == [false] } && workspace.tabs.count == 2 && !closed)
        workspace.saveTabs()
        #expect(try String(contentsOf: Folder.data.appendingPathComponent("tabs.json"), encoding: .utf8).components(separatedBy: "local").count == 2)
        workspace.close()
        #expect(closed && workspace.tabs.count == 1)
        closed = false
        let good = run("exit 0")
        workspace.close(tab: 0)
        good.start(columns: 80, rows: 24)
        #expect(try await soon { worked == [false, true] } && workspace.tabs.count == 1 && !closed && !window.closed)
    }

    @Test func savedTabsComeBackFromBeforeAndAfterTerminalsLasted() async throws {
        let file = Folder.data.appendingPathComponent("tabs.json"), place = #"{"ssh":{"_0":{"address":"nowhere.invalid","user":""},"name":"There","command":""}}"#
        try FileManager.default.createDirectory(at: Folder.data, withIntermediateDirectories: true)
        try Data(#"[{"root":{"one":{"_0":\#(place),"_1":"Old"}}},{"root":{"one":{"_0":\#(place),"_1":"New","_2":"umbra-abc"}}}]"#.utf8).write(to: file)
        let workspace = Workspace()
        workspace.begin()
        defer { workspace.end(); try? FileManager.default.removeItem(at: file) }
        #expect(workspace.tabs.count == 2)
        let sessions = workspace.sessions.values.sorted { $0.customTitle > $1.customTitle }
        #expect(sessions.map(\.lasting) == [nil, "umbra-abc"] && sessions.map(\.isKept) == [false, true])
        workspace.saveTabs()
        #expect(try String(contentsOf: file, encoding: .utf8).contains("umbra-abc"))
    }

    @Test func howItEndedIsSaidLast() async throws {
        for script in ["echo one; echo two; exit 3", "echo one; printf '\\033[?1049hfull screen'; exit 3"] {
            let workspace = Workspace()
            defer { workspace.end() }
            workspace.newTab()
            workspace.runInstaller(["/bin/sh", "-c", script], title: "x") { _ in } closed: {}
            let session = workspace.session!
            session.share()
            #expect(!session.isShared)
            let screen = Screen(columns: 80, rows: 24)
            session.output = { screen.feed($0) }
            session.start(columns: 80, rows: 24)
            #expect(try await soon { screen.read(from: 0, most: 5000).text.contains("didn't work") })
            let lines = screen.read(from: 0, most: 5000).text.split(separator: "\n").map(String.init)
            #expect(lines.first == "one" && lines.last?.hasPrefix("That didn't work") == true, "\(lines)")
        }
    }
}

extension WorkspaceTests {
    #if os(macOS)
    static let shell = "/bin/zsh"
    #else
    static let shell = "/bin/bash"
    #endif

    /// A home with settings files of its own, which the shell must read as it always does.
    private func home() throws -> String {
        let home = NSTemporaryDirectory() + "umbra-home-\(getpid())"
        try? FileManager.default.removeItem(atPath: home)
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        for (name, text) in [
            ".zshenv": "ORDER=zshenv\n", ".zprofile": "ORDER+=,zprofile\n", ".zlogin": "ORDER+=,zlogin\n",
            ".zshrc": "ORDER+=,zshrc\nPS1='$ '\nmine() { SEEN=$?; }\nprecmd_functions+=(mine)\n",
            ".bash_profile": "ORDER=bash_profile\n. ~/.bashrc\n", ".bashrc": "ORDER+=,bashrc\nPS1='$ '\nmine() { SEEN=$?; }\nPROMPT_COMMAND=\"mine; $PROMPT_COMMAND\"\n",
        ] { try text.write(toFile: home + "/" + name, atomically: true, encoding: .utf8) }
        setenv("HOME", home, 1)
        setenv("SHELL", Self.shell, 1)
        return home
    }

    @Test func shellSaysWhereCommandsStartAndEnd() async throws {
        let old = ProcessInfo.processInfo.environment["HOME"]!
        defer { setenv("HOME", old, 1); setenv("SHELL", "/bin/sh", 1) }
        _ = try home()
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        let session = workspace.newTab()
        var marks: [CommandMark] = []
        session.marked = { marks.append($0) }
        session.output = { _ in }
        session.start(columns: 80, rows: 24)
        #expect(try await soon { marks == [.prompt] })
        session.send(Data("printf 'one\\ntwo'\r".utf8))
        #expect(try await soon { session.command?.code == 0 })
        // Without zsh's mark for an unfinished line.
        #expect(session.lastOutputText(hidesSecrets: false) == "one\ntwo")
        session.send(Data("\r(exit 7)\r".utf8))
        #expect(try await soon { session.command?.code == 7 && session.commandsEnded == 2 })
        // Yours still ran, in order, and saw the right result.
        session.send(Data("echo \"$SEEN $ORDER [$UMBRA_SHELL$UMBRA_ZDOTDIR$ZDOTDIR] $(env | grep -c PROMPT_COMMAND)\"\r".utf8))
        #expect(try await soon { session.commandsEnded == 3 })
        #if os(macOS)
        #expect(session.lastOutputText(hidesSecrets: false) == "7 zshenv,zprofile,zshrc,zlogin [] 0")
        #else
        #expect(session.lastOutputText(hidesSecrets: false) == "7 bash_profile,bashrc [] 0")
        #endif
        workspace.copyLastOutput()
        #expect(window.copied.hasPrefix("7 "))
        session.hangUp()
    }

    #if os(Linux)
    @Test func setupHelpsWhenBashrcDropsUmbrasPart() async throws {
        let old = ProcessInfo.processInfo.environment["HOME"]!
        defer { setenv("HOME", old, 1); setenv("SHELL", "/bin/sh", 1) }
        let place = try home()
        try "PROMPT_COMMAND='MINE=$?'\n".write(toFile: place + "/.bashrc", atomically: true, encoding: .utf8)
        try ". ~/.bashrc\n".write(toFile: place + "/.bash_profile", atomically: true, encoding: .utf8)
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        for isSetUp in [false, true] {
            let session = workspace.newTab()
            session.output = { _ in }
            session.start(columns: 80, rows: 24)
            #expect(try await soon { session.state == .atPrompt && session.quiet > 0.3 })
            #expect(try await soon { session.canSetUp != isSetUp })
            if !isSetUp { try session.type(ShellHook.remote) }
            #expect(try await soon { !session.canSetUp && session.state == .atPrompt })
            session.send(Data("(exit 5)\r".utf8))
            #expect(try await soon { session.command?.code == 5 })
            session.send(Data("echo $MINE\r".utf8))
            #expect(try await soon { session.lastOutputText(hidesSecrets: false) == "5" })
            session.hangUp()
        }
    }
    #endif

    @Test func anAISeesEachResult() async throws {
        let old = ProcessInfo.processInfo.environment["HOME"]!
        defer { setenv("HOME", old, 1); setenv("SHELL", "/bin/sh", 1) }
        _ = try home()
        let workspace = Workspace()
        workspace.settings.restoresTabs = false
        workspace.begin()
        defer { workspace.end(); workspace.settings.restoresTabs = true }
        let session = try workspace.openForAI(title: "Test", folder: nil, by: "Test")
        session.start(columns: 80, rows: 24)
        session.mode = .run
        #expect(try await soon { session.state == .atPrompt && session.quiet > 0.3 })
        let bridge = MCPBridge(output: -1), id = JSON.string(session.id)
        _ = try await ask(bridge, "run_command", ["session": id, "command": "echo first"])
        #expect(try await ask(bridge, "wait_for_output", ["session": id, "seconds": 8]).0.contains("latest command worked"))
        _ = try await ask(bridge, "run_command", ["session": id, "command": "sleep 1; echo password=abcdefgh; (exit 3)"])
        let begun = Date()
        let (said, _) = try await ask(bridge, "wait_for_output", ["session": id, "seconds": 8])
        #expect(said.contains("latest command failed (code 3)") && said.contains("exit code 3") && Date().timeIntervalSince(begun) < 3)
        let (last, _) = try await ask(bridge, "read_output", ["session": id, "last_command": true])
        #expect(last.contains("\npassword=[hidden]\n</") && !last.contains("first"))
        #expect(session.notes.steps.map(\.code) == [0, 3])
    }

    @Test func tellsOnlyWhenYoureElsewhere() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        let session = workspace.newTab(), tab = workspace.tab!
        workspace.heed(.ended(0, seconds: 3), in: session)
        #expect(window.notices.isEmpty && session.attention == nil)
        workspace.heed(.ended(0, seconds: 75), in: session)
        #expect(window.notices.last?.words.hasSuffix("after 1 min 15 s") == true && workspace.attention(tab) == .finished)
        workspace.heed(.ended(2, seconds: 12), in: session)
        #expect(window.notices.last?.title == "A command failed" && session.attention == .failed && workspace.status(tab).words == "Failed")
        window.isInFront = true
        workspace.looked()
        #expect(session.attention == nil && window.notices.isEmpty)
        workspace.heed(.ended(0, seconds: 75), in: session)
        workspace.heed(.asked("hello"), in: session)
        #expect(window.notices.isEmpty && session.attention == nil)
        // In another tab, even with the window in front.
        workspace.newTab()
        session.lastNotice = .distantPast
        workspace.heed(.asked("Pick one\u{202e}\u{7}\ntoken=abcdefgh12345"), in: session)
        #expect(window.notices.count == 1 && window.notices[0].title == "A terminal needs you")
        #expect(window.notices[0].words.hasSuffix("says: Pick one token=[hidden]"))
        for _ in 0..<50 { workspace.heed(.asked("again"), in: session); workspace.heed(.rang, in: session) }
        #expect(window.notices.count == 1)
        workspace.settings.tellsWhenNeeded = false
        session.lastNotice = .distantPast
        workspace.heed(.asked("off"), in: session)
        #expect(window.notices.count == 1 && session.attention == .waiting)
        workspace.settings.tellsWhenNeeded = true
    }

    @Test func aShellThatSaysNothingStillFinishes() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        workspace.settings.longCommand = 1
        defer { workspace.settings.longCommand = 10 }
        let session = workspace.newTab()
        session.start(columns: 80, rows: 24)
        #expect(try await soon { session.watch(); return session.state == .atPrompt })
        session.send(Data("sleep 1.4\r".utf8))
        #expect(try await soon { session.watch(); return session.attention == .finished })
        #expect(!session.hasMarks && window.notices.count == 1 && session.lastOutputText(hidesSecrets: false) == nil)
        session.hangUp()
    }
}
