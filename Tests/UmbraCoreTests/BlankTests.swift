import Foundation
import Testing
@testable import UmbraCore

@MainActor @Suite struct BlankTests {
    private func soon(_ seconds: Double = 15, _ test: () -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) { if test() { return true }; try await Task.sleep(for: .milliseconds(50)) }
        return test()
    }

    @Test(arguments: ["${HOME}", "%{http_code}", "#{session_name}", "HEAD@{upstream}", "git show HEAD^{tree}", "{{.Names}}", "find . -exec ls {} +", "stash@{0}", "{a,b}", "{1..5}", "awk '{print $1}'", "{ echo; }", "\\{name}", "{name", "name}", "{name }", "{}"])
    func notBlanks(_ command: String) {
        let one = Snippet(name: "x", command: command)
        #expect(one.blanks.isEmpty && one.preview(["name": "no"]) == command)
    }

    @Test func fillsIn() throws {
        let one = Snippet(name: "x", command: "{é1}{my file} ${name} {name} | {name}\nend")
        #expect(one.blanks == ["é1", "my file", "name"])
        #expect(one.preview(["name": "web"]) == "{é1}{my file} ${name} web | web\nend")
        // Once: braces in what you type aren't blanks.
        let ready = try one.filled(["é1": "{name}", "my file": "a b", "name": "$(x) {é1}"])
        #expect(ready.command == "{name}a b ${name} $(x) {é1} | $(x) {é1}\nend" && ready.blanks.isEmpty && ready.id == one.id)
        for wrong in ["", "  ", "a\nb", "a\rb", "a\u{1b}", "a\u{202E}"] { #expect(throws: Problem.self) { try one.filled(["é1": "1", "my file": "1", "name": wrong]) } }
        #expect(Snippet.risk(Snippet(name: "x", command: "{what} -rf /").preview(["what": "sudo rm"])) != nil)
    }

    @Test func onSeveralDevices() async throws {
        let runs = SnippetRuns {}, here = Machine(target: nil, name: "here", isOnline: true)
        runs.snippet = Snippet(name: "x", command: "echo {word}")
        runs.run(on: [here])
        #expect(!runs.isReady && runs.results.isEmpty && runs.problem == nil)
        runs.fill("word", "a\nb")
        #expect(!runs.isReady && runs.problem != nil)
        runs.fill("word", "hi there")
        #expect(runs.isReady && runs.problem == nil && runs.preview == "echo hi there")
        runs.run(on: [here])
        #expect(try await soon { !runs.isRunning })
        #expect(runs.ran == "echo hi there" && runs.results.first?.text.contains("hi there") == true)
        // Not kept for another.
        runs.snippet = Snippet(name: "y", command: "echo {word}")
        #expect(runs.values.isEmpty && !runs.isReady)
    }
}

/// These save, so they take turns with the others that do.
extension WorkspaceTests {
    private func filled(_ seconds: Double = 15, _ test: () -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) { if test() { return true }; try await Task.sleep(for: .milliseconds(50)) }
        return test()
    }

    /// One saved before there were blanks is typed as it always was, until you say otherwise.
    @Test func snippetsFromBeforeBlanks() throws {
        func old(_ command: String) throws -> Snippet { try JSONDecoder().decode(Snippet.self, from: Data(#"{"id":"1","name":"x","command":"\#(command)","runs":true}"#.utf8)) }
        let braces = try old("awk '{print}'"), plain = try old("ls")
        #expect(braces.blanks.isEmpty && braces.withAsks.asks == false && braces.preview(["print": "no"]) == "awk '{print}'")
        // With none yet, one you add now is asked for.
        #expect(plain.withAsks.asks == true)
        let workspace = Workspace()
        try workspace.save(braces)
        #expect(workspace.snippets.last?.asks == false)
        workspace.delete(braces)
        // With its braces gone, one you add later is asked for.
        var plainer = braces.withAsks
        plainer.command = "ls"
        #expect(plainer.withAsks.asks == true)
    }

    @Test func asksForBlanksThenTypes() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        let first = workspace.newTab()
        first.start(columns: 80, rows: 24)
        defer { workspace.end() }
        let mark = Folder.data.appendingPathComponent("blank-\(UUID().uuidString)"), one = Snippet(name: "Mark", command: "echo {word} > '\(mark.path)'", runs: true)
        defer { try? FileManager.default.removeItem(at: mark) }
        func made() -> String? { try? String(contentsOf: mark, encoding: .utf8) }
        #expect(try await filled { first.state == .atPrompt })
        // Cancelled.
        workspace.use(one)
        #expect(window.asked == [#"Run ["word"]"#])
        try await Task.sleep(for: .seconds(1))
        #expect(made() == nil)
        window.fills = ["word": "hello"]
        workspace.use(one)
        #expect(try await filled { made() == "hello\n" })
        // A link shows it, and you choose, then fill it in.
        try workspace.save(one)
        window.answer = 0
        workspace.show(snippet: one.id)
        #expect(window.copied == "echo hello > '\(mark.path)'" && window.asked.last == #"Copy ["word"]"#)
        workspace.delete(one)
    }
}
