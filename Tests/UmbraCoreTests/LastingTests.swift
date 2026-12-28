import Foundation
import Testing
@testable import UmbraCore

struct LastingTests {
    private func bytes(_ text: String) -> Data { Data(text.utf8) }

    @Test func readsTmux() {
        let all = "Password: \u{1b}P1000p%begin 1 272 0\r\n%end 1 272 0\r\n%window-add @0\r\n%output %0 a\\033[1mé\\134\\015\\012 b\r\n%begin 1 5 1\r\n%end of a book\r\n  x\r\n%end 1 5 1\r\n%exit detached (from x)\r\n\u{1b}\\Closed."
        let expected: [TmuxReader.Event] = [.plain(bytes("Password: ")), .began, .answer([]), .output(bytes("a\u{1b}[1mé\\\r\n b")), .answer([bytes("%end of a book"), bytes("  x")]), .ended("detached (from x)"), .plain(bytes("Closed."))]
        var whole = TmuxReader()
        #expect(whole.read(bytes(all)) == expected)
        // The same, however it's cut.
        for size in [1, 2, 3, 7] {
            var reader = TmuxReader(), events: [TmuxReader.Event] = [], rest = bytes(all)
            while !rest.isEmpty {
                for event in reader.read(Data(rest.prefix(size))) { if case .plain(let new) = event, case .plain(let old)? = events.last { events[events.count - 1] = .plain(old + new) } else { events.append(event) } }
                rest = Data(rest.dropFirst(size))
            }
            // Past the end, the closing \ may come apart from its escape.
            #expect(events.dropLast() == expected.dropLast())
        }
    }

    @Test func leavesOutAnsweredQuestions() {
        for size in [1, 4, 100] {
            var questions = AnsweredQuestions(), all = Data(), rest = bytes("a\u{1b}[c\u{1b}[1mb\u{1b}]11;?\u{1b}\\\u{1b}]7501;?\u{7}\u{1b}[6nc\u{1b}[?u")
            while !rest.isEmpty { all += questions.without(Data(rest.prefix(size))); rest = Data(rest.dropFirst(size)) }
            #expect(all == bytes("a\u{1b}[1mb\u{1b}]7501;?\u{7}c\u{1b}[?u") || size == 1 && all == bytes("a\u{1b}[1mb\u{1b}]7501;?\u{7}c"))
        }
    }

    @Test func drawsThePicture() throws {
        func lines(_ all: String...) -> [Data] { all.map(bytes) }
        let words = "umbra-state 2 3 1 0 1 1 0 0 0 0 0 0 99 %4"
        let now = try #require(Lasting.Picture([lines(words), lines("one  ", "two"), lines(""), lines("$ ls", "$", "")]))
        #expect(now.made == 99 && now.pane == "%4" && now.isAtPrompt)
        #expect(now.drawn(pastes: true) == bytes("one\r\ntwo\r\n$ ls\r\n$\r\n\u{1b}[0m\u{1b}[?2004h\u{1b}[2;4H"))
        #expect(Lasting.Picture([lines("umbra-state 1"), [], [], []]) == nil)
        #expect(Lasting.keys(bytes("a\u{1b}é")) == bytes("send-keys -H 61 1b c3 a9\n"))
        #expect(!Lasting.isName("umbra-$(x)") && Lasting.isName(Lasting.newName()))
        #expect(throws: Problem.self) { try SSH.lasting(SSHTarget(address: "mini"), "x; rm") }
    }

