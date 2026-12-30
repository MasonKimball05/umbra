import Foundation

/// How something slow is going, for a progress bar and the words by it.
public struct Progress: Equatable, Sendable {
    /// From 0 to 1. nil while that can't be told.
    public var fraction: Double?
    public var title = "", detail = ""
    /// Only how long it still takes, once that can be told.
    public var left = ""
    public var canPause = false, isPaused = false
}

/// A release's file coming in. A connection that drops or goes quiet is made again and carries on from what's here.
/// Whatever came, only the exact file GitHub has is ever used.
final class Download: @unchecked Sendable {
    enum Phase { case connecting, downloading, waiting, checking }
    struct Canceled: Error {}

    let link: URL, file: URL, digest: String, total: Int
    private let command: @Sendable (URL, URL) -> [String]
    /// Seconds before each new try. They start over once anything comes in.
    private let waits: [Double]
    /// Seconds with nothing coming in before the connection is made again.
    private let patience: Double

    private let lock = NSLock()
    private var process: Child?
    private var phase = Phase.connecting, isPaused = false, isCanceled = false
    private var tries = 0, why = "", done = 0
    private var began = Date(), heard = Date(), seen: [(Date, Int)] = []

    init(_ link: URL, to file: URL, digest: String, total: Int, waits: [Double] = [2, 5, 10, 20, 30], patience: Double = 30, command: @escaping @Sendable (URL, URL) -> [String] = Download.command) {
        (self.link, self.file, self.digest, self.total, self.waits, self.patience, self.command) = (link, file, digest, total, waits, patience, command)
    }

    #if os(macOS)
    static let canPause = true
    static let command: @Sendable (URL, URL) -> [String] = { link, file in
        ["/usr/bin/curl", "--silent", "--show-error", "--fail", "--location", "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "20", "--max-filesize", String(Updates.most), "--user-agent", "Umbra", "--continue-at", "-", "--output", file.path, link.absoluteString]
    }
    #else
    /// apt may start over rather than carry on, so it isn't offered.
    static let canPause = false
    // Part of every Ubuntu.
    static let command: @Sendable (URL, URL) -> [String] = { link, file in
        ["/usr/lib/apt/apt-helper", "-o", "Acquire::https::User-Agent=Umbra", "-o", "Acquire::Retries=0", "-o", "Acquire::https::Timeout=20", "download-file", link.absoluteString, file.path]
    }
    #endif

    // MARK: From the window's thread

    func cancel() { lock.withLock { isCanceled = true; process.map(Self.end) } }
    func pause(_ on: Bool) { lock.withLock { isPaused = on; if on, phase == .downloading || phase == .connecting { process.map(Self.end) } } }

    var isChecking: Bool { lock.withLock { phase == .checking } }
    func view(_ now: Date = Date()) -> Progress {
        lock.withLock { Self.view(phase: phase, done: done, total: total, tries: tries, of: waits.count, why: why, isPaused: isPaused, quiet: now.timeIntervalSince(heard), running: now.timeIntervalSince(began), since: seen.first.map { (now.timeIntervalSince($0.0), $0.1) }) }
    }

    /// `since` is how long ago the first of the last few readings was, and what had come by then.
    static func view(phase: Phase, done: Int, total: Int, tries: Int, of most: Int, why: String, isPaused: Bool, quiet: Double, running: Double, since: (Double, Int)?) -> Progress {
        let part = min(1, Double(done) / Double(max(1, total))), soFar = "\(size(done)) of \(size(total))"
        var view = Progress(fraction: part, canPause: canPause && phase != .checking, isPaused: isPaused && phase != .checking)
        if view.isPaused { view.title = "Paused"; view.detail = "\(soFar) so far."; return view }
        switch phase {
        case .connecting:
            view.title = "Connecting to GitHub…"
            if quiet >= 6 { view.detail = "GitHub is taking a while to answer." }
        case .downloading:
            view.title = "Downloading… \(Int(part * 100))%"
            view.detail = soFar
            guard quiet < 6 else { view.detail += ". Nothing has come in for \(Int(quiet)) seconds. If it stays quiet, Umbra connects again."; break }
            guard let (seconds, had) = since, seconds >= 1, done > had else { break }
            let rate = Double(done - had) / seconds
            view.left = left(Double(total - done) / rate)
            view.detail += ", \(size(Int(rate))) a second, \(view.left)"
            if running > 10, rate < 200_000 { view.detail += ". Your connection to GitHub is slow right now. You can keep working." }
        case .waiting:
            view.title = "Trying again (\(min(tries + 1, most)) of \(most))…"
            view.detail = "The download stopped: \(why)."
        case .checking:
            view.title = "Checking it…"
            view.detail = "Umbra is making sure it's the real thing."
        }
        return view
    }

    static func size(_ bytes: Int) -> String { bytes >= 1_000_000 ? String(format: bytes < 10_000_000 ? "%.1f MB" : "%.0f MB", Double(bytes) / 1_000_000) : "\(max(bytes > 0 ? 1 : 0, bytes / 1000)) KB" }
    static func left(_ seconds: Double) -> String {
        if seconds < 60 { return "less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        return minutes == 1 ? "about a minute left" : minutes < 100 ? "about \(minutes) minutes left" : "about \(Int((seconds / 3600).rounded())) hours left"
    }

    // MARK: On its own thread

    /// The checked file, or why not.
    func fetch() throws -> URL {
        if size() >= total { try? FileManager.default.removeItem(at: file) }
        while true {
            try waitWhilePaused()
            let before = size(), (code, words) = try attempt()
            try stopIfCanceled()
            if lock.withLock({ isPaused }) { continue }
            if code == 0, size() > 0 {
                enter(.checking)
                if Updates.matches(file, digest) { try stopIfCanceled(); return file }
                try? FileManager.default.removeItem(at: file)
                throw Problem("The download isn't the file GitHub has, so it wasn't installed. Try again in a while.")
            }
            let (reason, isFinal) = Self.reason(words, file: file)
            if isFinal { throw Problem(reason.prefix(1).uppercased() + reason.dropFirst() + ".") }
            lock.withLock { why = reason; if size() > before { tries = 0 } }
            guard tries < waits.count else {
                throw Problem("The download stopped: \(reason). \(waits.count) more tries didn't help. Try again in a while." + (size() > 0 && Self.canPause ? " It carries on from \(Self.size(size()))." : ""))
            }
            enter(.waiting)
            try rest(waits[tries])
            lock.withLock { tries += 1 }
        }
    }

    private func size() -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0 }
    private func enter(_ new: Phase) { lock.withLock { phase = new; (began, heard) = (Date(), Date()); seen = [] } }
    private func stopIfCanceled() throws { if lock.withLock({ isCanceled }) { throw Canceled() } }
    private func rest(_ seconds: Double) throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { try stopIfCanceled(); if lock.withLock({ isPaused }) { return }; Thread.sleep(forTimeInterval: min(0.1, seconds)) }
    }
    private func waitWhilePaused() throws { while lock.withLock({ isPaused }) { try stopIfCanceled(); Thread.sleep(forTimeInterval: 0.1) } }

