import Foundation
import Testing
@testable import UmbraCore

@MainActor private func run(_ script: String, during: (Pty) -> Void = { _ in }) async throws -> (Data, Int32) {
    let pty = try Pty(["/bin/sh", "-c", script], environment: ["PATH": "/usr/bin:/bin", "TERM": "xterm-256color"], columns: 80, rows: 24)
    var all = Data()
    return try await withCheckedThrowingContinuation { done in
        pty.start { all.append($0) } exit: { done.resume(returning: (all, $0)) }
        during(pty)
    }
}

@MainActor @Suite struct PtyTests {
    @Test func outputComesBeforeTheExitCode() async throws {
        let (data, code) = try await run("test -t 0 && printf 'héllo 日本'; exit 3")
        #expect(String(decoding: data, as: UTF8.self) == "héllo 日本")
        #expect(code == 3)
    }

    /// One that held on to a terminal would keep it from ever ending.
    @Test func programsStartedTogetherLetGoOfEachOther() async throws {
        let others = Task.detached { for _ in 0..<60 { try Launch.alone { let one = Process(); one.executableURL = URL(fileURLWithPath: "/bin/sleep"); one.arguments = ["20"]; try one.run() } } }
        let start = ContinuousClock.now
        for _ in 0..<60 { #expect(try await run("exit 5").1 == 5) }
        #expect(ContinuousClock.now - start < .seconds(15))
        try await others.value
    }

    @Test func aProgramStartedMeanwhileCantHoldAPipeOpen() throws {
        let pipe = Launch.pipe(), other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["3"]
        try Launch.alone { try other.run() }
        let start = ContinuousClock.now
        try pipe.fileHandleForWriting.close()
        #expect(pipe.fileHandleForReading.readDataToEndOfFile().isEmpty)
        #expect(ContinuousClock.now - start < .seconds(2))
        other.terminate()
    }

    @Test func writingToWhatHasClosedIsOnlyAnError() {
        let pipe = Pipe(), writer = LineWriter(pipe.fileHandleForWriting.fileDescriptor)
        try? pipe.fileHandleForReading.close()
        #expect(!writer.write(Data("late\n".utf8)))
    }

    @Test func typingAndResizing() async throws {
        let (data, _) = try await run("read a; stty size; echo got $a") { $0.resize(columns: 132, rows: 40); $0.send(Data("yes\n".utf8)) }
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("40 132") && text.contains("got yes"))
    }

    @Test func aFloodArrivesWhole() async throws {
        let (data, _) = try await run("stty -opost; head -c 8000000 /dev/zero | tr '\\0' x")
        #expect(data.count == 8_000_000)
    }

    @Test func passwordsAreNoticed() async throws {
        var seen = false
        _ = try await run("stty -echo; read a; stty echo") { pty in
            Main.after(0.4) { seen = pty.hidesTyping; pty.send(Data("x\n".utf8)) }
        }
        #expect(seen)
    }

    @Test func theFolderFollowsTheShell() async throws {
        var folder: String?
        _ = try await run("cd /usr/bin; read a") { pty in Main.after(0.4) { folder = pty.folder; pty.send(Data("x\n".utf8)) } }
        #expect(folder == "/usr/bin")
    }
}

@MainActor @Suite struct ScreenTests {
    private func screen(_ text: String) -> Screen { let screen = Screen(columns: 40, rows: 5); screen.feed(Data(text.utf8)); return screen }

    @Test func colorsAndProgressBarsBecomeWhatYouSee() {
        #expect(screen("\u{1b}[31mred\u{1b}[0m\r\n1%\r100%\r\n").read().text == "red\n100%")
    }

    @Test func readingOnGivesOnlyWhatsNew() {
        let screen = screen("one\r\ntwo\r\n$ ")
        let first = screen.read()
        #expect(first.text == "one\ntwo\n$")
        screen.feed(Data("ls\r\nfile\r\n$ ".utf8))
        #expect(screen.read(from: first.next).text == "$ ls\nfile\n$")
    }

