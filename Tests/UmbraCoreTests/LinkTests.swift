import Foundation
import Testing
@testable import UmbraCore

@Suite struct LinkTests {
    @Test func whatLinksMayAsk() {
        #expect(UmbraLink("umbra://open?folder=/Users/a/My%20Work%26more") == .folder("/Users/a/My Work&more"))
        #expect(UmbraLink("umbra://open?device=Mason%E2%80%99s%20Mac") == .terminal(device: "Mason’s Mac"))
        #expect(UmbraLink("UMBRA://Files?device=mini") == .files(device: "mini"))
        #expect(UmbraLink("umbra://web?device=mini&port=8090") == .web(device: "mini", port: 8090))
        #expect(UmbraLink("umbra://web?device=mini") == .web(device: "mini", port: nil))
        #expect(UmbraLink("umbra://workspace?id=x&name=Morning") == .workspace(id: "x", name: "Morning"))
        #expect(UmbraLink("umbra://") == .front && UmbraLink("umbra://open") == .front)
        for bad in ["umbra://run?command=ls", "umbra://web?device=mini&port=99999", "umbra://web?device=mini&port=x", "umbra://files", "hop://open", "umbra://workspace", ""] { #expect(UmbraLink(bad) == nil, "\(bad)") }
        // A command that comes along is left out, not run.
        #expect(UmbraLink("umbra://open?device=mini&command=ls") == .terminal(device: "mini"))
    }

    @Test func linksToOtherApps() throws {
        // What's in a page's address can't choose the Space.
        let page = OtherApp.page("http://localhost:8090/?a=1&space=Bank#x", space: "My Work")
        #expect(page == "eclipse-browser://open?url=http%3A//localhost%3A8090/%3Fa%3D1%26space%3DBank%23x&space=My%20Work")
        let items = try #require(URLComponents(string: page)?.queryItems)
        #expect(items.map(\.name) == ["url", "space"] && items[0].value == "http://localhost:8090/?a=1&space=Bank#x")
        let ask = OtherApp.ask(String(repeating: "a", count: 30_000) + "1 + 1 & é\nend", question: "Why?")
        let sent = try #require(URLComponents(string: ask)?.queryItems)
        #expect(sent.last?.value?.count == 20_000 && sent.last?.value?.hasSuffix("1 + 1 & é\nend") == true && sent[0].value == "Why?")
        #expect(ask.contains("%2B") && URL(string: ask) != nil)
    }

    @Test func filesWithLines() throws {
        let folder = NSTemporaryDirectory() + "umbra-spot-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        for name in ["src/app.py", "odd:7", "a b.txt"] { try Data().write(to: URL(fileURLWithPath: folder + "/" + name)) }
        func spot(_ text: String) -> String? { FileSpot(text, in: folder).map { "\(Path.name($0.path)) \($0.line ?? 0) \($0.column ?? 0)" } }
        #expect(spot("src/app.py") == "app.py 0 0" && spot("src/app.py:12") == "app.py 12 0" && spot(" src/app.py:12:5: ") == "app.py 12 5")
        #expect(spot("(\(folder)/src/app.py:3)") == "app.py 3 0" && spot("odd:7") == "odd:7 0 0" && spot("odd:7:2") == "odd:7 2 0" && spot("a b.txt") == "a b.txt 0 0")
        #expect(spot("src") == "src 0 0" && spot("nothing.py:3") == nil && spot("") == nil && spot("a\nb") == nil && spot(":3") == nil)
        #expect(OtherApp.file(try #require(FileSpot("a b.txt:4", in: folder)), scheme: "perihelion").hasSuffix("/a%20b.txt&line=4"))
    }
}

extension WorkspaceTests {
    private func begun() throws -> (Workspace, FakeWindow) {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        window.schemes = ["hop", "eclipse-browser", "perihelion"]
        workspace.begin()
        workspace.newTab(.local(folder: "/usr"))
        return (workspace, window)
    }

