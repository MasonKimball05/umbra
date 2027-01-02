import CPty
import Foundation

/// Something on another computer that waits for connections.
public struct Listener: Equatable, Sendable {
    public var port: Int
    /// Where to reach it from there.
    public var host = "localhost"
    public var program = ""

    /// Ports that are never a web page.
    private static let others: Set<Int> = [21, 22, 23, 25, 53, 88, 110, 111, 139, 143, 445, 465, 587, 993, 995, 3306, 3389, 5432, 5900, 6379, 11211, 27017]

    /// Prints what's listening: `ss` on Linux, and on a Mac `lsof` for the names and `netstat` for the rest.
    static let ask = "if command -v ss >/dev/null 2>&1; then ss -H -ltnp 2>/dev/null; else PATH=\"$PATH:/usr/sbin\"; lsof -nP -iTCP -sTCP:LISTEN -Fcn 2>/dev/null; netstat -anp tcp 2>/dev/null; fi; echo umbra-done"

    /// nil when it couldn't be asked.
    static func read(_ text: String) -> [Listener]? {
        guard text.contains("umbra-done") else { return nil }
        var all: [Int: Listener] = [:], program = ""
        func note(_ address: Substring, _ program: String, mark: Character = ":") {
            guard let cut = address.lastIndex(of: mark), let port = Int(address[address.index(after: cut)...]), 1...65535 ~= port, !others.contains(port) else { return }
            var host = address[..<cut].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
            let isOwn = ["*", "0.0.0.0", "::", "::1", ""].contains(host) || host.hasPrefix("127.") || host.hasPrefix("::ffff:127.")
            guard isOwn || SSH.isAddress(host) else { return }
            var one = all[port] ?? Listener(port: port, host: isOwn ? "localhost" : host)
            if isOwn { one.host = "localhost" }
            if one.program.isEmpty { one.program = program }
            all[port] = one
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            if words.first == "LISTEN", words.count >= 5 {
                let quoted = line.split(separator: "\"")
                note(words[3], quoted.count > 1 && line.contains("users:((") ? Safety.line(String(quoted[1]), most: 40) : "")
            } else if words.last == "LISTEN", words.count >= 6 { note(words[3], "", mark: ".") }
            else if line.first == "p", Int(line.dropFirst()) != nil { program = "" }
            // lsof writes a space in a name as \x20.
            else if line.first == "c" { program = Safety.line(line.dropFirst().replacingOccurrences(of: "\\x20", with: " "), most: 40) }
            else if line.first == "n", line.contains(":") { note(line.dropFirst(), program) }
        }
        return all.values.sorted { $0.port < $1.port }
    }
}

/// What answers at a port.
enum WebAnswer: Equatable, Sendable {
    case page(title: String, isSecure: Bool), nothing, other

    /// Asks as a browser would. Off the window's thread.
    static func ask(_ port: Int) -> WebAnswer {
        var path = "/"
        for _ in 0..<2 {
            guard let reply = fetch(port, path) else { return .nothing }
            let answer = read(reply)
            // Many send you on to a page for signing in, which has the name.
            guard case .page("", false) = answer, let next = onward(reply), next != path else { return answer }
            path = next
        }
        return .page(title: "", isSecure: false)
    }

    /// nil when it was closed at once with nothing said. Empty when it's slow.
    private static func fetch(_ port: Int, _ path: String) -> Data? {
        let fd = cnet_connect(Int32(port), 5)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let words = Data("GET \(path) HTTP/1.1\r\nHost: localhost:\(port)\r\nUser-Agent: Umbra\r\nAccept: text/html\r\nConnection: close\r\n\r\n".utf8)
        guard words.withUnsafeBytes({ write(fd, $0.baseAddress!, $0.count) }) == words.count else { return nil }
        var all = Data(), buffer = [UInt8](repeating: 0, count: 16384)
        let end = Date().addingTimeInterval(6)
        while all.count < 1 << 18, Date() < end {
            let count = Foundation.read(fd, &buffer, buffer.count)
            // Too slow, or cut off.
            if count < 0 { return errno == EAGAIN || errno == EWOULDBLOCK || !all.isEmpty ? all : nil }
            if count == 0 { return all.isEmpty ? nil : all }
            all += buffer[0..<count]
            if all.range(of: Data("</title>".utf8)) != nil { break }
        }
        return all
    }

