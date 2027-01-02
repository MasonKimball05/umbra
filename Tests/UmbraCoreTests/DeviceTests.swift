import CPty
import Foundation
import Testing
@testable import UmbraCore

private let server = ["/usr/libexec/sftp-server", "/usr/lib/openssh/sftp-server"].first { FileManager.default.isExecutableFile(atPath: $0) }

@Suite final class TextFileTests {
    let root = NSTemporaryDirectory() + "umbra-text-" + UUID().uuidString
    init() throws { try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(atPath: root) }

    @Test(arguments: ["plain\nlines\n", "no end", "", "a\r\nb\r\n", "mixed\r\nand\nnot\n", "\u{FEFF}marked\r\n", "été 日本 👩‍🚀 e\u{301}\n", "\n\n\n"]) func nothingElseChanges(text: String) throws {
        let data = Data(text.utf8), file = try TextFile(data, name: "x")
        #expect(file.data(file.text) == data)
    }

    @Test func windowsLinesStayWindows() throws {
        let file = try TextFile(Data("a\r\nb\r\n".utf8), name: "x")
        #expect(file.text == "a\nb\n")
        #expect(file.data("a\nnew\nb\r\n") == Data("a\r\nnew\r\nb\r\n".utf8))
    }

    @Test func whatIsntTextIsRefused() {
        #expect(throws: Problem.self) { try TextFile(Data([1, 0, 2]), name: "x") }
        #expect(throws: Problem.self) { try TextFile(Data([0xff, 0xfe, 0x41]), name: "x") }
    }

    private func files(_ isRemote: Bool) throws -> FileSystem { isRemote ? try RemoteFiles([server!], place: "there") { Problem($0) } : LocalFiles() }
    private func mode(_ path: String) -> UInt32? { try? LocalFiles().entry(path)?.permissions }
    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root).sorted() }

    @Test(.enabled(if: server != nil), arguments: [false, true]) func savingKeepsWhatTheFileIs(isRemote: Bool) throws {
        let files = try files(isRemote), path = root + "/run.sh", link = root + "/link"
        defer { (files as? RemoteFiles)?.stop() }
        try Data("old".utf8).write(to: URL(fileURLWithPath: path))
        chmod(path, 0o775)
        symlink("run.sh", link)
        try files.replace(link, with: Data("new and longer".utf8))
        #expect(FileManager.default.contents(atPath: path) == Data("new and longer".utf8))
        #expect(mode(path) == 0o775)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "run.sh")
        // Shorter, so nothing of the old one may be left at the end.
        try files.replace(path, with: Data("x".utf8))
        #expect(FileManager.default.contents(atPath: path) == Data("x".utf8))
        try files.replace(path, with: Data())
        #expect(FileManager.default.contents(atPath: path) == Data())
        #expect(try names() == ["link", "run.sh"])
    }

    @Test func aFileWithTwoNamesStaysOne() throws {
        try Data("old".utf8).write(to: URL(fileURLWithPath: root + "/a"))
        #expect(link(root + "/a", root + "/b") == 0)
        try LocalFiles().replace(root + "/a", with: Data("new".utf8))
        #expect(FileManager.default.contents(atPath: root + "/b") == Data("new".utf8))
        #expect(try names() == ["a", "b"])
    }

    @Test(.enabled(if: server != nil && getuid() != 0), arguments: [false, true]) func foldersAndFilesYouMayNotChange(isRemote: Bool) throws {
        let files = try files(isRemote), folder = root + "/closed", path = folder + "/a"
        defer { (files as? RemoteFiles)?.stop(); chmod(folder, 0o755) }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("old text".utf8).write(to: URL(fileURLWithPath: path))
        // No new file can be made there, but this one can be written.
        chmod(folder, 0o555)
        try files.replace(path, with: Data("new".utf8))
        #expect(FileManager.default.contents(atPath: path) == Data("new".utf8))
        chmod(path, 0o444)
        #expect(throws: Problem("a is read-only.")) { try files.replace(path, with: Data("no".utf8)) }
        #expect(FileManager.default.contents(atPath: path) == Data("new".utf8))
    }

    @Test func aFileThatsTooBigIsRefused() throws {
        try Data(repeating: 65, count: Int(TextFile.most) + 1).write(to: URL(fileURLWithPath: root + "/big"))
        #expect(throws: Problem.self) { try LocalFiles().contents(self.root + "/big") }
        #expect(throws: Problem.self) { try LocalFiles().contents(self.root) }
    }
}