    @Test func linksOpenThings() async throws {
        let workspace = Workspace(), window = FakeWindow()
        workspace.window = window
        defer { workspace.end() }
        // One that comes first waits.
        workspace.follow(link: "umbra://open?folder=/usr")
        #expect(workspace.tabs.isEmpty)
        workspace.begin()
        #expect(workspace.tabs.count == 2 && workspace.session?.place == .local(folder: "/usr"))
        workspace.follow(link: "umbra://open?folder=/etc/hosts")
        #expect(workspace.session?.place == .local(folder: "/etc"))
        workspace.follow(link: "umbra://open?folder=/not/here")
        workspace.follow(link: "umbra://run?command=ls")
        #expect(workspace.tabs.count == 3 && window.told == ["Umbra can't find that folder", "Umbra can't open that link"])

        try workspace.save(SavedHost(name: "Test Box", address: "127.0.0.1", port: 9))
        var other = SavedHost(name: "Runs", address: "127.0.0.1", port: 19)
        other.command = "tmux attach"
        try workspace.save(other)
        workspace.follow(link: "umbra://open?device=test%20box")
        #expect(workspace.tabs.count == 4 && window.asked.isEmpty)
        // Its own command only runs when you say so.
        window.says = false
        workspace.follow(link: "umbra://open?device=Runs")
        #expect(workspace.tabs.count == 4 && window.asked == ["Connect to “Runs”?"])
        window.says = true
        workspace.follow(link: "umbra://open?device=Runs")
        #expect(workspace.tabs.count == 5)
        #expect(try await until { workspace.knowsDevices })
        workspace.follow(link: "umbra://open?device=nowhere")
        #expect(workspace.tabs.count == 5 && window.told.last == "Umbra can't find that device")

        // A port is only opened when you say so. The list of them is only looked at.
        workspace.follow(link: "umbra://web?device=test%20box")
        #expect(workspace.webApps.machine?.name == "Test Box" && workspace.webApps.tunnels.isEmpty)
        window.says = false
        workspace.follow(link: "umbra://web?device=test%20box&port=8090")
        #expect(workspace.webApps.tunnels.isEmpty && window.asked.last == "Open port 8090 on “Test Box”?")
        window.says = true
        workspace.follow(link: "umbra://web?device=test%20box&port=8090")
        #expect(workspace.webApps.tunnels.map(\.listener.port) == [8090])

        // The same links are in the list, which is only yours to read.
        window.typed = "Morning"
        workspace.saveSet()
        let file = Folder.data.appendingPathComponent("links.json")
        let list = try JSONDecoder().decode(LinkList.self, from: Data(contentsOf: file))
        #expect(list.version == 1 && list.devices.contains { $0.link == "umbra://open?device=Test%20Box" } && list.workspaces.map(\.name) == ["Morning"])
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("tmux"))
        let before = workspace.tabs.count
        window.says = false
        workspace.follow(link: list.workspaces[0].link)
        #expect(workspace.tabs.count == before && window.asked.last == "Open the workspace “Morning”?")
        window.says = true
        workspace.follow(link: list.workspaces[0].link)
        #expect(workspace.tabs.count > before)
        workspace.delete(workspace.sets[0])
        #expect(try JSONDecoder().decode(LinkList.self, from: Data(contentsOf: file)).workspaces.isEmpty)
    }

