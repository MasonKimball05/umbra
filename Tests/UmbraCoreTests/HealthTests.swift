import Foundation
import Testing
@testable import UmbraCore

@Suite struct HealthReportTests {
    private let linux = """
    Welcome! updates 99
    umbra-start
    uptime 488376.99
    load 0.17 0.06 0.02 1/758 2897252
    cores 4
    total 15584460
    free 12378508
    updates 3
    security 1
    Filesystem     Type     1024-blocks     Used Available Capacity Mounted on
    tmpfs          tmpfs        3116892     2816   3114076       1% /run
    /dev/nvme0n1p2 ext4       490048472 30883404 434198464       7% /
    /dev/nvme0n1p2 ext4       490048472 30883404 434198464       7% /var/copy
    efivarfs       efivarfs         192      120        68      65% /sys/firmware/efi/efivars
    /dev/nvme0n1p1 vfat         1098632     6452   1092180       1% /boot/efi
    /dev/sda1      xfs        100000000 98000000   2000000      98% /srv/my files
    umbra-done
    """
    private let mac = """
    umbra-start
    uptime 1600000
    load  3.22 3.26 3.15
    cores 10
    memory 17179869184
    share 41
    updates 2
    Filesystem     1024-blocks     Used Available Capacity  Mounted on
    /dev/disk3s1s1   482797652 13436972  41574684    25%    /
    umbra-done
    """

    @Test func linuxReport() throws {
        let report = try #require(HealthReport.read(linux))
        #expect(report.disks.map(\.place) == ["/", "/boot/efi", "/srv/my files"])
        #expect(report.updates == 3 && report.security == 1 && !report.needsRestart && report.up == "Up 5 days")
        #expect(report.rows.map(\.name) == ["Disk", "Disk at /srv/my files", "Memory", "Processor", "Updates"])
        #expect(report.rows[0].words == "445 GB free of 476 GB" && !report.rows[0].isBad && report.rows[0].share! < 0.08)
        #expect(report.rows[1].isBad && report.trouble == "Disk nearly full")
        #expect(report.rows[3].words == "Mostly idle" && report.rows[4].words == "3 waiting, 1 for security")
    }

    /// The main disk always counts, and a disk's name is never taken for something else.
    @Test func oddDisks() throws {
        let report = try #require(HealthReport.read("umbra-start\ntotal 1000\nfree 500\nFilesystem Type 1024-blocks Used Available Capacity Mounted on\noverlay overlay 50000000 10000000 40000000 20% /\noverlay overlay 50000000 10000000 40000000 20% /var/lib/x\nrestart zfs 50000000 10000000 40000000 20% /tank\ntotal zfs 90000000 10000000 80000000 20% /pool\numbra-done"))
        #expect(report.disks.map(\.place) == ["/", "/pool", "/tank"] && !report.needsRestart && report.memory == 1_024_000)
    }

    /// The Capacity column says 25%, but the disk is shared with what's in its other parts.
    @Test func macReport() throws {
        let report = try #require(HealthReport.read(mac)), disk = report.disks[0]
        #expect(disk.used > 0.91 && !disk.isNearlyFull && report.trouble == nil)
        #expect(report.rows.map(\.name) == ["Disk", "Memory", "Processor", "Updates"] && report.rows[1].words == "7.0 GB free of 17 GB")
    }

    @Test func unknownStaysUnknown() throws {
        #expect(HealthReport.read("") == nil && HealthReport.read("umbra-start\nuptime 5") == nil)
        let report = try #require(HealthReport.read("umbra-start\nuptime x\nload 1\ncores 0\nupdates -3\nupdates nan\nrestart\numbra-done"))
        #expect(report.updates == nil && report.uptime == nil && report.load == nil && report.cores == nil && report.rows.map(\.name) == ["Restart"])
        #expect(report.trouble == "Needs a restart")
    }

    @Test func nearlyFull() {
        func disk(_ total: Double, _ free: Double) -> HealthReport.Disk { .init(place: "/", total: total, free: free) }
        #expect(disk(500e9, 20e9).isNearlyFull && !disk(500e9, 41e9).isNearlyFull && !disk(4e12, 200e9).isNearlyFull && !disk(20e9, 5e9).isNearlyFull && disk(2e9, 0.1e9).isNearlyFull)
        #expect(!disk(500e9, 27e9).hasRoom && disk(500e9, 31e9).hasRoom && disk(20e9, 5e9).hasRoom && !disk(0, 0).isNearlyFull)
    }