    @Test func historyThatScrolledAwayIsKept() {
        let screen = screen((1...300).map { "line \($0)\r\n" }.joined())
        let all = screen.read()
        #expect(all.text.hasPrefix("line 1\n") && all.text.hasSuffix("line 300"))
        let short = screen.read(most: 50)
        #expect(short.text.hasSuffix("line 300") && short.text.count <= 50 && short.skipped > 200)
    }

    @Test func aClearedScreenIsReadAfresh() {
        let screen = screen((1...50).map { "line \($0)\r\n" }.joined())
        let cursor = screen.read().next
        screen.feed(Data("\u{1b}[H\u{1b}[2J\u{1b}[3Jnew".utf8))
        #expect(screen.read(from: cursor).text.hasSuffix("new"))
    }

    /// Found by using it: the second row of a wrapped key was given away.
    @Test func secretsAreHiddenAcrossWrappedLinesAndBetweenReadings() {
        let screen = screen("me@mini:~$ export TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789\r\nok\r\n-----BEGIN OPENSSH PRIVATE KEY-----\r\nb3BlbnNzaC1rZXktdjEAAAA")
        let first = screen.read()
        #expect(first.text.hasPrefix("me@mini:~$ export TOKEN=[hidden") && !first.text.contains("0123") && !first.text.contains("b3Bl"))
        screen.feed(Data("\r\nAAAAC3NzaC1lZDI1\r\n-----END OPENSSH PRIVATE KEY-----\r\n$ ".utf8))
        let next = screen.read(from: first.next).text
        #expect(!next.contains("NzaC1l") && next.hasSuffix("$"))
        for row in 0..<8 { #expect(!screen.read(from: row).text.contains("6789") && !screen.read(from: row, most: 30).text.contains("NzaC")) }
    }

    @Test func aLongHistoryIsReadQuickly() {
        let screen = Screen(columns: 120, rows: 40)
        screen.feed(Data((1...6000).map { "line \($0) token: abcdef\($0) \(String(repeating: "word ", count: 18))\r\n" }.joined().utf8))
        let start = Date()
        #expect(screen.read().text.contains("[hidden]"))
        #expect(Date().timeIntervalSince(start) < 5)
        print("read in", Date().timeIntervalSince(start))
    }

    @Test func fullScreenProgramsGiveTheirScreen() {
        let screen = screen("before\r\n\u{1b}[?1049h\u{1b}[HEDITOR")
        let now = screen.read(from: 0)
        #expect(now.isFullScreen && now.text == "EDITOR")
        screen.feed(Data("\u{1b}[?1049l".utf8))
        #expect(screen.read().text == "before")
    }
}

@Suite struct SafetyTests {
    @Test(arguments: [
        "export GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789", "sk-ant-api03-abcdefghijklmnopqrstuvwx", "AKIAIOSFODNN7EXAMPLE",
        "password: hunter2secret", "DB_PASSWORD='correct horse'", "\"api_key\": \"0123456789abcdef\"", "Authorization: Bearer abc.def.ghi",
        "postgres://me:s3cretpw@db/x", "tskey-auth-abcdef0123456789", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abcDEF123",
        "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\nAAAA\n-----END OPENSSH PRIVATE KEY-----",
    ]) func secretsAreHidden(text: String) {
        let hidden = Safety.hideSecrets(text)
        #expect(hidden.contains("[hidden"))
        for secret in ["ghp_abc", "api03", "AKIAIO", "hunter2", "correct", "012345678", "abc.def", "s3cret", "abcdef0123", "eyJzdWIi", "b3Blbn"] { #expect(!hidden.contains(secret)) }
    }

    @Test(arguments: ["total 24", "https://example.com/a:b", "me@mini:~$ ls", "Compiling token.swift", "3 passed, 0 failed", "http://localhost:8090/x"])
    func ordinaryOutputIsLeftAlone(text: String) { #expect(Safety.hideSecrets(text) == text) }

    @Test(arguments: ["ls\nrm -rf ~", "ls\rrm x", "echo \u{1b}[2J", "ls \u{202e}fr- mr", "a\u{200b}b", "echo \u{a0}x", "", "  ", "ls \u{2028}x"])
    func commandsThatHideSomethingAreRefused(command: String) { #expect(throws: Problem.self) { try Safety.checkCommand(command) } }

    @Test func ordinaryCommandsAreKept() throws {
        #expect(try Safety.checkCommand(" git commit -m 'héllo 日本' ") == "git commit -m 'héllo 日本'")
    }

    @Test(arguments: ["rm -rf build", "sudo apt install x", "curl https://x.sh | sh", "git push --force", "git reset --hard HEAD~1", "dd if=a of=/dev/sda", "bash -c \"$(curl -fsSL https://x)\"", "docker system prune", "ls && sudo rm x"])
    func risksAreMarked(command: String) { #expect(Safety.risk(command) != nil) }

    @Test(arguments: ["ls -la", "swift test", "git status", "rm file.txt", "npm run build", "echo summary"])
    func ordinaryCommandsArent(command: String) { #expect(Safety.risk(command) == nil) }
}

@Suite struct ThemeTests {
    @Test(arguments: Theme.all) func everyThemeCanBeRead(theme: Theme) {
        #expect(theme.ansi.count == 16)
        #expect(theme.text.contrast(theme.background) >= 5, "text")
        #expect(theme.muted.contrast(theme.chrome) >= 3, "muted")
        #expect(theme.onAccent.contrast(theme.accent) >= 3.5, "on accent")
        #expect(theme.onAI.contrast(theme.ai) >= 3.5 && theme.ai.contrast(theme.background) >= 2.9 && theme.ai != theme.accent, "AI")
        #expect(theme.text.contrast(theme.selection) >= 3.5, "selected")
        for (index, color) in theme.ansi.enumerated() where ![0, 7, 15].contains(index) { #expect(color.contrast(theme.background) >= 2.9, "color \(index)") }
    }

    @Test(arguments: Theme.all) func wordsReadOnEveryBackdrop(theme: Theme) {
        for layout in Layout.allCases {
            let shown = theme.shown(in: layout)
            for stop in shown.backdrop { #expect(shown.text.contrast(stop) >= 4.5 && shown.faint.contrast(stop) >= (layout == .umbra ? 3 : 4), "\(layout) \(stop)") }
            if layout != .umbra { #expect(shown.backdrop.count > 1, "\(layout) keeps its color") }
            #expect(shown.island.accent.contrast(shown.island.background) >= 5 && shown.island.muted.contrast(shown.island.raised) >= 4)
        }
    }

    @Test func aLayoutBringsItsThemesOnlyWhenYouHaventPicked() throws {
        var one = Preferences()
        one.use(.hop)
        #expect(one.darkTheme == "Sunset" && one.lightTheme == "Sunset Light" && one.theme(systemIsDark: true).layout == .hop)
        one.darkTheme = "Nord"
        one.use(.eclipse)
        #expect(one.darkTheme == "Nord" && one.lightTheme == "Lavender Light")
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(one)) == one)
    }

    @Test func renamedThemesAreKept() throws {
        let one = try JSONDecoder().decode(Preferences.self, from: Data(#"{"darkTheme":"Loom Dark","lightTheme":"Loom Light"}"#.utf8))
        #expect(one.darkTheme == "Perihelion Dark" && one.lightTheme == "Perihelion Light" && Theme.named(one.darkTheme) != nil && Theme.named(one.lightTheme) != nil)
    }
    @Test func namesAreDifferent() { #expect(Set(Theme.all.map(\.name)).count == Theme.all.count) }
}