    @Test func sendingToOtherApps() async throws {
        let (workspace, window) = try begun()
        defer { workspace.end() }
        #expect(workspace.apps == [.hop, .eclipse, .perihelion] && workspace.sending.map(\.title) == ["Ask Claude in Hop", "Open in Perihelion"])
        #expect(workspace.address(for: "https://a.example") == "https://a.example")
        (workspace.settings.pagesInEclipse, workspace.settings.eclipseSpace) = (true, " Work ")
        #expect(workspace.address(for: "https://a.example") == "eclipse-browser://open?url=https%3A//a.example&space=Work")
        #expect(workspace.address(for: "mailto:a@b.example") == "mailto:a@b.example" && workspace.address(for: "hop://ask") == "hop://ask")
        window.selection = "password=hunter22\u{202E}\tbad"
        workspace.askHop()
        let sent = URLComponents(string: window.opened)?.queryItems?.last?.value
        #expect(window.opened.hasPrefix("hop://ask?") && sent?.contains("hunter22") == false && sent?.contains("\u{202E}") == false && sent?.contains("bad") == true)
        window.selection = nil
        window.selection = "bin/env:3"
        workspace.openInPerihelion()
        #expect(window.opened == "perihelion://open?path=/usr/bin/env&line=3")
        window.selection = "just words"
        workspace.openInPerihelion()
        #expect(window.opened == "perihelion://open?path=/usr")
        // The new app takes the old links too, and the new ones come first. An older Loom takes only its own.
        window.schemes = ["perihelion", "loom"]
        workspace.showInPerihelion("/usr")
        #expect(window.opened == "perihelion://open?path=/usr")
        window.schemes = ["loom"]
        workspace.findApps()
        #expect(workspace.apps == [.perihelion] && workspace.sending.map(\.title) == ["Open in Perihelion"])
        workspace.openInPerihelion()
        #expect(window.opened == "loom://open?path=/usr")
        let file = NSTemporaryDirectory() + "umbra-click-\(UUID().uuidString).py"
        try Data().write(to: URL(fileURLWithPath: file))
        defer { try? FileManager.default.removeItem(atPath: file) }
        let session = try #require(workspace.session)
        #expect(workspace.openFile(in: file + ":3", at: 2, of: session) && window.opened.hasPrefix("loom://open?path=/") && window.opened.hasSuffix(".py&line=3"))
        window.schemes = []
        workspace.findApps()
        #expect(workspace.sending.isEmpty && workspace.address(for: "https://a.example") == "https://a.example")
    }
}

@Suite struct FileLinkTests {
    private func found(_ text: String) -> [String] { FileLink.all(in: text).map { "\($0.path) \($0.line ?? 0) \($0.column ?? 0)" } }

