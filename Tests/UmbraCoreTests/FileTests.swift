import Foundation
import Testing
@testable import UmbraCore

private let server = ["/usr/libexec/sftp-server", "/usr/lib/openssh/sftp-server"].first { FileManager.default.isExecutableFile(atPath: $0) }

@Suite final class TransferTests {
    let root: String, a: String, b: String
    let big = Data((0..<3_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 8) })

    init() throws {
        root = NSTemporaryDirectory() + "umbra-test-" + UUID().uuidString
        a = root + "/a"; b = root + "/b"
        for folder in [a + "/photos/été/deep", b] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try big.write(to: URL(fileURLWithPath: a + "/big.bin"))
        try Data().write(to: URL(fileURLWithPath: a + "/empty"))
        try Data("hi".utf8).write(to: URL(fileURLWithPath: a + "/photos/été/日本 one.txt"))
        try Data("#!/bin/sh".utf8).write(to: URL(fileURLWithPath: a + "/run.sh"))
        chmod(a + "/run.sh", 0o755)
        symlink(a + "/run.sh", a + "/photos/link.sh")
        symlink(a, a + "/photos/loop")
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func remote(_ place: String = "remote") throws -> RemoteFiles { try RemoteFiles([server!], place: place) { Problem($0) } }
    func data(_ path: String) -> Data? { FileManager.default.contents(atPath: path) }
    func leftovers() -> [String] { (FileManager.default.enumerator(atPath: root)?.allObjects as? [String] ?? []).filter { $0.hasSuffix("umbra-part") } }

    @Test(.enabled(if: server != nil), arguments: ["up", "down", "across", "here"]) func everythingArrives(way: String) throws {
        let local = LocalFiles()
        let from: FileSystem = way == "down" || way == "across" ? try remote("one") : local
        let to: FileSystem = way == "up" || way == "across" ? try remote("two") : local
        let done = try Transfer(from: from, to: to).copy(["big.bin", "empty", "photos", "run.sh"], in: a, into: b, clash: .replace)
        #expect(data(b + "/big.bin") == big)
        #expect(data(b + "/empty") == Data())
        #expect(data(b + "/photos/été/日本 one.txt") == Data("hi".utf8))
        #expect(FileManager.default.fileExists(atPath: b + "/photos/été/deep"))
        #expect(data(b + "/photos/link.sh") == Data("#!/bin/sh".utf8))
        #expect(FileManager.default.isExecutableFile(atPath: b + "/run.sh"))
        #expect(done.skipped == [a + "/photos/loop"] && done.files == 5 && done.done == done.total)
        #expect(leftovers().isEmpty)
        (from as? RemoteFiles)?.stop(); (to as? RemoteFiles)?.stop()
    }

    @Test(.enabled(if: server != nil)) func filesAlreadyThere() throws {
        let to = try remote()
        try Data("old".utf8).write(to: URL(fileURLWithPath: b + "/run.sh"))
        _ = try Transfer(from: LocalFiles(), to: to).copy(["run.sh"], in: a, into: b, clash: .skip)
        #expect(data(b + "/run.sh") == Data("old".utf8))
        _ = try Transfer(from: LocalFiles(), to: to).copy(["run.sh"], in: a, into: b, clash: .keepBoth)
        #expect(data(b + "/run.sh") == Data("old".utf8) && data(b + "/run 2.sh") == Data("#!/bin/sh".utf8))
        _ = try Transfer(from: LocalFiles(), to: to).copy(["run.sh"], in: a, into: b, clash: .replace)
        #expect(data(b + "/run.sh") == Data("#!/bin/sh".utf8))
    }

    @Test func whatMakesNoSenseIsRefused() throws {
        let local = LocalFiles()
        #expect(throws: Problem.self) { try Transfer(from: local, to: local).copy(["photos"], in: a, into: a + "/photos/été", clash: .replace) }
        #expect(throws: Problem.self) { try Transfer(from: local, to: local).copy(["big.bin"], in: a, into: a, clash: .replace) }
        #expect(throws: Problem.self) { try Transfer(from: local, to: local).copy(["../a"], in: a, into: b, clash: .replace) }
        try FileManager.default.createDirectory(atPath: b + "/big.bin", withIntermediateDirectories: true)
        #expect(throws: Problem.self) { try Transfer(from: local, to: local).copy(["big.bin"], in: a, into: b, clash: .replace) }
        #expect(data(a + "/big.bin") == big)
    }

    @Test(.enabled(if: server != nil)) func stoppingLeavesNothingHalfDone() throws {
        let box = Holder()
        let transfer = Transfer(from: LocalFiles(), to: try remote()) { if $0.done > 0 { box.transfer?.stop() } }
        box.transfer = transfer
        #expect(throws: Transfer.Stopped.self) { try transfer.copy(["big.bin"], in: a, into: b, clash: .replace) }
        #expect(data(b + "/big.bin") == nil)
        #expect(leftovers().isEmpty)
    }
    private final class Holder: @unchecked Sendable { var transfer: Transfer? }

    @Test(.enabled(if: server != nil)) func browsing() throws {
        let files = try remote()
        #expect(Set(try files.list(a).map(\.name)) == ["big.bin", "empty", "photos", "run.sh"])
        #expect(try files.list(a).first { $0.name == "big.bin" }?.size == UInt64(big.count))
        #expect(try files.list(a).first { $0.name == "photos" }?.kind == .folder)
        #expect(try files.entry(a + "/nothing") == nil)
        #expect(throws: Problem("nothing: it isn't there any more")) { try files.list(a + "/nothing") }
        try files.makeFolder(b + "/new")
        try files.rename(b + "/new", b + "/newer", replacing: false)
        #expect(throws: Problem.self) { try files.rename(a + "/empty", a + "/run.sh", replacing: false) }
        #expect(try files.list(b).map(\.name) == ["newer"])
        files.stop()
        #expect(throws: (any Error).self) { try files.list(a) }
    }

    @Test func aFailedConnectionSaysWhy() {
        #expect(throws: Problem("mini didn't accept your SSH key. Browsing files needs a key; passwords only work in a terminal.")) {
            try RemoteFiles(["/bin/sh", "-c", "echo 'me@mini: Permission denied (publickey).' >&2; exit 255"], place: "mini") { SSH.explain($0, SSHTarget(address: "mini")) }
        }
        #expect(throws: Problem.self) { try RemoteFiles(["/bin/sh", "-c", "echo Welcome to my computer"], place: "mini") { SSH.explain($0, SSHTarget(address: "mini")) } }
    }
}