@Suite struct ListenerTests {
    @Test func whatLinuxSays() {
        let all = Listener.read("""
        LISTEN 0 4096 127.0.0.53%lo:53 0.0.0.0:*
        LISTEN 0 128 0.0.0.0:22 0.0.0.0:*
        LISTEN 0 2048 0.0.0.0:8090 0.0.0.0:* users:(("python3",pid=12,fd=3),("python3",pid=9,fd=3))
        LISTEN 0 511 *:3000 *:* users:(("node",pid=1,fd=2))
        LISTEN 0 4096 100.64.0.1:443 0.0.0.0:*
        LISTEN 0 4096 [fd7a:115c::1]:8443 [::]:*
        LISTEN 0 4096 [::1]:631 [::]:*
        LISTEN 0 4096 100.64.0.1:8090 0.0.0.0:*
        umbra-done
        """)
        #expect(all == [Listener(port: 443, host: "100.64.0.1"), Listener(port: 631), Listener(port: 3000, program: "node"), Listener(port: 8090, program: "python3"), Listener(port: 8443, host: "fd7a:115c::1")])
    }

    @Test func whatAMacSays() {
        let all = Listener.read("""
        p501
        cControlCe
        f9
        n*:7000
        p77
        cGoogle\\x20Chrome
        f3
        n127.0.0.1:9222
        n[::1]:9222
        Active Internet connections (including servers)
        tcp4       0      0  127.0.0.1.8021         *.*                    LISTEN
        tcp46      0      0  *.7000                 *.*                    LISTEN
        tcp4       0      0  10.0.0.2.50123         1.2.3.4.443            ESTABLISHED
        umbra-done
        """)
        #expect(all == [Listener(port: 7000, program: "ControlCe"), Listener(port: 8021), Listener(port: 9222, program: "Google Chrome")])
        #expect(Listener.read("'if' is not recognized") == nil)
    }

    @Test func whatAnswers() {
        func read(_ text: String) -> WebAnswer { WebAnswer.read(Data(text.utf8)) }
        #expect(read("HTTP/1.1 200 OK\r\n\r\n<html><TITLE lang=en>\n Tom &amp; Co \u{1b}[31m\n</TITLE>") == .page(title: "Tom & Co [31m", isSecure: false))
        #expect(read("HTTP/1.0 400 Bad Request\r\n\r\nClient sent an HTTP request to an HTTPS server.") == .page(title: "", isSecure: true))
        #expect(WebAnswer.read(Data([0x15, 3, 1, 0, 2, 2, 70])) == .page(title: "", isSecure: true))
        #expect(read("-ERR unknown command") == .other)
    }

    @Test func theCommand() throws {
        let target = SSHTarget(address: "mini", user: "me", port: 2222)
        let argv = try SSH.forward(target, from: 8090, to: "fd7a::1", 443)
        #expect(argv.contains("127.0.0.1:8090:[fd7a::1]:443") && argv.last == "mini" && argv.contains("ExitOnForwardFailure=yes"))
        #expect(throws: Problem.self) { try SSH.forward(target, from: 0, to: "localhost", 80) }
        #expect(throws: Problem.self) { try SSH.forward(target, from: 1, to: "a:80 -oProxyCommand", 80) }
        #expect(throws: Problem.self) { try SSH.doing(SSHTarget(address: "-oProxyCommand=x"), "ls") }
        // As a shell there would read it.
        let sent = try SSH.doing(target, "printf %s \"it's $((1+1))\" 'a\\b'").last!
        let result = try Command.run(["/bin/sh", "-c", sent], seconds: 10)
        #expect(String(decoding: result.output, as: UTF8.self).hasSuffix("it's 2a\\b"))
    }
}

