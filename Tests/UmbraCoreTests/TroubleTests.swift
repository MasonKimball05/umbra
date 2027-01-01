import Foundation
import Testing
@testable import UmbraCore

@Suite struct DownloadTests {
    /// Runs a small script in place of curl or apt. It gets the file to write as $1, and "hello world\n" is all of it.
    private func download(_ folder: URL, _ script: String, waits: [Double] = [0.01, 0.01], patience: Double = 20, digest: String = "a948904f2f0f479b8f8197694b30184b0d2ed1c1cd2a1ec0fb85d299a192a447") -> Download {
        Download(URL(string: "https://example.com/x")!, to: folder.appendingPathComponent("x"), digest: digest, total: 12, waits: waits, patience: patience) { _, file in ["/bin/sh", "-c", script, "sh", file.path] }
    }
    private func inFolder<T>(_ work: (URL) async throws -> T) async throws -> T {
        let folder = try Updates.privateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await work(folder)
    }
    private func fetch(_ one: Download) async throws -> URL { try await Task.detached { try one.fetch() }.value }

    @Test func aDroppedOneCarriesOn() async throws {
        try await inFolder { folder in
            let file = try await fetch(download(folder, #"if [ -s "$1" ]; then printf 'world\n' >> "$1"; else printf 'hello ' > "$1"; echo 'curl: (56) Recv failure' >&2; exit 56; fi"#))
            #expect(try String(contentsOf: file, encoding: .utf8) == "hello world\n")
        }
    }

    @Test func aQuietOneIsMadeAgain() async throws {
        try await inFolder { folder in
            _ = try await fetch(download(folder, #"if [ -s "$1" ]; then printf 'world\n' >> "$1"; else printf 'hello ' > "$1"; exec sleep 60; fi"#, patience: 0.5))
        }
    }

    @Test func aWrongFileIsRefusedAndDeleted() async throws {
        try await inFolder { folder in
            let one = download(folder, #"printf 'hello wOrld\n' > "$1""#)
            await #expect(throws: Problem("The download isn't the file GitHub has, so it wasn't installed. Try again in a while.")) { try await fetch(one) }
            #expect(!FileManager.default.fileExists(atPath: one.file.path))
        }
    }

    @Test func itGivesUpAndSaysWhy() async throws {
        try await inFolder { folder in
            let count = folder.appendingPathComponent("count").path
            func tried() -> String? { try? String(contentsOfFile: count, encoding: .utf8) }
            let gone = download(folder, "echo x >> '\(count)'; echo 'curl: (22) The requested URL returned error: 404' >&2; exit 22")
            await #expect(throws: Problem("GitHub doesn't have this version's file any more. Check for updates again.")) { try await fetch(gone) }
            #expect(tried() == "x\n", "another try wouldn't help")
            let offline = download(folder, "echo x >> '\(count)'; echo 'curl: (6) Could not resolve host: github.com' >&2; exit 6")
            await #expect(throws: Problem("The download stopped: Umbra couldn't find GitHub. This computer may be offline. 2 more tries didn't help. Try again in a while.")) { try await fetch(offline) }
            #expect(tried() == "x\nx\nx\nx\n")
        }
    }

    @Test func itCanBePausedAndCanceled() async throws {
        try await inFolder { folder in
            let one = download(folder, #"if [ -e "$1.go" ]; then printf 'hello world\n' > "$1"; else printf 'hello ' > "$1"; exec sleep 60; fi"#)
            let coming = Task.detached { try one.fetch() }
            for _ in 0..<200 where one.view().title.hasPrefix("Connecting") { try await Task.sleep(for: .seconds(0.05)) }
            one.pause(true)
            #expect(one.view().title == "Paused" && one.view().isPaused)
            FileManager.default.createFile(atPath: one.file.path + ".go", contents: nil)
            one.pause(false)
            _ = try await coming.value

            let two = download(folder, "exec sleep 60"), stopped = Task.detached { try two.fetch() }
            try await Task.sleep(for: .seconds(0.2))
            two.cancel()
            await #expect(throws: Download.Canceled.self) { try await stopped.value }
        }
    }

    @Test func reasonsArePlain() {
        for (said, words, isFinal) in [
            ("curl: (22) The requested URL returned error: 403", "limiting", true), ("curl: (22) The requested URL returned error: 503", "error 503", false),
            ("curl: (60) SSL certificate problem: self-signed certificate", "can't be trusted", true), ("curl: (28) Connection timed out", "stopped answering", false),
            ("curl: (23) Failure writing output to destination", "room on this disk", true), ("curl: (35) Recv failure: Connection reset by peer", "GitHub", false),
            ("E: Failed to fetch https://github.com/x/v0.404.500/a.deb  404  Not Found [IP: 1.2.3.4 443]", "any more", true),
            ("E: Failed to fetch https://github.com/x/404/a.deb  Temporary failure resolving 'github.com'", "offline", false), ("", "dropped", false),
        ] { let found = Download.reason(said); #expect(found.words.contains(words) && found.isFinal == isFinal, "\(said)") }
    }

    @Test func itSaysHowItsGoing() {
        func view(_ phase: Download.Phase, done: Int = 5_000_000, quiet: Double = 0, running: Double = 5, since: (Double, Int)? = (5, 0), paused: Bool = false) -> UmbraCore.Progress {
            Download.view(phase: phase, done: done, total: 20_000_000, tries: 1, of: 5, why: "GitHub stopped answering", isPaused: paused, quiet: quiet, running: running, since: since)
        }
        #expect(view(.downloading) == UmbraCore.Progress(fraction: 0.25, title: "Downloading… 25%", detail: "5.0 MB of 20 MB, 1.0 MB a second, less than a minute left", left: "less than a minute left", canPause: Download.canPause))
        #expect(view(.downloading, running: 60, since: (10, 4_000_000)).detail.hasSuffix("100 KB a second, about 3 minutes left. Your connection to GitHub is slow right now. You can keep working."))
        #expect(view(.downloading, quiet: 9).detail.contains("Nothing has come in for 9 seconds"))
        #expect(view(.waiting).title == "Trying again (2 of 5)…" && view(.waiting).detail == "The download stopped: GitHub stopped answering.")
        #expect(view(.downloading, paused: true).title == "Paused" && !view(.checking, paused: true).canPause)
        #expect(Download.left(90 * 60) == "about 90 minutes left" && Download.left(3 * 3600) == "about 3 hours left")
    }
}

/// These share Umbra's folder with the workspace's tests, so they're in the same suite.
extension WorkspaceTests {
    @Test func settingsAreCopiedBeforeANewVersion() throws {
        let files = FileManager.default
        #expect(Versions.arrive("1.0.0") == nil, "a first run has nothing new to tell")
        #expect(!files.fileExists(atPath: Backup.folder.path))
        let workspace = Workspace()
        try workspace.save(SavedHost(name: "Box", address: "box.example"))
        workspace.settings.fontSize = 17
        #expect(Versions.arrive("1.0.0") == Umbra.version && Versions.arrive("1.0.0") == nil)
        for number in 1...7 { #expect(Versions.arrive("1.0.\(number)") == "1.0.\(number - 1)") }
        let kept = try files.contentsOfDirectory(atPath: Backup.folder.path)
        #expect(kept.count == Backup.kept)
        // From an Umbra that didn't note its version.
        try files.removeItem(at: Folder.data.appendingPathComponent("versions.json"))
        #expect(Versions.arrive("2.0.0") == Versions.unknown)
    }

    @Test func aBackupComesBack() throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        try workspace.save(SavedHost(name: "Box", address: "box.example"))
        try workspace.save(Snippet(name: "Up", command: "uptime"))
        workspace.settings.fontSize = 17
        let file = Folder.data.appendingPathComponent("mine.json")
        window.file = file.path
        workspace.backUp()
        workspace.settings.fontSize = 12
        for host in workspace.hosts { workspace.delete(host) }
        window.says = false
        workspace.restoreBackup()
        #expect(workspace.hosts.isEmpty, "only when you agree")
        window.says = true
        workspace.restoreBackup()
        #expect(workspace.hosts.map(\.name) == ["Box"] && workspace.snippets.map(\.name) == ["Up"] && workspace.settings.fontSize == 17)
        #expect(Workspace().hosts.map(\.name) == ["Box"])
        // What was there before is kept.
        let copies = try FileManager.default.contentsOfDirectory(atPath: Backup.folder.path)
        #expect(copies.contains { $0.contains("before restoring") })
        for wrong in ["", "{}", #"{"format":"umbra-backup"}"#, #"{"format":"umbra-backup","version":"1","made":"2026-12-28T00:00:00Z","hosts":[{"id":"1","name":"x","address":"-oProxyCommand=x","user":"","command":""}]}"#] {
            try Data(wrong.utf8).write(to: file)
            window.told = []
            workspace.restoreBackup()
            #expect(window.told == ["Umbra can't restore that"], "\(wrong)")
        }
        #expect(workspace.hosts.map(\.name) == ["Box"])
    }

    @Test func damagedSettingsAreSaid() async throws {
        try Folder.prepare()
        try Data("{ not".utf8).write(to: Folder.data.appendingPathComponent("hosts.json"))
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        window.answer = 1
        workspace.begin()
        defer { workspace.end() }
        for _ in 0..<100 where window.asked.isEmpty { try await Task.sleep(for: .seconds(0.05)) }
        #expect(window.asked == ["Umbra couldn't read your hosts"])
        let files = try FileManager.default.contentsOfDirectory(atPath: Folder.data.path)
        #expect(files.contains { $0.hasPrefix("hosts.unreadable") })
    }

    @Test func reportsLeaveOutWhatsYours() throws {
        let text = "/Users/sam/x sam@example.com https://a.b/c?token=1#x mini.tail1.ts.net 100.64.1.2 fd7a:115c:a1e0::1 1:2:3:4:5:6:7:8 PASSWORD=hunter22 Sam same 0.5.0 12:30:45 Minimum"
        let clean = Feedback.clean(text, hiding: ["mini"], home: "/Users/sam")
        #expect(clean == "~/x [email] https://a.b/c?… [computer].tail1.ts.net [address] [address] [address] PASSWORD=[hidden] [you] same 0.5.0 12:30:45 Minimum", "\(clean)")

        let versions = "Umbra 27.1.0.0, umbra_27.1.0.0_amd64.deb https://a.b/download/v27.1.0.0/x"
        #expect(Feedback.clean(versions + " 27.1.0.0", hiding: []) == versions + " [address]")

        Log.isOn = true
        defer { Log.isOn = false }
        Log.add("It broke", Problem("at \(Folder.home)/secret-place\nand\u{1b}[31m more"))
        try Data("Umbra 0.5.0\nSIGSEGV\n0 Umbra 0x1".utf8).write(to: Log.folder.appendingPathComponent("crash.log"))
        #expect(Crash.putBy() && !Crash.putBy())
        let details = Feedback.details(hiding: [])
        #expect(details.contains("It broke: at ~/secret-place and") && details.contains("SIGSEGV") && details.contains("Umbra \(Umbra.version)") && !details.contains(Folder.home))
        #expect(!Feedback.details(hiding: [], now: Date().addingTimeInterval(15 * 86400)).contains("SIGSEGV"), "old news is left out")
        for number in 1...8 {
            let file = Log.folder.appendingPathComponent("crash.log")
            try Data("x".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(number) * 60)], ofItemAtPath: file.path)
            #expect(Crash.putBy())
        }
        #expect(Crash.all().count == 5)
    }

    @Test func aLongReportFitsAnAddress() {
        let long = Feedback.report("Help", String(repeating: "0  Umbra é 0x1\n", count: 2000)), link = Feedback.issue("A & B", long)
        #expect(link.count <= Feedback.longest && link.hasPrefix(Feedback.issues + "?title=A%20%26%20B&body=Help%0A") && URL(string: link) != nil)
        #expect(!Feedback.issue("A", "short").contains("Cut"))
        #expect(Feedback.title("  Tabs\nmore", crashed: false) == "Feedback: Tabs" && Feedback.title("", crashed: true) == "Crash: Umbra \(Umbra.version)")
    }

    @Test func whatsNewIsSinceTheOneBefore() throws {
        let all = News.read("# Changes\n\nWords.\n\n## 0.5.0\n\n- A\n- B\n\n## 0.4.0\n\n- C\n\n## 0.3.0\n\n- D\n")
        #expect(all.map(\.version) == ["0.5.0", "0.4.0", "0.3.0"] && all[0].changes == ["A", "B"])
        #expect(News.since("0.3.0", all).map(\.version) == ["0.5.0", "0.4.0"] && News.since("0.5.0", all).isEmpty)
        let ours = News.read(try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../CHANGELOG.md"), encoding: .utf8))
        #expect(ours.first?.version == Umbra.version && ours[0].changes.count <= 8, "older ones show eight at most")
        #expect(ours[0].changes.allSatisfy { $0.count < 160 }, "longer lines are cut")
    }

    #if os(macOS)
    /// The new one goes in, and comes out again when it doesn't start.
    @Test func anAppThatDoesntStartIsTakenOut() throws {
        let files = FileManager.default, place = Folder.data.appendingPathComponent("My (Apps) + x")
        func app(_ at: URL, _ words: String) throws -> URL {
            let app = at.appendingPathComponent("Umbra.app")
            try files.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try Data(words.utf8).write(to: app.appendingPathComponent("Contents/version"))
            return app
        }
        func now(_ app: URL) -> String? { try? String(contentsOf: app.appendingPathComponent("Contents/version"), encoding: .utf8) }
        let mine = try app(place, "old"), opened = Folder.data.appendingPathComponent("opened"), open = Folder.data.appendingPathComponent("open.sh")
        func opens(_ more: String) throws { try Data("#!/bin/sh\ncat \"$1/Contents/version\" >> '\(opened.path)'\n\(more)\n".utf8).write(to: open); try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: open.path) }
        func run() throws { #expect(try Command.run(Updates.opening(mine, "9.1.0", pid: 999_999, open: open.path, tries: 3), seconds: 20).code == 0) }

        // Refused at the last moment: nothing is touched.
        let bad = try app(Updates.work.appendingPathComponent("new"), "bad")
        #expect(throws: Problem.self) { try Updates.putInPlace(bad, over: mine) { _ in throw Problem("no") } }
        #expect(now(mine) == "old")
        // One that starts stays.
        try files.removeItem(at: bad)
        try Updates.putInPlace(try app(Updates.work.appendingPathComponent("new"), "new"), over: mine) { _ in }
        #expect(now(mine) == "new" && now(Updates.work.appendingPathComponent("old.app")) == "old")
        try opens("touch '\(Updates.work.path)/started'")
        try run()
        #expect(now(mine) == "new" && Updates.putBack() == nil)
        // One that doesn't is swapped back.
        try Updates.putInPlace(try app(Updates.work.appendingPathComponent("new"), "newer"), over: mine) { _ in }
        try opens("")
        try run()
        #expect(now(mine) == "new" && Updates.putBack() == "9.1.0" && Updates.putBack() == nil)
        #expect(try String(contentsOf: opened, encoding: .utf8) == "newnewernew")
        Updates.tidy()
        #expect(!files.fileExists(atPath: Updates.work.path))
    }
    #endif
}
