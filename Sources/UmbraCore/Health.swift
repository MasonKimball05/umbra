import Foundation

/// How a computer is doing, as it says itself. Numbers only, apart from where a disk is. What it can't say is nil, never zero.
public struct HealthReport: Equatable, Sendable {
    public struct Disk: Equatable, Sendable {
        /// Where it is there, such as `/` or `/srv`.
        var place: String
        var total: Double, free: Double
        /// Of what programs can use. On a Mac that counts everything the disk is shared with.
        var used: Double { total > 0 ? min(1, max(0, 1 - free / total)) : 0 }
        /// Both, as a tenth of a big disk is still a lot of room.
        var isNearlyFull: Bool { used > 0.9 && free < 25e9 }
        /// Well clear of it again, so a disk on the edge isn't news each time.
        var hasRoom: Bool { used < 0.88 || free > 30e9 }
    }
    public struct Row: Equatable, Sendable {
        public let name: String, words: String
        /// How full, for a bar.
        public var share: Double?
        public var isBad = false
    }

    var disks: [Disk] = []
    var uptime: Double?, load: Double?, cores: Double?
    var memory: Double?, memoryFree: Double?
    var updates: Int?, security: Int?
    var needsRestart = false

    /// Only looks. Nothing is fetched, changed or asked for as root: the updates are those it already knows of.
    static let ask = #"""
    PATH="$PATH:/usr/sbin:/sbin"; LC_ALL=C; export PATH LC_ALL
    echo umbra-start
    if [ "$(uname -s)" = Darwin ]; then
      boot=$(sysctl -n kern.boottime | sed 's/^{ sec = \([0-9]*\).*/\1/'); echo "uptime $(($(date +%s) - boot))"
      echo "load $(sysctl -n vm.loadavg | tr -d '{}')"; echo "cores $(sysctl -n hw.logicalcpu)"; echo "memory $(sysctl -n hw.memsize)"
      memory_pressure -Q 2>/dev/null | sed -n 's/^System-wide memory free percentage: *\([0-9]*\)%.*/share \1/p'
      known=$(defaults read /Library/Preferences/com.apple.SoftwareUpdate 2>/dev/null) && echo "updates $(printf '%s\n' "$known" | grep -c '"Display Name" = ')"
      df -Pk /
    else
      read up rest < /proc/uptime && echo "uptime $up"
      read load < /proc/loadavg && echo "load $load"
      echo "cores $(nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)"
      sed -n 's/^MemTotal: *\([0-9]*\) kB/total \1/p; s/^MemAvailable: *\([0-9]*\) kB/free \1/p' /proc/meminfo
      if [ -e /run/reboot-required ] || [ -e /var/run/reboot-required ]; then echo restart; fi
      if command -v apt-get >/dev/null 2>&1 && waiting=$(apt-get -s -o Debug::NoLocking=1 upgrade 2>/dev/null); then
        echo "updates $(printf '%s\n' "$waiting" | grep -c '^Inst ')"; echo "security $(printf '%s\n' "$waiting" | grep -c '^Inst .*-security')"
      fi
      disks=$(df -PkTl 2>/dev/null); [ -n "$disks" ] || disks=$(df -Pk /); printf '%s\n' "$disks"
    fi
    echo umbra-done
    """#

    private static let real: Set<String> = ["ext2", "ext3", "ext4", "xfs", "btrfs", "zfs", "f2fs", "jfs", "bcachefs", "vfat", "exfat", "ntfs", "ntfs3", "fuseblk"]

    /// nil when it couldn't say.
    static func read(_ text: String) -> HealthReport? {
        // What its shell prints as you sign in isn't part of it.
        guard let start = text.range(of: "umbra-start\n"), let end = text.range(of: "umbra-done", range: start.upperBound..<text.endIndex) else { return nil }
        var report = HealthReport(), hasTypes = false, isDisks = false, seen: [String: Int] = [:]
        for line in text[start.upperBound..<end.lowerBound].split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard let first = words.first else { continue }
            func number(_ at: Int = 1) -> Double? { words.indices.contains(at) ? Double(words[at]).flatMap { $0.isFinite && $0 >= 0 && $0 < 1e18 ? $0 : nil } : nil }
            // From its heading on, whatever a disk is called.
            switch isDisks ? "" : first {
            case "uptime": report.uptime = number()
            // Over the last five minutes: the first is jumpy.
            case "load": report.load = number(2)
            case "cores": report.cores = number().flatMap { $0 > 0 ? $0 : nil }
            case "memory": report.memory = number()
            case "share": report.memoryFree = number().flatMap { share in report.memory.map { $0 * min(100, share) / 100 } }
            case "total": report.memory = number().map { $0 * 1024 }
            case "free": report.memoryFree = number().map { $0 * 1024 }
            case "updates": report.updates = number().map { Int(min($0, 99_999)) }
            case "security": report.security = number().map { Int(min($0, 99_999)) }
            case "restart": report.needsRestart = true
            case "Filesystem": (isDisks, hasTypes) = (true, words.contains("Type"))
            default:
                let at = hasTypes ? 2 : 1
                guard isDisks, words.count > at + 4, !hasTypes || real.contains(words[1]) || words[(at + 4)...].elementsEqual(["/"]), let total = number(at), let free = number(at + 2), total > 0 else { continue }
                let place = Safety.line(words[(at + 4)...].joined(separator: " "), most: 60)
                // The same disk in several places counts once, where it's nearest the top.
                let source = hasTypes && words[1] == "zfs" ? String(first.prefix { $0 != "/" }) : first
                if let old = seen[source] { if place.count < report.disks[old].place.count { report.disks[old].place = place } } else {
                    guard report.disks.count < 20 else { continue }
                    seen[source] = report.disks.count
                    // Without the part only root may fill.
                    report.disks.append(Disk(place: place, total: hasTypes ? (number(at + 1) ?? total - free) * 1024 + free * 1024 : total * 1024, free: free * 1024))
                }
            }
        }
        report.disks.sort { ($0.place == "/" ? 0 : 1, $0.place) < ($1.place == "/" ? 0 : 1, $1.place) }
        return report
    }

    // MARK: In words

    var isNearlyFull: Bool { disks.contains(where: \.isNearlyFull) }
    /// The one thing worth knowing at a glance.
    var trouble: String? { isNearlyFull ? "Disk nearly full" : needsRestart ? "Needs a restart" : nil }

    static func size(_ bytes: Double) -> String { bytes >= 995e9 ? String(format: "%.1f TB", bytes / 1e12) : bytes >= 9.95e9 ? String(format: "%.0f GB", bytes / 1e9) : bytes >= 1e9 ? String(format: "%.1f GB", bytes / 1e9) : String(format: "%.0f MB", bytes / 1e6) }

    var up: String? {
        uptime.map { seconds in
            func some(_ count: Int, _ word: String) -> String { "Up \(count) \(word)\(count == 1 ? "" : "s")" }
            return seconds >= 86400 ? some(Int(seconds / 86400), "day") : seconds >= 3600 ? some(Int(seconds / 3600), "hour") : some(max(1, Int(seconds / 60)), "minute")
        }
    }

    public var rows: [Row] {
        // Small ones, such as what it starts from, only when they matter.
        var all = disks.filter { $0.place == "/" || $0.total > 5e9 || $0.isNearlyFull }.map { disk in
            Row(name: disk.place == "/" ? "Disk" : "Disk at \(disk.place)", words: "\(Self.size(disk.free)) free of \(Self.size(disk.total))" + (disk.isNearlyFull ? ". Nearly full" : ""), share: disk.used, isBad: disk.isNearlyFull)
        }
        if let memory, let memoryFree, memory > 0 { all.append(Row(name: "Memory", words: "\(Self.size(memoryFree)) free of \(Self.size(memory))", share: min(1, max(0, 1 - memoryFree / memory)))) }
        if let load, let cores {
            let each = load / cores
            all.append(Row(name: "Processor", words: each < 0.5 ? "Mostly idle" : each < 1 ? "Busy" : "Very busy"))
        }
        if let updates {
            let words = updates == 0 ? "None waiting" : "\(updates) waiting" + (security.map { $0 > 0 ? ", \($0) for security" : "" } ?? "")
            all.append(Row(name: "Updates", words: words))
        }
        if needsRestart { all.append(Row(name: "Restart", words: "Needed to finish an update", isBad: true)) }
        return all
    }
}

/// How your computers are doing. They're asked when you look, and regularly only where you chose that.
@MainActor public final class DeviceHealth {
    public struct Entry: Equatable, Sendable {
        /// The last one it gave, also when it didn't answer since.
        public internal(set) var report: HealthReport?
        public internal(set) var isChecking = false
        public internal(set) var problem: String?
        var checked: Date?, tried = Date.distantPast
        /// Asking again and again where you're turned away could lock you out.
        var isRefused = false
    }
    enum Answer: Sendable { case report(HealthReport), failed(String, isRefused: Bool) }

    public private(set) var entries: [String: Entry] = [:]
    /// The disks you've been told about. Kept, so it's news only once.
    private var told: [String]
    private let store = Store<[String]>(name: "health-told"), changed: () -> Void, alert: (Notice) -> Void, forget: (String) -> Void
    static let every = 1800.0
    /// For tests, which have no other computer.
    var ask: @Sendable (SSHTarget?, String) -> Answer = { DeviceHealth.asking($0, $1) }

    init(changed: @escaping () -> Void, alert: @escaping (Notice) -> Void, forget: @escaping (String) -> Void) {
        (self.changed, self.alert, self.forget) = (changed, alert, forget)
        told = store.load() ?? []
    }

    nonisolated private static func asking(_ target: SSHTarget?, _ name: String) -> Answer {
        do {
            let result = try Command.run(target.map { try SSH.asking($0, HealthReport.ask) } ?? ["/bin/sh", "-c", HealthReport.ask], seconds: 40), text = String(decoding: result.output, as: UTF8.self)
            return answer(result.code, text, result.problem, target, name)
        } catch { return .failed(error.localizedDescription, isRefused: false) }
    }
    nonisolated static func answer(_ code: Int32, _ text: String, _ problem: String, _ target: SSHTarget?, _ name: String) -> Answer {
        if let report = HealthReport.read(text) { return .report(report) }
        guard code == 255, let target else { return .failed("\(name) didn't say how it's doing. Umbra can ask Macs and Linux computers.", isRefused: false) }
        return .failed(SSH.explain(problem, target).localizedDescription, isRefused: ["Permission denied", "verification failed", "HAS CHANGED", "Too many authentication"].contains(where: problem.contains))
    }

    public var isChecking: Bool { entries.values.contains(where: \.isChecking) }

    public func check(_ machines: [Machine], isWatched: @escaping @MainActor (String) -> Bool) { for machine in machines where machine.isOnline { check(machine, isWatched: isWatched) } }

    func check(_ machine: Machine, isWatched: @escaping @MainActor (String) -> Bool) {
        let id = machine.id, target = machine.target, name = machine.name, ask = ask
        guard entries[id]?.isChecking != true else { return }
        entries[id, default: Entry()].isChecking = true
        entries[id]?.tried = Date()
        changed()
        Main.background { ask(target, name) } then: { [weak self] result in
            guard let self, case .success(let answer) = result else { return }
            var entry = entries[id] ?? Entry()
            entry.isChecking = false
            switch answer {
            case .report(let report): (entry.report, entry.checked, entry.problem, entry.isRefused) = (report, Date(), nil, false)
            case .failed(let why, let isRefused): (entry.problem, entry.isRefused) = (why, isRefused)
            }
            entries[id] = entry
            if case .report(let report) = answer, isWatched(id) { heed(report, machine) }
            changed()
        }
    }

    /// Those you chose that are due.
    func keepUp(_ machines: [Machine], now: Date = Date(), isWatched: @escaping @MainActor (String) -> Bool) {
        for machine in machines where machine.isOnline && isWatched(machine.id) {
            let entry = entries[machine.id]
            if entry?.isRefused != true, now.timeIntervalSince(entry?.tried ?? .distantPast) >= Self.every { check(machine, isWatched: isWatched) }
        }
    }

    // MARK: Alerts

    nonisolated static let mark = "health "

    /// Each disk by itself, so one that's always full doesn't hide another.
    nonisolated private static func key(_ id: String, _ place: String) -> String { id + "\n" + place }

    /// Once as a disk gets nearly full, and not again until it's had room.
    private func heed(_ report: HealthReport, _ machine: Machine) {
        // Your own name for it and a number: nothing that computer could word itself.
        let name = machine.target == nil ? "this computer" : "“\(Safety.line(machine.name, most: 40))”"
        for disk in report.disks {
            let key = Self.key(machine.id, disk.place), wasTold = told.contains(key)
            if disk.isNearlyFull, !wasTold {
                remember(told + [key])
                alert(Notice(session: Self.mark + key, title: "A disk is nearly full", words: "\(disk.place == "/" ? "The main disk" : "Another disk") on \(name) has \(HealthReport.size(disk.free)) free."))
            } else if wasTold, disk.hasRoom { forgetAbout([key]) }
        }
    }

    /// As you choose it, you're looking at how full it is.
    func watching(_ id: String, _ isOn: Bool) {
        forgetAbout(told.filter { $0.hasPrefix(Self.key(id, "")) })
        if isOn { remember(told + (entries[id]?.report?.disks.filter(\.isNearlyFull).map { Self.key(id, $0.place) } ?? [])) }
    }

    private func forgetAbout(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        remember(told.filter { !keys.contains($0) })
        for key in keys { forget(Self.mark + key) }
    }
    private func remember(_ new: [String]) {
        guard new != told else { return }
        told = new
        do { try store.save(told) } catch { Log.add("Umbra couldn't note which disks you know about", error) }
    }

    // MARK: In words

    /// Beside its name.
    public func words(_ machine: Machine) -> String {
        guard machine.isOnline else { return "Offline" }
        guard let entry = entries[machine.id] else { return "Not checked yet" }
        if entry.isChecking { return "Checking" }
        guard let checked = entry.checked else { return "" }
        let time = checked.formatted(date: Calendar.current.isDateInToday(checked) ? .omitted : .abbreviated, time: .shortened)
        return [entry.report?.up, entry.problem == nil ? "checked at \(time)" : "last checked at \(time)"].compactMap(\.self).joined(separator: ", ")
    }

    /// For its row in a sidebar, when something's wrong. An old answer may no longer be true.
    public func trouble(_ machine: Machine?) -> String? {
        guard let machine, machine.isOnline, let entry = entries[machine.id], let checked = entry.checked, Date().timeIntervalSince(checked) < 86400 else { return nil }
        return entry.report?.trouble
    }
}

extension Workspace {
    public var healthMachines: [Machine] { [thisMachine] + machines }

    /// Asks each one as it opens.
    public func showHealth() { checkHealth(); window?.showHealth() }
    public func checkHealth() { health.check(healthMachines) { [weak self] in self?.watches($0) == true } }
    func keepUpHealth() { health.keepUp(healthMachines) { [weak self] in self?.watches($0) == true } }

    public func watches(_ id: String) -> Bool { settings.watched.contains(id) }
    public func setWatches(_ isOn: Bool, on id: String) {
        guard isOn != watches(id) else { return }
        health.watching(id, isOn)
        settings.watched = settings.watched.filter { $0 != id } + (isOn ? [id] : [])
    }

    /// What's wrong with it, if anything, for its row in a sidebar.
    public func trouble(_ device: Device) -> String? { health.trouble(device.isMe ? thisMachine : machine(device)) }
    public func trouble(_ host: SavedHost) -> String? { health.trouble(machine(host)) }
    /// A sidebar draws again when this changes.
    public var troubles: String { healthMachines.compactMap { one in health.trouble(one).map { "\(one.id) \($0)" } }.joined(separator: "\n") }

    public static let healthWords = "Umbra asks over SSH and only looks: it changes and installs nothing. It asks when you open this. With Keep checking on, it also asks every 30 minutes while Umbra is open, and tells you when a disk is nearly full."
}