    @Test func refusals() throws {
        let target = SSHTarget(address: "mini")
        func refused(_ words: String) -> Bool? { if case .failed(_, let isRefused) = DeviceHealth.answer(255, "", words, target, "mini") { isRefused } else { nil } }
        #expect(refused("me@mini: Permission denied (publickey).") == true && refused("Host key verification failed.") == true && refused("connect to host mini port 22: Operation timed out") == false)
        #expect(try SSH.asking(target, "echo 'a'").last == #"exec /bin/sh -c 'echo '\''a'\'''"#)
    }

    /// The real question, asked of this computer.
    @Test func asksThisOne() throws {
        let result = try Command.run(["/bin/sh", "-c", HealthReport.ask], seconds: 40)
        let report = try #require(HealthReport.read(String(decoding: result.output, as: UTF8.self)))
        #expect(report.disks.first?.place == "/" && report.uptime ?? 0 > 0 && report.cores ?? 0 > 0 && report.load != nil)
        #expect(report.memory ?? 0 > 1e8 && report.memoryFree ?? 1 > 0 && report.memoryFree ?? 0 <= report.memory!)
    }
}

extension WorkspaceTests {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var kept: DeviceHealth.Answer, count = 0
        init(_ answer: DeviceHealth.Answer) { kept = answer }
        var answer: DeviceHealth.Answer { get { lock.withLock { kept } } set { lock.withLock { kept = newValue } } }
        var asked: Int { lock.withLock { count } }
        func ask() -> DeviceHealth.Answer { lock.withLock { count += 1; return kept } }
    }

    @Test func healthAlertsOnce() async throws {
        func report(_ free: Double) -> DeviceHealth.Answer { .report(HealthReport(disks: [.init(place: "/", total: 500e9, free: free)])) }
        func settle(_ health: DeviceHealth) async throws { while health.isChecking { try await Task.sleep(for: .milliseconds(10)) } }
        let workspace = Workspace(), window = FakeWindow(), health = workspace.health, box = Box(report(10e9))
        workspace.window = window
        health.ask = { _, _ in box.ask() }
        // Not asked for, so nothing happens.
        workspace.keepUpHealth()
        #expect(box.asked == 0 && health.words(workspace.thisMachine) == "Not checked yet")
        workspace.showHealth()
        try await settle(health)
        #expect(window.shown.contains("health") && window.notices.isEmpty && workspace.troubles.hasSuffix("Disk nearly full"))
        // You could see it as you chose it.
        workspace.setWatches(true, on: "")
        workspace.checkHealth()
        try await settle(health)
        #expect(window.notices.isEmpty)
        for (free, count) in [(40e9, 0), (10e9, 1), (27e9, 1), (10e9, 1), (40e9, 0), (10e9, 1)] {
            box.answer = report(free)
            workspace.checkHealth()
            try await settle(health)
            #expect(window.notices.count == count)
        }
        #expect(window.notices[0].words == "The main disk on this computer has 10 GB free.")
        // One that stays full doesn't hide the next, nor that one's end.
        for (free, count) in [(40e9, 1), (10e9, 2), (40e9, 1)] {
            box.answer = .report(HealthReport(disks: [.init(place: "/", total: 500e9, free: free), .init(place: "/backup", total: 500e9, free: 5e9)]))
            workspace.checkHealth()
            try await settle(health)
            #expect(window.notices.count == count && window.notices[0].words == "Another disk on this computer has 5.0 GB free.")
        }
        box.answer = report(10e9)
        workspace.checkHealth()
        try await settle(health)
        #expect(window.notices.count == 2)
        // Not due yet, then due, then turned away: not again by itself.
        var asked = box.asked
        let soon = Date().addingTimeInterval(DeviceHealth.every + 5)
        workspace.keepUpHealth()
        #expect(box.asked == asked && !health.isChecking)
        box.answer = .failed("No", isRefused: true)
        health.keepUp([workspace.thisMachine], now: soon) { _ in true }
        try await settle(health)
        #expect(box.asked == asked + 1 && health.entries[""]?.problem == "No" && health.entries[""]?.report != nil)
        asked = box.asked
        health.keepUp([workspace.thisMachine], now: soon.addingTimeInterval(9999)) { _ in true }
        #expect(box.asked == asked && !health.isChecking)
        // Kept, and news only once after a restart too.
        let next = Workspace(), other = FakeWindow()
        next.window = other
        box.answer = report(10e9)
        next.health.ask = { _, _ in box.ask() }
        #expect(next.watches(""))
        next.keepUpHealth()
        try await settle(next.health)
        #expect(other.notices.isEmpty && next.health.entries[""]?.report != nil)
        window.shown = []
        workspace.go(to: window.notices[0].session)
        #expect(window.shown.contains("health"))
        try await settle(health)
        workspace.setWatches(false, on: "")
        #expect(window.notices.isEmpty && !workspace.watches(""))
    }
}
