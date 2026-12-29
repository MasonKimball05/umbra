import Foundation
import Testing
@testable import UmbraCore

@Suite struct UpdateTests {
    private func answer(_ version: String = "9.1.0", tag: String? = nil, link: String? = nil, digest: String? = "sha256:" + String(repeating: "a", count: 64), size: Int = 1000, extra: [String: Any] = [:], body: String = "") -> Data {
        let name = Updates.fileName(version)
        var asset: [String: Any] = ["name": name, "browser_download_url": link ?? Updates.place + "download/v\(version)/\(name)", "size": size]
        asset["digest"] = digest
        let all: [String: Any] = ["tag_name": tag ?? "v" + version, "body": body, "assets": [["name": "other.txt", "browser_download_url": "https://example.com/x", "size": 1], asset]]
        return try! JSONSerialization.data(withJSONObject: all.merging(extra) { $1 })
    }

    @Test func versionsAreComparedAsNumbers() {
        for (new, old) in [("0.1.10", "0.1.9"), ("0.2", "0.1.9"), ("1.0.0", "0.99.99"), ("0.1.1.1", "0.1.1"), ("27.1.0.0", "0.12.3"), ("27.1.4.0", "27.1.3.9"), ("27.1.10.0", "27.1.9.2"), ("27.2.0.0", "27.1.30.4"), ("28.1.0.0", "27.6.2.1")] { #expect(Updates.isNewer(new, than: old) && !Updates.isNewer(old, than: new)) }
        #expect(!Updates.isNewer("1.0", than: "1.0.0") && !Updates.isNewer("1.0.0", than: "1.0"))
    }

    @Test func aNewerReleaseIsFound() throws {
        let found = try #require(try Updates.newer(answer(), than: "0.1.1"))
        #expect(found.version == "9.1.0" && found.digest.count == 64 && found.page.hasSuffix("/releases/tag/v9.1.0"))
        #expect(try Updates.newer(answer(), than: "9.1.0") == nil)
        #expect(try Updates.newer(answer(), than: "9.2.0") == nil)
    }

    @Test func onlyWhatCanBeCheckedIsOffered() throws {
        let refused = [
            answer(link: "https://example.com/" + Updates.fileName("9.1.0")), answer(link: "http://github.com/MasonKimball05/umbra/releases/download/v9.1.0/" + Updates.fileName("9.1.0")),
            answer(link: Updates.place + "download/v9.0.0/" + Updates.fileName("9.1.0")), answer(digest: nil), answer(digest: "sha256:short"), answer(digest: "sha1:" + String(repeating: "a", count: 64)),
            answer(size: .max), answer(tag: "v9.1.0-beta"), answer(tag: "9.1.0"), answer(tag: "v9.1.0; rm -rf ~"), answer(tag: "v9.1.0\n"), answer(extra: ["draft": true]), answer(extra: ["prerelease": true]), answer(extra: ["assets": [Any]()]),
        ]
        for one in refused { #expect(try Updates.newer(one, than: "0.1.1") == nil) }
        #expect(throws: Problem.self) { try Updates.newer(Data("<html>Sign in to this network</html>".utf8), than: "0.1.1") }
    }

    @Test func whatsNewIsPlainLines() {
        let body = "Download it.\r\n\r\n## What's Changed\r\n* Faster **tabs** by @someone in https://github.com/a/b/pull/1\r\n- See [the guide](https://example.com)\r\n- odd\u{202e}\u{1b}[31m words\r\n* @new made their first contribution in https://x\r\n**Full Changelog**: https://x"
        let lines = Updates.changes(body)
        #expect(lines.count == 3 && lines[0] == "Faster tabs" && lines[1] == "See the guide")
        #expect(!lines[2].unicodeScalars.contains { $0.value == 0x202e || $0.value == 0x1b })
        #expect(Updates.changes((1...50).map { "- line \($0)" }.joined(separator: "\n")).count == 40)
    }

    @Test func aMacThatsTooOldIsTold() {
        func needs(_ line: String, _ have: String?) -> String? { Updates.needs("- A\n\n\(line)\n", have: have) }
        #expect(needs("<!-- needs macOS 27.0 -->", "26.4.1") == "macOS 27" && needs("<!-- needs macOS 26.0 -->", "26.0.0") == nil)
        #expect(needs("", "26.0") == nil && needs("<!-- needs macOS 27.0 -->", nil) == nil)
    }

    @Test func aChangedFileIsNoticed() throws {
        let folder = try Updates.privateFolder(), file = folder.appendingPathComponent("a")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("hello\n".utf8).write(to: file)
        let right = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
        #expect(Updates.matches(file, right))
        try Data("hellO\n".utf8).write(to: file)
        #expect(!Updates.matches(file, right))
    }

    #if os(macOS)
    /// A made-up Umbra.app, signed by nobody in particular.
    private func app(_ folder: URL, _ version: String, id: String = "com.masonkimball.Umbra") throws -> URL {
        let app = folder.appendingPathComponent(UUID().uuidString + "/Umbra.app"), inside = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: inside.path + "/Umbra")
        let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Umbra", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        #expect(try Command.run(["/usr/bin/codesign", "--force", "--sign", "-", app.path], seconds: 20).code == 0)
        return app
    }

    @Test func anAppNotSignedByTheMakerIsRefused() throws {
        let folder = try Updates.privateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = try app(folder, "0.1.1"), new = try app(folder, "9.1.0")
        #expect(Updates.team(old) == nil && Updates.problem(old) != nil)
        #expect(throws: Problem("The download isn't signed by Umbra's maker, so it wasn't installed.")) { try Updates.check(new, version: "9.1.0", against: old) }
        #expect(throws: Problem("The download isn't Umbra 9.1.0, so it wasn't installed.")) { try Updates.check(old, version: "9.1.0", against: old) }
        #expect(throws: Problem.self) { try Updates.check(try app(folder, "9.1.0", id: "com.example.other"), version: "9.1.0", against: old) }
        #expect(!Updates.isSigned(new, by: "ABCDE12345", id: "com.masonkimball.Umbra"))
        // Apple's own apps are signed, but not by a Developer ID.
        #expect(!Updates.isSigned(URL(fileURLWithPath: "/System/Applications/Calculator.app"), by: "", id: "com.apple.calculator"))
    }
    #endif
}