    static func read(_ reply: Data) -> WebAnswer {
        // Slow, so let the browser wait for it.
        if reply.isEmpty { return .page(title: "", isSecure: false) }
        // The start of an answer from one that only speaks TLS.
        if reply.first == 0x15 { return .page(title: "", isSecure: true) }
        guard reply.starts(with: Data("HTTP/".utf8)) else { return .other }
        let text = String(decoding: reply, as: UTF8.self)
        if text.prefix(16).contains(" 400"), text.range(of: "https", options: .caseInsensitive) != nil { return .page(title: "", isSecure: true) }
        return .page(title: title(text), isSecure: false)
    }

    static func title(_ text: String) -> String {
        guard let open = text.range(of: "<title[^>]*>", options: [.regularExpression, .caseInsensitive]), let close = text.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) else { return "" }
        var words = String(text[open.upperBound..<close.lowerBound])
        for (code, letter) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&amp;", "&")] { words = words.replacingOccurrences(of: code, with: letter) }
        return Safety.line(words.replacingOccurrences(of: "\r", with: " "), most: 60)
    }

    private static func onward(_ reply: Data) -> String? {
        let head = String(decoding: reply, as: UTF8.self).components(separatedBy: "\r\n\r\n")[0].components(separatedBy: "\r\n")
        guard let line = head.first(where: { $0.lowercased().hasPrefix("location:") }) else { return nil }
        let to = line.dropFirst(9).trimmingCharacters(in: .whitespaces)
        return to.hasPrefix("/") && !to.hasPrefix("//") && to.unicodeScalars.allSatisfy { 33...126 ~= $0.value } ? to : nil
    }
}

/// One port of another computer, open on this one for as long as Umbra is. ssh carries it.
@MainActor public final class Tunnel: Identifiable {
    public enum State: Equatable, Sendable { case opening, open, reconnecting }
    public nonisolated let id = UUID()
    public let machine: Machine, listener: Listener
    public fileprivate(set) var name: String
    public private(set) var state = State.opening
    public fileprivate(set) var isSecure = false
    /// Opened from your list, perhaps with the Web Apps window closed. That opens if there's a problem.
    fileprivate(set) var isFromList = false
    /// Whether it turned out to be a web page.
    public fileprivate(set) var isPage = false
    /// Its port on this computer.
    public let local: Int
    public var page: String { "\(isSecure ? "https" : "http")://localhost:\(local)" }
    public var words: String { switch state { case .opening: "Connecting"; case .open: "localhost:\(local)"; case .reconnecting: "Connection lost. Reconnecting" } }

    private let argv: [String], changed: () -> Void
    private var pty: Pty?, said = Data(), tries = 0, isOver = false, wasOpen = false
    /// It opened for the first time, or can't.
    private let ready: @MainActor @Sendable (Tunnel, Error?) -> Void
    /// What ssh says when nothing there takes the connection.
    var wasRefused: Bool { String(decoding: said, as: UTF8.self).contains("open failed") }

    init(_ machine: Machine, _ listener: Listener, name: String, local: Int, argv: [String], changed: @escaping () -> Void, ready: @escaping @MainActor @Sendable (Tunnel, Error?) -> Void) {
        (self.machine, self.listener, self.name, self.local, self.argv, self.changed, self.ready) = (machine, listener, name, local, argv, changed, ready)
        connect()
    }

    private func connect() {
        guard !isOver else { return }
        said = Data()
        do {
            // In a terminal of its own, which ends it if Umbra goes without saying so.
            let pty = try Pty(argv, environment: Session.environment(), folder: Folder.home, columns: 200, rows: 24)
            self.pty = pty
            pty.start { [weak self] in if let self { said = Data((said + $0).suffix(8192)) } } exit: { [weak self] _ in self?.gone() }
            wait(until: Date().addingTimeInterval(25))
        } catch { fail(error) }
    }

    private func wait(until end: Date) {
        guard let pty, !isOver else { return }
        let port = Int32(local)
        Main.background { () -> Bool in let fd = cnet_connect(port, 1); if fd >= 0 { close(fd) }; return fd >= 0 } then: { [weak self] answers in
            guard let self, self.pty === pty, !isOver else { return }
            if case .success(true) = answers {
                (state, tries) = (.open, 0)
                changed()
                if !wasOpen { wasOpen = true; ready(self, nil) }
            } else if Date() < end { Main.after(0.1) { [weak self] in if self?.pty === pty { self?.wait(until: end) } } } else { pty.hangUp() }
        }
    }

    private func gone() {
        pty = nil
        guard !isOver else { return }
        let words = String(decoding: said, as: UTF8.self)
        let why: Problem = words.contains("Address already in use") ? Problem("Port \(local) on this computer was taken by something else.") : SSH.explain(words, machine.target ?? SSHTarget(address: machine.name))
        // Trying forever where it's refused could lock you out there.
        guard wasOpen, tries < 20, !["Permission denied", "verification failed", "HAS CHANGED", "already in use"].contains(where: words.contains) else { return fail(why) }
        state = .reconnecting
        let wait = [1, 2, 5, 10, 20, 30][min(tries, 5)]
        tries += 1
        Main.after(Double(wait)) { [weak self] in self?.connect() }
        changed()
    }