@Suite struct HostTests {
    @Test func namesFromSSHSettings() {
        let config = SSHConfig("""
        # Host hidden
        Host github.com
            HostName github.com
        Host desktop pc
            HostName office-pc
            User admin
        Host *.example.com !bad
            User x
        host=mini
          HostName=100.64.0.7
        """)
        #expect(config.hosts.map(\.alias) == ["github.com", "desktop", "pc", "mini"])
        #expect(config.alias(for: ["office-pc", "100.64.0.8"]) == "desktop")
        #expect(config.alias(for: ["mini", "100.64.0.7"]) == "mini")
        #expect(config.alias(for: ["iphone"]) == nil)
    }

    @Test func nothingBecomesAnOption() throws {
        for address in ["-oProxyCommand=x", "", "a b", "a;b", "$(x)", "*"] { #expect(throws: Problem.self) { try SSH.shell(SSHTarget(address: address)) } }
        #expect(throws: Problem.self) { try SSH.shell(SSHTarget(address: "a", user: "-l")) }
        #expect(throws: Problem.self) { try SSH.files(SSHTarget(address: "a", port: 70000)) }
        #expect(try SSH.shell(SSHTarget(address: "mini", user: "me", port: 2222)).suffix(6) == ["-l", "me", "-p", "2222", "--", "mini"])
        #expect(try SSH.files(SSHTarget(address: "::1")).suffix(4) == ["-s", "--", "::1", "sftp"])
    }

    @Test @MainActor func typedAddresses() {
        #expect(Workspace.target("ssh me@mini:22") == SSHTarget(address: "mini", user: "me", port: 22))
        #expect(Workspace.target("mini") == SSHTarget(address: "mini"))
        #expect(Workspace.target("ssh -oX=y") == nil)
        #expect(Workspace.target("two words") == nil)
    }

    @Test func devices() throws {
        let status = #"""
        {"BackendState":"Running","Self":{"ID":"1","HostName":"MacBook","DNSName":"macbook.tail.ts.net.","OS":"macOS","UserID":7,"TailscaleIPs":["100.1.1.1"]},
        "Peer":{"a":{"ID":"2","HostName":"mini","DNSName":"mini.tail.ts.net.","OS":"linux","UserID":7,"TailscaleIPs":["100.1.1.2"],"Online":false},
        "b":{"ID":"3","HostName":"localhost","DNSName":"iphone.tail.ts.net.","OS":"iOS","UserID":7,"TailscaleIPs":["100.1.1.3"],"Online":true},
        "c":{"ID":"4","HostName":"theirs","DNSName":"theirs.tail.ts.net.","OS":"linux","UserID":8,"TailscaleIPs":["100.1.1.4"],"Online":true}}}
        """#
        let found = try #require(Tailnet.devices(Data(status.utf8)))
        #expect(found.map(\.name) == ["MacBook", "iphone", "mini"])
        #expect(found.map(\.isOnline) == [true, true, false] && found.map(\.takesSSH) == [true, false, true])
        #expect(Tailnet.devices(Data(#"{"BackendState":"Stopped"}"#.utf8)) == nil)
        #expect(Tailnet.devices(Data("oops".utf8)) == nil)
    }
}