@MainActor @Suite struct QuietTests {
    private func soon(_ seconds: Double = 15, _ test: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return true }; try await Task.sleep(for: .milliseconds(30)) }
        return test()
    }

    @Test func plainText() {
        #expect(PlainText.read(Data("\u{1b}[1;31mred\u{1b}[0m\r\n10%\r50%\r100%\n\u{1b}]0;title\u{7}ok\u{202E}\tx\u{8}\n".utf8)) == "red\n100%\nok\tx")
    }

    @Test func aSnippetRuns() async throws {
        let runs = SnippetRuns {}, here = Machine(target: nil, name: "here", isOnline: true)
        runs.snippet = Snippet(name: "x", command: "echo out\necho err >&2\nexit 3")
        runs.run(on: [here])
        #expect(runs.isRunning)
        #expect(try await soon { !runs.isRunning })
        let result = try #require(runs.results.first)
        #expect(result.state == .ended(3) && result.text.contains("out") && result.text.contains("err"))
    }

    @Test func stoppingEndsWhatItStarted() async throws {
        let runs = SnippetRuns {}, here = Machine(target: nil, name: "here", isOnline: true), mark = NSTemporaryDirectory() + "umbra-stop-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: mark) }
        runs.snippet = Snippet(name: "x", command: "echo started; sleep 4; touch '\(mark)'")
        runs.run(on: [here])
        #expect(try await soon { runs.results[0].text.contains("started") })
        runs.stop()
        #expect(try await soon { runs.results[0].state == .stopped })
        try await Task.sleep(for: .seconds(4.5))
        #expect(!FileManager.default.fileExists(atPath: mark))
    }

    /// On the Mac, one held still for a moment was taken for ended, and then nothing could end it.
    @Test func stoppingOftenNeverGetsStuck() async throws {
        for turn in 0..<150 {
            let child = Child(["/bin/sleep", "30"])
            try child.run()
            if turn % 3 == 0 { usleep(UInt32(turn * 10)) }
            for signal in [SIGSTOP, SIGTERM, SIGCONT] { child.send(signal, all: true); if turn % 2 == 0 { usleep(300) } }
            #expect(try await soon { !child.isRunning })
            #expect(child.wait() == 128 + SIGTERM)
        }
    }

    @Test func aLotOfOutputIsCut() async throws {
        let runs = SnippetRuns {}, here = Machine(target: nil, name: "here", isOnline: true)
        runs.snippet = Snippet(name: "x", command: "i=0; while [ $i -lt 40000 ]; do echo \"line $i\"; i=$((i+1)); done")
        runs.run(on: [here])
        #expect(try await soon(30) { !runs.isRunning })
        #expect(runs.results[0].isCut && runs.results[0].text.count <= QuietCommand.most && runs.results[0].text.hasSuffix("line 39999"))
    }

    /// As ssh does. On Linux it used to keep every other program from being seen to end.
    @Test func aProgramThatClosesEverythingHoldsNobodyUp() throws {
        let long = Child(["/bin/bash", "-c", "for f in 3 4 5 6 7 8 9; do eval \"exec $f>&-\"; done; exec sleep 30"])
        try long.run()
        defer { long.send(SIGKILL) }
        Thread.sleep(forTimeInterval: 0.3)
        let result = try Command.run(["/bin/sh", "-c", "echo hi; exit 4"], seconds: 5)
        #expect(result.code == 4 && result.output == Data("hi\n".utf8) && long.isRunning)
        long.end()
        #expect(long.wait() == 128 + SIGTERM)
        #expect(throws: Problem.self) { try Child(["/no/such/program"]).run() }
    }

    @Test func aFreePort() {
        let one = cnet_free_port(0)
        #expect(one > 1023)
        // Tests running beside this one can take it in between, so once is enough.
        #expect((0..<20).contains { _ in let port = cnet_free_port(0); return cnet_free_port(port) == port })
        #expect(cnet_free_port(80) > 1023)
    }
}