    @Test func namesInALine() {
        #expect(found("app.py:12:5: E999 oops") == ["app.py 12 5"] && found("  --> src/main.rs:2:18") == ["src/main.rs 2 18"])
        #expect(found("  File \"/a b/views.py\", line 42, in index") == ["/a b/views.py 42 0"])
        #expect(found("src/a.ts(12,5): error TS2304: no") == ["src/a.ts 12 5"] && found("at f (/a/b.js:3:14)") == ["/a/b.js 3 14"])
        #expect(found("modified:   Sources/App.swift, ./x/y.txt and ~/z.md:1") == ["Sources/App.swift 0 0", "./x/y.txt 0 0", "~/z.md 1 0"])
        // Not web addresses, versions, times or plain words.
        for text in ["http://a.example:80/x.py:3", "see https://a.example/b/c.html now", "at 12:30:15", "version 1.2.3", "Done. Next:4", "", "localhost:8090", "a.b"] { #expect(found(text) == [], "\(text)") }
        #expect(FileLink.all(in: "é src/a.py:1").first?.range == 2..<12)
        #expect(FileLink.all(in: String(repeating: "a/", count: 4000)).isEmpty)
    }

    @Test func errorsForPerihelion() throws {
        let folder = NSTemporaryDirectory() + "umbra-errors-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        for name in ["src/app.py", "src/main.rs", "a.ts"] { try Data().write(to: URL(fileURLWithPath: folder + "/" + name)) }
        func items(_ text: String) -> [String] { FileErrors(text, in: folder).items.map { "\($0.path) \($0.line) \($0.col ?? 0) \($0.kind) \($0.message ?? "-")" } }
        #expect(items("src/app.py:3:1: error: bad\nsrc/app.py:3:1: error: bad\nsrc/app.py:4:2: warning: hm\nsrc/app.py:4:2: note: here\ngone.py:1: error: x") == ["src/app.py 3 1 error bad", "src/app.py 4 2 warning hm"])
        #expect(items("error[E0308]: mismatched types\n --> src/main.rs:2:18\n  |\nwarning: unused\n --> src/main.rs:9:1") == ["src/main.rs 2 18 error [E0308]: mismatched types", "src/main.rs 9 1 warning unused"])
        #expect(items("Traceback (most recent call last):\n  File \"src/app.py\", line 9, in <module>\n    go()\n  File \"src/app.py\", line 4, in go\n    x\nNameError: name 'x' is not defined\n") == ["src/app.py 9 0 error in <module>", "src/app.py 4 0 error NameError: name 'x' is not defined"])
        #expect(items("a.ts(12,5): error TS2304: Cannot find name 'x'.") == ["a.ts 12 5 error TS2304: Cannot find name 'x'."])
        #expect(items("All good") == [])
        #expect(items("src/app.py:3: password=hunter22")[0].contains("hunter22") == false)

        let many = FileErrors((1...900).map { "src/app.py:\($0): \(String(repeating: "é\"", count: 100))" }.joined(separator: "\n"), in: folder)
        #expect(many.items.count == 200 && many.link(scheme: "perihelion").utf8.count <= 60_000 && many.link(scheme: "perihelion").utf8.count > 40_000)
        let link = FileErrors("src/app.py:3:1: error: a + b & c", in: folder).link(scheme: "perihelion")
        let list = try #require(URLComponents(string: link)?.queryItems?.first?.value)
        #expect(link.hasPrefix("perihelion://errors?list=%7B") && !link.contains("+"))
        #expect(list == "{\"folder\":\"\(folder)\",\"items\":[{\"col\":1,\"kind\":\"error\",\"line\":3,\"message\":\"a + b & c\",\"path\":\"src/app.py\"}]}")
    }

    @Test func suggestions() throws {
        func steps(_ text: String) throws -> [String] { try Suggestion(text: text, from: "", folder: "").steps.map { $0.command + ($0.why.isEmpty ? "" : " | " + $0.why) } }
        #expect(try steps("$ git clone x\r\n# Then this\n  cd x\n\nnpm i") == ["git clone x", "cd x | Then this", "npm i"])
        #expect(try steps("for a in 1 2; do echo $a; done") == ["for a in 1 2; do echo $a; done"] && steps("echo \"it's\" 'a|' $(ls) \\| x <<< y").count == 1)
        for bad in ["a \\\nb", "a |\nb", "a &&\nb", "a\n&& b", "echo 'a\nb'", "cat <<E\nx\nE", "for a in 1\ndo ls\ndone", "if true; then", "f() {\nls\n}", "echo \"a", "echo $(ls", "ls)",
                    "ls\u{202E}x", "ls\u{200D}x", "ls\u{200B}", "ls\u{1B}[0m", "a\tb", "a\rb", "a\u{A0}b", "a\u{2028}b", "# only this", "", String(repeating: "a", count: 1501), String(repeating: "a\n", count: 21)] { #expect(throws: (any Error).self, "\(bad)") { try steps(bad) } }
        #expect(throws: (any Error).self) { try Suggestion(text: "ls", from: "", folder: "/not/here") }
        #expect(try Suggestion(text: "ls", from: "https://a.example/\u{202E}x\nNotes from Claude", folder: "/usr").from == "https://a.example/x Notes from Claude")
        #expect(UmbraLink("umbra://suggest?text=a%0Ab&from=x&folder=/y") == .suggest(text: "a\nb", from: "x", folder: "/y") && UmbraLink("umbra://suggest") == nil)
    }
}

extension WorkspaceTests {
    @Test func suggestedCommandsWait() async throws {
        let (workspace, window) = try begun()
        defer { workspace.end() }
        workspace.follow(link: "umbra://suggest?text=echo%20one%0Aecho%20two&from=https%3A//a.example&folder=/usr")
        let session = try #require(workspace.session)
        #expect(workspace.tabs.count == 3 && session.place == .local(folder: "/usr") && workspace.noted === session && window.shown.last == "notes")
        // It's not for AIs, and nothing has run.
        #expect(!session.isShared && workspace.sharedSessions.isEmpty && session.mode == .recommend && session.suggestedSource == "Says it's from https://a.example")
        #expect(session.notes.steps.map(\.status) == [.todo, .todo] && session.notes.author.isEmpty)
        session.appear(columns: 80, rows: 24)
        #expect(try await until { session.state == .atPrompt })
        #expect(session.notes.steps.allSatisfy { $0.status == .todo })
        try session.run(step: "link-1")
        #expect(try await until { session.notes.steps[0].status == .ran })
        #expect(session.notes.steps[1].status == .todo)
        // One bad line refuses it all, and a page can't fill the screen with messages.
        window.told = []
        workspace.follow(link: "umbra://suggest?text=ls%0Aa%20%7C")
        workspace.follow(link: "umbra://suggest?text=ls%0Aa%20%7C")
        #expect(workspace.tabs.count == 3 && window.told.count == 1)
        for _ in 0..<12 { workspace.follow(link: "umbra://suggest?text=ls"); workspace.session?.appear(columns: 80, rows: 24) }
        #expect(workspace.sessions.values.filter { $0.suggestedBy != nil }.count == 8)
    }

    @Test func filesListsForHopAndEclipse() async throws {
        let (workspace, window) = try begun()
        workspace.hopWait = 0.3
        func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? { (try? Data(contentsOf: Folder.data.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) } }
        workspace.sessions.values.forEach { $0.programTitle = "deploy --token abc" }
        workspace.publishTabs()
        let tabs = try #require(read("tabs-open.json", TabList.self)), session = workspace.tabs[0].focused
        #expect(tabs.tabs.count == 2 && tabs.app == ProcessInfo.processInfo.processIdentifier)
        #expect(tabs.tabs[1].name == "usr" && !tabs.tabs.contains { $0.name.contains("deploy") })
        #expect(workspace.selected == 1)
        workspace.follow(link: tabs.tabs[0].link)
        #expect(workspace.selected == 0)
        workspace.follow(link: "umbra://tab?id=\(session)")
        #expect(window.told.last == "That terminal is closed")

        // Snippets: only when you say so, only names, and never a name made of the command.
        try workspace.save(Snippet(name: "Deploy", command: "deploy --token=abc123", runs: true))
        try workspace.save(Snippet(name: "", command: "curl -H secret123"))
        #expect(read("links.json", LinkList.self)?.snippets == nil)
        workspace.settings.snippetsInHop = true
        let list = try #require(read("links.json", LinkList.self))
        #expect(list.snippets?.map(\.name) == ["Deploy", "Unnamed snippet"] && list.can == ["snippet", "suggest", "tab"] && list.webApps == [])
        let text = try String(contentsOf: Folder.data.appendingPathComponent("links.json"), encoding: .utf8)
        var edited = workspace.snippets[1]
        edited.command = "ls"
        try workspace.save(edited)
        #expect(workspace.snippets[1].name == "ls" && read("links.json", LinkList.self)?.snippets?[1].name == "Unnamed snippet")
        #expect(!text.contains("abc123") && !text.contains("secret123"))
        window.answer = 0
        workspace.follow(link: try #require(list.snippets).first!.link)
        #expect(window.asked.last == "Deploy" && window.copied == "deploy --token=abc123")
        workspace.settings.snippetsInHop = false
        #expect(read("links.json", LinkList.self)?.snippets == nil)

        // Alerts: Umbra's own until you choose Hop, and whenever Hop doesn't say it showed one.
        let one = try #require(workspace.sessions[workspace.tabs[1].focused]), notice = Notice(session: one.id, title: "A command failed", words: "")
        func alert() { one.attention = .failed; workspace.alert(notice, .failed, about: one) }
        alert()
        #expect(window.notices.count == 1 && read("alerts.json", AlertList.self) == nil)
        workspace.settings.alertsInHop = true
        window.notices = []
        alert()
        let now = try #require(read("alerts.json", AlertList.self)?.alerts)
        #expect(window.notices.isEmpty && now.count == 1 && now[0].kind == "failed" && now[0].tab == "usr" && now[0].link == tabs.tabs[1].link)
        #expect(try await until { window.notices.count == 1 })
        window.notices = []
        alert()
        let next = try #require(read("alerts.json", AlertList.self)?.alerts)
        #expect(next.count == 1 && next[0].id != now[0].id)
        try Data("{\"version\":1,\"shown\":[\"\(next[0].id)\"]}".utf8).write(to: Folder.data.appendingPathComponent("alerts-shown.json"))
        try await Task.sleep(for: .seconds(0.6))
        #expect(window.notices.isEmpty)
        workspace.forgetAlert(one.id)
        #expect(read("alerts.json", AlertList.self)?.alerts.isEmpty == true)
        workspace.end()
        #expect(read("alerts.json", AlertList.self) == nil && read("tabs-open.json", TabList.self) == nil)
    }
}
