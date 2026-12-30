import Foundation
import Testing
@testable import UmbraCore

struct SignalTests {
    private func read(_ text: String, cut: Int = .max) -> [Signal] {
        var reader = SignalReader(), found: [Signal] = [], rest = Data(text.utf8)[...]
        while !rest.isEmpty { found += reader.read(Data(rest.prefix(cut))).map(\.signal); rest = rest.dropFirst(cut) }
        return found
    }

    @Test func findsThemHoweverTheyreCut() {
        let status = Data("Allow it?".utf8).base64EncodedString()
        let text = "\u{1b}]133;D;3\u{7}\u{1b}]133;A\u{7}$ ls\u{1b}]133;C\u{1b}\\out\u{7}\u{1b}]777;notify;Claude;Hi; there\u{7}\u{1b}]9;4;1;50\u{7}\u{1b}]9;Built\u{7}\u{1b}]7501;?\u{1b}\\\u{1b}]7501;state=blocked:app=claude:msg=\(status)\u{7}\u{1b}]99;i=1:p=body;Kitty\u{7}"
        let all: [Signal] = [.commandEnded(3), .prompt, .commandStarted, .bell, .message("Hi; there"), .message("Built"), .statusQuestion(ending: "\u{1b}\\"),
                             .status(ProgramStatus(state: .blocked, app: "claude", message: "Allow it?")), .message("Kitty")]
        for cut in [1, 2, 7, .max] { #expect(read(text, cut: cut) == all) }
    }

    @Test func readsWhatUmbrasShellAdds() {
        let text = "\u{1b}]133;A;umbra=12;dir=/a%3Bb%25/c;branch=feat/x\u{7}$ \u{1b}]133;C;umbra=12;cmd=echo a%3B b=c\u{7}\u{1b}]133;C;cmdline=x\u{7}"
        for cut in [1, 5, .max] {
            #expect(read(text, cut: cut) == [.said(ShellWords(key: "12", folder: "/a;b%/c", branch: "feat/x")), .prompt, .said(ShellWords(key: "12", command: "echo a; b=c")), .commandStarted, .commandStarted])
        }
    }

    @Test func leavesOtherThingsAlone() {
        // A title, a picture with a 7 in it, one far too long, one cut off, and nonsense.
        #expect(read("\u{1b}]0;title\u{7}\u{1b}Pq\u{7}abc\u{1b}\\\u{1b}]9;\(String(repeating: "x", count: 20000))\u{7}\u{1b}]133;A\u{18}\u{1b}]7501;state=nope\u{7}\u{1b}]133\u{7}\u{1b}[31m") == [])
        #expect(read("\u{1b}]0;x\u{1b}]133;A\u{7}") == [.prompt])
    }

    @MainActor private final class Page: TerminalRows {
        var lines: [String], start = 0, columns = 80
        init(_ lines: [String]) { self.lines = lines }
        var rows: Range<Int> { start..<start + lines.count }
        var all: (first: Int, lines: [String]) { (start, lines) }
        func text(_ row: Int) -> String { rows.contains(row) ? lines[row - start] : "" }
    }

    @MainActor @Test func marksFollowTheirLines() {
        let page = Page(["", "$ one", "out", "$ two and a long tail", "$ "]), marks = CommandMarks()
        marks.heed(.prompt, at: 0, in: page)
        marks.heed(.started, at: 2, in: page)
        marks.heed(.ended(0, seconds: 2), at: 3, in: page)
        marks.heed(.prompt, at: 3, in: page)
        marks.heed(.started, at: 4, in: page)
        #expect(marks.shown(page.rows, in: page).map(\.row) == [1])
        marks.heed(.ended(1, seconds: nil), at: 4, in: page)
        #expect(Set(marks.shown(page.rows, in: page).map(\.row)) == [1, 3] && marks.entries[1].tip == "Failed (code 1)")
        #expect(marks.next(-1, from: 4, in: page) == 3 && marks.next(-1, from: 3, in: page) == 1 && marks.next(1, from: 3, in: page) == nil)
        // Narrower, with the first lines gone.
        page.lines = ["$ one", "out", "$ two and", " a long ta", "il", "$ "]
        (page.start, page.columns) = (40, 9)
        #expect(marks.shown(page.rows, in: page).isEmpty)
        #expect(marks.next(-1, from: 45, in: page) == 42 && marks.entries.map(\.row) == [40, 42])
        // Cleared.
        page.lines = ["$ "]
        marks.refit(in: page)
        #expect(marks.shown(page.rows, in: page).isEmpty)
    }

    @Test func remoteSetupIsOneSafeLine() throws { #expect(try Safety.checkCommand(ShellHook.remote) == ShellHook.remote && ShellHook.remote.count <= 4000) }
}