/// Answers every caller with the same page.
private final class Page: @unchecked Sendable {
    private let port: Int, over = DispatchSemaphore(value: 0), lock = NSLock()
    private var isOver = false
    init?(_ port: Int, _ reply: String) {
        #if os(macOS)
        let kind = SOCK_STREAM
        #else
        let kind = Int32(SOCK_STREAM.rawValue)
        #endif
        let fd = socket(AF_INET, kind, 0)
        self.port = port
        var on: Int32 = 1, at = sockaddr_in()
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        at.sin_family = sa_family_t(AF_INET)
        at.sin_port = in_port_t(port).bigEndian
        at.sin_addr.s_addr = UInt32(0x7f000001).bigEndian
        let isBound = withUnsafePointer(to: &at) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard isBound == 0, listen(fd, 8) == 0 else { close(fd); return nil }
        Thread.detachNewThread { [self] in
            // Closed only here: closed from outside, its number could go to the next one's while this still answers.
            defer { close(fd); over.signal() }
            while true {
                let caller = accept(fd, nil, nil)
                guard caller >= 0 else { return }
                if lock.withLock({ isOver }) { close(caller); return }
                var buffer = [UInt8](repeating: 0, count: 4096)
                _ = read(caller, &buffer, 4096)
                _ = Data(reply.utf8).withUnsafeBytes { write(caller, $0.baseAddress!, $0.count) }
                close(caller)
            }
        }
    }
    func stop() {
        guard lock.withLock({ defer { isOver = true }; return !isOver }) else { return }
        // Calls it, so it sees that it's over.
        let call = cnet_connect(Int32(port), 1)
        if call >= 0 { close(call) }
        _ = over.wait(timeout: .now() + 3)
    }
}