    private func fail(_ error: Error) { isOver = true; Main.run { [ready, self] in ready(self, error) } }
    func stop() { isOver = true; pty?.hangUp() }
}

/// One you keep by name, to open in one press.
public struct SavedWebApp: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    var target: SSHTarget, machine: String, port: Int, host: String

    var listener: Listener { Listener(port: port, host: host) }
    /// From a backup, which could have anything in it.
    func check() throws { _ = try SSH.forward(target, from: port, to: host, port) }
    func isSame(_ target: SSHTarget?, _ port: Int) -> Bool { self.target == target && self.port == port }
}

/// Web pages on your other computers, opened in your browser through SSH.
@MainActor public final class WebApps {
    /// One you've opened before.
    struct Known: Codable, Equatable, Sendable { var target: SSHTarget, machine: String, port: Int, host: String, name: String }

    public struct Row: Identifiable, Equatable, Sendable {
        public let listener: Listener, name: String, detail: String
        public var id: Int { listener.port }
    }

    /// Whose are listed.
    public private(set) var machine: Machine?
    public private(set) var isLooking = false
    public private(set) var problem: String?
    public private(set) var tunnels: [Tunnel] = []
    private var found: [Listener] = [], known: [Known], look = 0
    private let store = Store<[Known]>(name: "web-apps")
    /// The ones you keep, by name.
    public internal(set) var saved: [SavedWebApp] = [] { didSet { saved.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } } }
    /// Shows the Web Apps window, which says what went wrong.
    var explain: () -> Void = {}
    private let changed: () -> Void, show: (String) -> Void
    /// For tests, which have no other computer.
    var start: (SSHTarget, Int, Listener) throws -> [String] = { try SSH.forward($0, from: $1, to: $2.host, $2.port) }

    init(changed: @escaping () -> Void, show: @escaping (String) -> Void) {
        (self.changed, self.show) = (changed, show)
        known = store.load() ?? []
    }

    /// The ones that aren't open. Those you've opened before come first, by the names of their pages.
    public var rows: [Row] {
        guard let machine, let target = machine.target else { return [] }
        let old = known.filter { $0.target == target }
        let all = found.isEmpty && !isLooking ? old.map { Listener(port: $0.port, host: $0.host) } : found
        return all.filter { one in !tunnels.contains { $0.machine.id == machine.id && $0.listener.port == one.port } }.map { one in
            let name = old.first { $0.port == one.port }?.name ?? ""
            return Row(listener: one, name: name.isEmpty ? one.program.isEmpty ? "Port \(one.port)" : one.program : name, detail: name.isEmpty && one.program.isEmpty ? "" : "Port \(one.port)" + (name.isEmpty || one.program.isEmpty ? "" : ", \(one.program)"))
        }.sorted { a, b in (old.contains { $0.port == a.id } ? 0 : 1, a.id) < (old.contains { $0.port == b.id } ? 0 : 1, b.id) }
    }

    /// For the palette.
    var remembered: [(machine: Machine, listener: Listener, name: String)] { known.filter { one in !saved.contains { $0.isSame(one.target, one.port) } }.map { (Machine(target: $0.target, name: $0.machine, isOnline: true), Listener(port: $0.port, host: $0.host), $0.name) } }

    public func look(at new: Machine) {
        guard let target = new.target else { return }
        look += 1
        let this = look
        if machine?.id != new.id { found = [] }
        (machine, isLooking, problem) = (new, true, nil)
        changed()
        Main.background { () throws -> [Listener]? in
            let result = try Command.run(SSH.doing(target, Listener.ask), seconds: 25), text = String(decoding: result.output, as: UTF8.self)
            if result.code == 255, !text.contains("umbra-done") { throw SSH.explain(result.problem, target) }
            return Listener.read(text)
        } then: { [weak self] result in
            guard let self, look == this else { return }
            isLooking = false
            switch result {
            case .success(let all?): found = all
            case .success(nil): found = []; problem = "\(new.name) can't say what's running on it. Type the port below."
            case .failure(let error): found = []; problem = error.localizedDescription
            }
            changed()
        }
    }

    /// As typed. Answers with what's wrong with it.
    @discardableResult public func open(typed: String) -> String? {
        guard let port = Int(typed.trimmingCharacters(in: .whitespaces)), 1...65535 ~= port else { return "A port is a number from 1 to 65535." }
        guard let machine else { return "Choose a device first." }
        open(found.first { $0.port == port } ?? Listener(port: port), on: machine)
        return nil
    }

    // MARK: The ones you keep

    public func saved(_ tunnel: Tunnel) -> SavedWebApp? { saved.first { $0.isSame(tunnel.machine.target, tunnel.listener.port) } }
    public func saved(_ row: Row) -> SavedWebApp? { saved.first { $0.isSame(machine?.target, row.listener.port) } }
    public func tunnel(_ one: SavedWebApp) -> Tunnel? { tunnels.first { one.isSame($0.machine.target, $0.listener.port) } }
    /// "mini, port 8090", or how it's going once you've opened it.
    public func words(_ one: SavedWebApp) -> String { tunnel(one).map { $0.state == .open ? "Open at \($0.words)" : $0.words } ?? "\(one.machine), port \(one.port)" }
    /// What a sidebar shows of them.
    public var savedNow: String { saved.map { "\($0.id) \($0.name) \(words($0))" }.joined(separator: "\n") }

    public func open(_ one: SavedWebApp) { open(one.listener, on: Machine(target: one.target, name: one.machine, isOnline: true), name: one.name, isFromList: true) }

    public func open(_ listener: Listener, on machine: Machine, name: String = "", isFromList: Bool = false) {
        problem = nil
        if let open = tunnels.first(where: { $0.machine.id == machine.id && $0.listener.port == listener.port }) {
            if open.state == .open { show(open.page) }
            return changed()
        }
        do {
            guard let target = machine.target else { return }
            // The same number where it's free, as some pages count on it.
            let local = Int(cnet_free_port(Int32(listener.port)))
            guard local > 0 else { throw Problem("No port is free on this computer.") }
            let old = name.isEmpty ? rows.first { $0.id == listener.port && machine.id == self.machine?.id }?.name ?? "Port \(listener.port)" : name
            let tunnel = Tunnel(machine, listener, name: old, local: local, argv: try start(target, local, listener), changed: changed) { [weak self] tunnel, error in
                guard let self, tunnels.contains(where: { $0 === tunnel }) else { return }
                if let error { drop(tunnel, error.localizedDescription) } else { look(into: tunnel, target) }
            }
            tunnel.isFromList = isFromList
            tunnels.append(tunnel)
        } catch { problem = error.localizedDescription; if isFromList { explain() } }
        changed()
    }

    private func look(into tunnel: Tunnel, _ target: SSHTarget) {
        let local = tunnel.local, (port, host) = (tunnel.listener.port, tunnel.listener.host)
        Main.background { () -> WebAnswer in
            let answer = WebAnswer.ask(local)
            // ssh says why a moment later.
            if answer == .nothing { Thread.sleep(forTimeInterval: 0.4) }
            return answer
        } then: { [weak self] answer in
            guard let self, tunnels.contains(where: { $0 === tunnel }), case .success(var answer) = answer else { return }
            // Closed without a word: nothing's there, or it only speaks TLS.
            if answer == .nothing, !tunnel.wasRefused { answer = .page(title: "", isSecure: true) }
            guard case .page(let title, let isSecure) = answer else {
                return drop(tunnel, answer == .nothing ? "Nothing answers on port \(port) of \(tunnel.machine.name)." : "What's on port \(port) of \(tunnel.machine.name) isn't a web page.")
            }
            (tunnel.isSecure, tunnel.isPage) = (isSecure, true)
            // Your own name for it stays.
            if let yours = saved(tunnel) { tunnel.name = yours.name } else if !title.isEmpty { tunnel.name = title }
            known.removeAll { $0.target == target && $0.port == port }
            known.insert(Known(target: target, machine: tunnel.machine.name, port: port, host: host, name: tunnel.name), at: 0)
            known = Array(known.prefix(40))
            do { try store.save(known) } catch { Log.add("Umbra couldn't note the web apps you've opened", error) }
            changed()
            show(tunnel.page)
        }
    }

    public func show(_ tunnel: Tunnel) { if tunnel.state == .open { show(tunnel.page) } }
    public func stop(_ tunnel: Tunnel) { drop(tunnel, nil) }

    private func drop(_ tunnel: Tunnel, _ why: String?) {
        tunnel.stop()
        tunnels.removeAll { $0 === tunnel }
        problem = why
        changed()
        if why != nil, tunnel.isFromList { explain() }
    }
    /// After you've named one.
    func rename(_ one: SavedWebApp) { tunnel(one)?.name = one.name }
    func stopAll() { for tunnel in tunnels { tunnel.stop() }; tunnels = [] }
}