    /// Against a real computer: UMBRA_TEST_HOST is an SSH name with tmux, signed in to by key.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["UMBRA_TEST_HOST"] != nil)) func outlastsTheConnection() async throws {
        func soon(_ seconds: Double = 12, _ test: () -> Bool) async throws -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if test() { return true }; try await Task.sleep(for: .milliseconds(30)) }
            return test()
        }
        func drop(_ name: String) throws { _ = try Command.run(["/usr/bin/pkill", "-f", "new-session -A -D -s \(name) "], seconds: 5) }
        let target = SSHTarget(address: ProcessInfo.processInfo.environment["UMBRA_TEST_HOST"]!)
        func there(_ command: String) throws -> String { String(decoding: try Command.run(SSH.shell(target, command: command).filter { $0 != "-t" }, seconds: 10).output, as: UTF8.self) }
        let session = Session(id: "x", place: .ssh(target, name: "there", command: ""), openedBy: "Test"), name = Lasting.newName()
        session.lasting = name
        var happened: [Session.Happening] = []
        session.happened = { happened.append($0) }
        func text() -> String { session.read(from: nil, most: 100_000).text }
        func type(_ words: String) { session.send(Data((words + "\r").utf8)) }

        session.start(columns: 90, rows: 20)
        type("echo early $((1+1))")
        #expect(try await soon { text().contains("early 2\n") })
        #expect(session.outlastsUmbra)
        session.resize(columns: 100, rows: 30)
        // tmux waits a moment, in case more follow.
        try await Task.sleep(for: .seconds(0.5))
        type("stty size; echo [$TMUX$TMUX_PANE] $TERM; printf '\\303\\251\\\\\\\\ \\033]777;notify;Claude;hello\\007\\n'")
        #expect(try await soon { text().contains("30 100\n[] xterm-256color\né\\\\\n") && happened == [.asked("hello")] })
        // A long paste arrives whole.
        type("wc -c <<'X'\r" + String(repeating: "twenty characters 12\r", count: 400) + "X")
        #expect(try await soon { text().contains("\n8400\n") })
        // Programs hear one answer, tmux's, with Umbra's colors.
        type("printf '\\033]11;?\\007'; read -t 2 -s -d $'\\a' x; echo ${x@Q}")
        #expect(try await soon { text().contains("11;rgb:0000/0000/0000") })

        // A command goes on while the connection is gone, and everything it printed is there after.
        type("printf '\\033]133;C\\007'; for i in $(seq 60); do echo tick $i; sleep 0.1; done; printf '\\033]133;D;3\\007'")
        #expect(try await soon { text().contains("tick 5\n") })
        try drop(name)
        #expect(try await soon { session.isReconnecting })
        #expect(try await soon { !session.isReconnecting && text().contains("tick 60\n") })
        let after = text()
        for number in 1...60 { #expect(after.components(separatedBy: "tick \(number)\n").count == 2) }
        #expect(after.contains("early 2\n") && session.command?.code == 3)
        #expect(session.lastOutputText(hidesSecrets: false)?.contains("some output is missing") == true)

        // One that ends meanwhile is still news.
        type("printf '\\033]133;C\\007'; echo going; sleep 1.2; printf '\\033]133;D;0\\007'")
        #expect(try await soon { session.isInCommand && text().hasSuffix("going") || text().contains("\ngoing\n") })
        _ = try there("tmux -L umbra set -g @x 1")
        try drop(name)
        #expect(try await soon { !session.isRunning })
        try await Task.sleep(for: .seconds(0.2))
        #expect(try await soon { session.isRunning && session.outlastsUmbra && !session.isReconnecting && session.command?.ended != nil })

        // A full-screen program comes back as it was, and so does what's behind it.
        type("clear; echo behind; printf '\\033[?1049h\\033[H\\033[2J\\033[5;7Hin front'; read -s; printf '\\033[?1049l'")
        #expect(try await soon { text().contains("in front") })
        try drop(name)
        #expect(try await soon { session.isReconnecting })
        #expect(try await soon { !session.isReconnecting && session.isRunning && text().contains("      in front") })
        type("")
        #expect(try await soon { text().contains("behind") && !text().contains("in front") })

        // Umbra opens again, at first with no way there.
        let place = Session(id: "y", place: .ssh(SSHTarget(address: "127.0.0.1", port: 9), name: "there", command: ""), openedBy: "Test")
        (place.lasting, place.isKept) = (name, true)
        place.start(columns: 90, rows: 20)
        #expect(try await soon { place.isReconnecting && place.outlastsUmbra && place.read(from: nil, most: 9000).text.contains("keeps trying") })
        place.hangUp()

        // If the other computer restarts, you're told, and what was here stays.
        _ = try there("tmux -L umbra kill-session -t =\(name)")
        try await Task.sleep(for: .seconds(0.5))
        #expect(!session.isRunning)
        session.start(columns: 100, rows: 30)
        #expect(try await soon { text().contains("this is a new one") && session.isRunning })

        #expect(try there("tmux -L umbra ls").contains(name))
        // With tabs that don't come back, quitting ends it there, connected or not.
        for isAway in [false, true] {
            let workspace = Workspace()
            workspace.settings.restoresTabs = false
            workspace.settings.lasting = [target.label]
            workspace.open(SavedHost(name: "there", address: target.address))
            let one = try #require(workspace.session), name = try #require(one.lasting)
            one.share()
            one.start(columns: 80, rows: 24)
            #expect(try await soon { one.read(from: nil, most: 9000).text.contains("$") })
            #expect(try there("tmux -L umbra ls").contains(name))
            if isAway { try drop(name); #expect(try await soon { one.isReconnecting }) }
            workspace.end()
            try await Task.sleep(for: .seconds(1.5))
            #expect(try !there("tmux -L umbra ls 2>&1; true").contains(name))
            workspace.settings.lasting = []
            workspace.settings.restoresTabs = true
        }
        session.endThere()
        #expect(try await soon { !session.isRunning })
        #expect(try !there("tmux -L umbra ls 2>&1; true").contains(name))
    }
}