    /// One connection, for as long as it lasts: the program's code, and what it said.
    private func attempt() throws -> (Int32, String) {
        enter(.connecting)
        let argv = command(link, file), said = Launch.pipe(), one = Child(argv, output: said, errors: said), words = Words()
        let over = DispatchSemaphore(value: 0)
        do { try one.run() } catch { throw Problem("Umbra couldn't start the download: \(error.localizedDescription)") }
        lock.withLock { process = one; if isCanceled || isPaused { Self.end(one) } }
        Thread.detachNewThread { words.data = said.fileHandleForReading.readDataToEndOfFile(); over.signal() }
        var isQuiet = false
        while over.wait(timeout: .now() + 0.25) == .timedOut {
            let now = Date(), size = size()
            lock.withLock {
                if size != done { heard = now; if phase == .connecting { phase = .downloading; began = now } }
                done = size
                seen.append((now, size))
                while seen.count > 2, now.timeIntervalSince(seen[1].0) > 10 { seen.removeFirst() }
                if now.timeIntervalSince(heard) > patience, !isQuiet { isQuiet = true; Self.end(one) }
            }
        }
        let code = one.wait()
        lock.withLock { process = nil; done = size() }
        return (code, isQuiet ? "timed out" : String(decoding: words.data, as: UTF8.self))
    }
    private final class Words: @unchecked Sendable { var data = Data() }

    /// Asks it to end, then makes it: on Ubuntu a program can start out deaf to being asked.
    private static func end(_ process: Child) {
        process.end()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { process.send(SIGKILL) }
    }

    /// From what curl or apt said: why, in plain words, and whether another try is pointless.
    static func reason(_ said: String, file: URL? = nil) -> (words: String, isFinal: Bool) {
        // Addresses have numbers of their own.
        let text = said.replacingOccurrences(of: #"\S+://\S+"#, with: "", options: .regularExpression).lowercased()
        func says(_ words: String...) -> Bool { words.contains(where: text.contains) }
        if let found = text.range(of: #"(?<=error: |\s)[45]\d\d\b"#, options: .regularExpression), let code = Int(text[found]) {
            switch code {
            case 403, 429: return ("GitHub is limiting your connection right now. Try again in an hour or so", true)
            case 404, 410: return ("GitHub doesn't have this version's file any more. Check for updates again", true)
            case 416: if let file { try? FileManager.default.removeItem(at: file) }; return ("GitHub couldn't carry on from where it stopped", false)
            default: return ("GitHub is having trouble (error \(code))", false)
            }
        }
        if says("no space left", "failed writing", "failure writing", "not enough space", "disk full") { return ("there isn't enough room on this disk, or Umbra can't write to it", true) }
        if says("certificate") { return ("the connection to GitHub can't be trusted. A network that asks you to sign in first can cause this", true) }
        if says("resolv", "could not find host") { return ("Umbra couldn't find GitHub. This computer may be offline", false) }
        if says("timed out", "timeout") { return ("GitHub stopped answering", false) }
        if says("connect", "unreachable") { return ("Umbra couldn't connect to GitHub", false) }
        return ("the connection dropped", false)
    }
}