/// They share Umbra's folder with the workspace's own tests, so they're part of those.
extension WorkspaceTests {
    func until(_ seconds: Double = 15, _ test: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return true }; try await Task.sleep(for: .milliseconds(30)) }
        return test()
    }

    @Test func aWebAppOpens() async throws {
        let mini = Machine(target: SSHTarget(address: "mini"), name: "mini", isOnline: true)
        var shown: [String] = [], page: Page?
        let apps = WebApps {} show: { shown.append($0) }
        // In ssh's place: something that stays, while the test answers at the port.
        apps.start = { _, local, _ in page = Page(local, "HTTP/1.1 200 OK\r\n\r\n<title>Homebase</title>"); return ["/bin/sleep", "60"] }
        defer { page?.stop(); apps.stopAll() }
        apps.open(Listener(port: 8090), on: mini)
        #expect(apps.tunnels.first?.state == .opening)
        #expect(try await until { !shown.isEmpty })
        let tunnel = try #require(apps.tunnels.first)
        #expect(shown == ["http://localhost:\(tunnel.local)"] && tunnel.name == "Homebase" && tunnel.state == .open)
        // Again: the same one.
        apps.open(Listener(port: 8090), on: mini)
        #expect(shown.count == 2 && apps.tunnels.count == 1)
        apps.stop(tunnel)
        #expect(apps.tunnels.isEmpty && apps.problem == nil)
        // Its name is kept.
        let later = WebApps {} show: { _ in }
        #expect(later.remembered.map(\.name) == ["Homebase"])
    }

    /// A program that's just starting holds a copy of everything open, such as a port being looked at.
    @Test func aFreePortIsFreeAtOnce() {
        final class Flag: @unchecked Sendable { private let lock = NSLock(); private var on = false; var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } } }
        let over = Flag()
        for _ in 0..<2 { Thread.detachNewThread { while !over.isOn { try? Child(["/usr/bin/true"], environment: [:]).run() } } }
        var failed = 0, tried = 0
        // Another each time, as one stays in use a while after its page.
        for wanted in 20000..<32000 where tried < 400 && Launch.freePort(wanted) == wanted {
            tried += 1
            if let page = Page(wanted, "") { page.stop() } else { failed += 1 }
        }
        over.isOn = true
        #expect(failed == 0 && tried == 400, "\(failed) of \(tried)")
    }

    @Test func webAppsForEclipse() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        window.schemes = ["eclipse-browser"]
        workspace.begin()
        var page: Page?
        defer { page?.stop(); workspace.end() }
        func listed() -> [LinkList.WebApp]? { (try? Data(contentsOf: Folder.data.appendingPathComponent("links.json"))).flatMap { try? JSONDecoder().decode(LinkList.self, from: $0) }?.webApps }
        let apps = workspace.webApps
        apps.start = { _, local, _ in page = Page(local, "HTTP/1.0 400 Bad Request\r\n\r\nClient sent an HTTP request to an HTTPS server."); return ["/bin/sleep", "60"] }
        apps.open(Listener(port: 8443), on: Machine(target: SSHTarget(address: "mini"), name: "My mini", isOnline: true))
        // Not before it's known to be a page, and how to open it.
        #expect(listed() == [])
        #expect(try await until { listed()?.isEmpty == false }, "\(apps.problem ?? "nothing said"), \(apps.tunnels.map { "\($0.words) \($0.isPage)" }), answers: \(page != nil), published: \(String(describing: workspace.published?.webApps)), file: \((try? String(contentsOf: Folder.data.appendingPathComponent("links.json"), encoding: .utf8)) ?? "none")")
        let tunnel = try #require(apps.tunnels.first)
        #expect(listed() == [.init(name: "Port 8443", device: "My mini", port: tunnel.local, page: "https://localhost:\(tunnel.local)", link: "umbra://web?device=My%20mini&port=8443")])
        apps.stop(tunnel)
        #expect(listed() == [])
    }

    @Test func aWebAppThatIsnt() async throws {
        let mini = Machine(target: SSHTarget(address: "mini"), name: "mini", isOnline: true)
        var shown: [String] = [], page: Page?
        let apps = WebApps {} show: { shown.append($0) }
        apps.start = { _, local, _ in page = Page(local, "-ERR what?\r\n"); return ["/bin/sleep", "60"] }
        defer { page?.stop(); apps.stopAll() }
        apps.open(Listener(port: 6000), on: mini)
        #expect(try await until { apps.problem != nil })
        #expect(apps.problem == "What's on port 6000 of mini isn't a web page." && apps.tunnels.isEmpty && shown.isEmpty)
        // ssh takes the connection itself, then finds nothing there.
        page?.stop()
        apps.start = { _, local, _ in page = Page(local, ""); return ["/bin/sh", "-c", "echo 'channel 1: open failed: connect failed: Connection refused'; sleep 60"] }
        apps.open(Listener(port: 9), on: mini)
        #expect(apps.problem == nil)
        #expect(try await until { apps.problem != nil })
        #expect(apps.problem == "Nothing answers on port 9 of mini." && apps.tunnels.isEmpty && shown.isEmpty)
        apps.start = { _, _, _ in ["/bin/sh", "-c", "echo 'me@mini: Permission denied (publickey).'; exit 255"] }
        apps.open(Listener(port: 6000), on: mini)
        #expect(try await until { apps.problem?.contains("SSH key") == true })
        #expect(apps.tunnels.isEmpty)
    }

    @Test func aLostWebAppReconnects() async throws {
        let mini = Machine(target: SSHTarget(address: "mini"), name: "mini", isOnline: true)
        var page: Page?
        let apps = WebApps {} show: { _ in }
        apps.start = { _, local, _ in page = Page(local, "HTTP/1.1 200 OK\r\n\r\n"); return ["/bin/sleep", "2"] }
        defer { page?.stop(); apps.stopAll() }
        apps.open(Listener(port: 8090), on: mini)
        #expect(try await until { apps.tunnels.first?.state == .open })
        #expect(try await until { apps.tunnels.first?.state == .reconnecting })
        #expect(try await until { apps.tunnels.first?.state == .open })
    }

    @Test func aWebAppIsSaved() async throws {
        let workspace = Workspace(), window = FakeWindow(), apps = workspace.webApps
        workspace.window = window
        var page: Page?
        defer { page?.stop(); workspace.end() }
        apps.start = { _, local, _ in page = Page(local, "HTTP/1.1 200 OK\r\n\r\n<title>Homebase: sign in</title>"); return ["/bin/sleep", "60"] }
        let mini = Machine(target: SSHTarget(address: "mini"), name: "mini", isOnline: true)
        apps.open(Listener(port: 8090), on: mini)
        #expect(try await until { !window.opened.isEmpty })
        let first = try #require(apps.tunnels.first)
        window.typed = " Home\nbase "
        workspace.save(first)
        let one = try #require(apps.saved.first)
        #expect(one.name == "Home base" && first.name == "Home base" && apps.saved(first) == one && apps.remembered.isEmpty)
        // Saved once, however often it's asked.
        workspace.save(first)
        #expect(apps.saved.count == 1 && apps.words(one) == "Open at localhost:\(first.local)")
        apps.stop(first)
        page?.stop()
        #expect(apps.words(one) == "mini, port 8090")

        // One press the next time, from the list or from search, under your name for it.
        let next = Workspace(), other = FakeWindow()
        next.window = other
        defer { next.end() }
        next.webApps.start = apps.start
        #expect(next.webApps.saved == [one])
        try #require(next.actions("Home base").first { $0.detail == "Saved web app on mini" }).run()
        #expect(try await until { !other.opened.isEmpty })
        let again = try #require(next.webApps.tunnel(one))
        #expect(other.opened == again.page && again.name == "Home base" && !other.shown.contains("web apps"))
        next.webApps.stop(again)
        // The window comes up to say why it can't.
        next.webApps.start = { _, _, _ in ["/bin/sh", "-c", "echo 'me@mini: Permission denied (publickey).'; exit 255"] }
        next.webApps.open(one)
        #expect(try await until { other.shown.contains("web apps") })
        #expect(next.webApps.problem?.contains("SSH key") == true)

        // In backups, and checked when it comes back.
        let file = Folder.data.appendingPathComponent("web.json")
        other.file = file.path
        next.backUp()
        next.delete(one)
        #expect(next.webApps.saved.isEmpty && Workspace().webApps.saved.isEmpty)
        next.restoreBackup()
        #expect(next.webApps.saved == [one])
        let text = try String(contentsOf: file, encoding: .utf8)
        for (good, bad) in [("\"address\" : \"mini\"", "\"address\" : \"-oProxyCommand=x\""), ("\"host\" : \"localhost\"", "\"host\" : \"x -R 1:y\""), ("\"port\" : 8090", "\"port\" : 99999")] {
            #expect(text.contains(good))
            try text.replacingOccurrences(of: good, with: bad).write(to: file, atomically: true, encoding: .utf8)
            #expect(throws: Problem.self) { try Backup.read(file) }
        }
    }

    @Test func workspacesAreSavedAndOpened() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        let mini = SSHTarget(address: "mini")
        workspace.settings.lasting = [mini.label]
        workspace.newTab(.local(folder: "/usr")).customTitle = "Work"
        workspace.split(.stacked)
        let far = workspace.newTab(.ssh(mini, name: "mini", command: ""))
        far.share()
        far.mode = .run
        window.typed = " Morning "
        workspace.saveSet()
        #expect(workspace.sets.map(\.name) == ["Morning"] && workspace.sets[0].words == "2 tabs: Work, mini")
        #expect(workspace.sets[0].tabs[0].root.all.count == 2)

        let next = Workspace()
        defer { next.end() }
        next.newTab(.local(folder: "/"))
        next.open(next.sets[0])
        #expect(next.tabs.count == 3 && next.selected == 1)
        let again = try #require(next.sessions[next.tabs[2].focused])
        // Another terminal there, not the same one, and nothing an AI may do.
        #expect(again.place == far.place && again.lasting != nil && again.lasting != far.lasting && !again.isShared && again.mode == .recommend)

        // The same name asks first.
        window.asked = []
        window.typed = "morning"
        workspace.saveSet()
        #expect(workspace.sets.count == 1 && window.asked.last == "Replace the workspace “Morning”?")
        window.typed = "Evening"
        workspace.rename(workspace.sets[0])
        #expect(workspace.sets.map(\.name) == ["Evening"])
        workspace.delete(workspace.sets[0])
        #expect(workspace.sets.isEmpty)
    }

    @Test func workspacesAreInBackups() throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        workspace.newTab(.ssh(SSHTarget(address: "mini"), name: "mini", command: ""))
        window.typed = "Morning"
        workspace.saveSet()
        let file = Folder.data.appendingPathComponent("mine.json")
        window.file = file.path
        workspace.backUp()
        workspace.delete(workspace.sets[0])
        workspace.restoreBackup()
        #expect(workspace.sets.map(\.name) == ["Morning"])
        // One with an address that's really an option.
        let bad = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\"address\" : \"mini\"", with: "\"address\" : \"-oProxyCommand=x\"")
        try bad.write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: Problem.self) { try Backup.read(file) }
    }

    @Test func filesOpenFromTheFileBrowser() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        try Folder.prepare()
        let folder = Folder.data.appendingPathComponent("things").path
        try FileManager.default.createDirectory(atPath: folder + "/inside", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try "words\n".write(toFile: folder + "/a.txt", atomically: true, encoding: .utf8)
        symlink("a.txt", folder + "/to-file")
        symlink("inside", folder + "/to-folder")
        workspace.openFiles()
        let pane = try #require(workspace.tab?.files?.left)
        #expect(try await until { !pane.isLoading && !pane.path.isEmpty })
        func show() async throws { pane.open(folder); #expect(try await until { !pane.isLoading && pane.path == folder && pane.entries.count == 4 }) }
        try await show()
        for name in ["a.txt", "to-file"] {
            pane.open(try #require(pane.entries.first { $0.name == name }))
            #expect(try await until { workspace.document?.path == folder + "/" + name && workspace.document?.isOpen == true })
            #expect(workspace.document?.text == "words\n")
            workspace.close()
        }
        pane.open(try #require(pane.entries.first { $0.name == "to-folder" }))
        #expect(try await until { pane.path == folder + "/to-folder" && !pane.isLoading })
        #expect(workspace.document == nil)
    }

    @Test func aFileIsEditedAndSaved() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        try Folder.prepare()
        let path = Folder.data.appendingPathComponent("notes.txt").path
        try "one\n".write(toFile: path, atomically: true, encoding: .utf8)
        workspace.newTab()
        workspace.edit(.here, path)
        let document = try #require(workspace.document)
        #expect(try await until { document.isOpen })
        #expect(document.text == "one\n" && workspace.title(workspace.tab!) == "notes.txt" && workspace.leaving == nil)
        var typed = "two\n"
        document.current = { typed }
        document.edited()
        #expect(workspace.title(workspace.tab!) == "notes.txt •" && workspace.leaving?.contains("notes.txt") == true)
        document.save()
        #expect(try await until { !document.isEdited })
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "two\n")

        // Something else wrote to it meanwhile.
        try "theirs\n".write(toFile: path, atomically: true, encoding: .utf8)
        typed = "mine\n"
        document.edited()
        window.answer = 1
        document.save()
        #expect(try await until { !document.isSaving })
        #expect(window.asked.last?.contains("has changed since") == true && document.isEdited)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "theirs\n")
        window.answer = 0
        document.save()
        #expect(try await until { !document.isEdited })
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "mine\n")

        // Closing asks, and saves first when told to.
        typed = "last\n"
        document.edited()
        window.answer = 2
        workspace.close()
        #expect(workspace.tabs.count == 2)
        window.answer = 0
        workspace.close()
        #expect(try await until { workspace.tabs.count == 1 })
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "last\n")
    }
}
