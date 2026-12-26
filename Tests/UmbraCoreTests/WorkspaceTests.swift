import Foundation
import Testing
@testable import UmbraCore

@MainActor private final class FakeWindow: WorkspaceWindow {
    var theme = Theme.all[0]
    var asked: [String] = [], says = true, closed = false
    func workspaceChanged() {}
    func showFind() {}
    func showSettings() {}
    func edit(host: SavedHost?) {}
    func edit(snippet: Snippet?) {}
    func tell(_ title: String, _ words: String) {}
    func confirm(_ title: String, _ words: String, yes: String, then: @escaping @MainActor () -> Void) { asked.append(title); if says { then() } }
    func closeWindow() { closed = true }
    func choose(_ title: String, _ words: String, _ buttons: [String], then: @escaping @MainActor (Int) -> Void) { asked.append(title); then(answer) }
    func open(_ page: String) { opened = page }
    var answer = 0, opened = ""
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
        // This copy is a test, so it can only show where to get the new one.
        updater.show()
        #expect(window.asked == ["Umbra 9.1.0 is available"] && window.opened == new.page)
        window.answer = 2
        updater.show()
        #expect(updater.button == "Update")
        window.answer = 1
        updater.show()
        #expect(updater.button == nil && workspace.settings.skippedUpdate == "9.1.0")
        updater.heard(.success(new), asked: false)
        #expect(updater.button == nil)
        updater.heard(.success(new), asked: true)
        #expect(updater.button == "Update")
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
