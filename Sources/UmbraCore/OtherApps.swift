import Foundation

/// What a link from another app may ask for. Any app can open one, and a web page can try to, so none of them runs or
/// types a command. One can suggest some, which then wait for you.
enum UmbraLink: Equatable, Sendable {
    case front
    case folder(String)
    case terminal(device: String)
    case files(device: String)
    case web(device: String, port: Int?)
    case workspace(id: String, name: String)
    case tab(id: String)
    case snippet(id: String)
    case suggest(text: String, from: String, folder: String)
    case dropDown

    static let scheme = Umbra.isDev ? "umbra-dev" : "umbra"

    init?(_ text: String) {
        guard text.count < 5000, let parts = URLComponents(string: text), parts.scheme?.lowercased() == Self.scheme else { return nil }
        func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }
        let device = value("device"), folder = value("folder")
        switch (parts.host ?? "").lowercased() {
        case "": self = .front
        case "open" where !folder.isEmpty: self = .folder(folder)
        case "open" where !device.isEmpty: self = .terminal(device: device)
        case "open": self = .front
        case "files" where !device.isEmpty: self = .files(device: device)
        case "web" where !device.isEmpty:
            let port = value("port")
            guard port.isEmpty || Int(port).map({ 1...65535 ~= $0 }) == true else { return nil }
            self = .web(device: device, port: Int(port))
        case "workspace" where !value("id").isEmpty || !value("name").isEmpty: self = .workspace(id: value("id"), name: value("name"))
        case "tab" where !value("id").isEmpty: self = .tab(id: value("id"))
        case "snippet" where !value("id").isEmpty: self = .snippet(id: value("id"))
        case "suggest" where !value("text").isEmpty: self = .suggest(text: value("text"), from: value("from"), folder: folder)
        case "drop-down": self = .dropDown
        default: return nil
        }
    }

    /// A link to `place`, whatever is in its values.
    static func make(_ scheme: String, _ place: String, _ values: [(String, String)]) -> String {
        // Stricter than URLComponents, which leaves a plus as it is, and some apps read that as a space.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        let all = values.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }
        return "\(scheme)://\(place)" + (all.isEmpty ? "" : "?" + all.joined(separator: "&"))
    }
}

/// The apps Umbra goes with, which take links too.
public enum OtherApp: String, CaseIterable, Sendable {
    case hop, eclipse, perihelion
    public var name: String { rawValue.capitalized }
    /// What its links start with, the newest first. Perihelion was called Loom, and an older one takes only those.
    var schemes: [String] { switch self { case .hop: ["hop"]; case .eclipse: ["eclipse-browser"]; case .perihelion: ["perihelion", "loom"] } }

    #if os(macOS)
    static let click = "⌘-click"
    #else
    static let click = "Ctrl+click"
    #endif

    /// The most text Hop takes.
    static let most = 20_000

    static func ask(_ text: String, question: String) -> String {
        UmbraLink.make("hop", "ask", (question.isEmpty ? [] : [("q", question)]) + [("title", "Umbra"), ("text", String(text.suffix(most)))])
    }
    static func page(_ address: String, space: String) -> String { UmbraLink.make("eclipse-browser", "open", [("url", address)] + (space.isEmpty ? [] : [("space", space)])) }
    static func file(_ place: FileSpot, scheme: String) -> String {
        UmbraLink.make(scheme, "open", [("path", place.path)] + (place.line.map { [("line", String($0))] } ?? []) + (place.column.map { [("col", String($0))] } ?? []))
    }
}

/// A file or folder on this computer, and maybe a line in it, as compilers write it: src/app.py:12:5
struct FileSpot: Equatable {
    var path: String, line: Int?, column: Int?

    /// nil when there's no such file.
    init?(_ text: String, in folder: String) {
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.count < 2000, !words.contains(where: \.isNewline) else { return nil }
        func found(_ words: String) -> String? {
            guard !words.isEmpty else { return nil }
            let whole = words.hasPrefix("~/") ? Folder.home + words.dropFirst() : words.hasPrefix("/") ? words : folder + "/" + words
            return FileManager.default.fileExists(atPath: whole) ? URL(fileURLWithPath: whole).standardizedFileURL.path : nil
        }
        // A name can end in a number of its own, so the whole comes first.
        if let whole = found(words) { path = whole; return }
        while let last = words.last, ":,;.)]'\"".contains(last) { words.removeLast() }
        while let first = words.first, "(['\"".contains(first) { words.removeFirst() }
        var numbers: [Int] = []
        while true {
            if let whole = found(words) { (path, line, column) = (whole, numbers.first, numbers.count > 1 ? numbers[1] : nil); return }
            guard numbers.count < 2, let colon = words.lastIndex(of: ":"), let number = Int(words[words.index(after: colon)...]), number > 0 else { return nil }
            numbers.insert(number, at: 0)
            words = String(words[..<colon])
        }
    }
}

/// What other apps may know of Umbra: names, and links to open them. Hop shows it in its launcher.
struct LinkList: Codable, Equatable {
    struct Device: Codable, Equatable { var name: String, online: Bool, link: String }
    struct Workspace: Codable, Equatable { var name: String, detail: String, link: String }
    /// One open now, its port on this computer, and its address there, which can be https.
    struct WebApp: Codable, Equatable { var name: String, device: String, port: Int, page: String, link: String }
    /// Never what's in it.
    struct Snippet: Codable, Equatable { var name: String, link: String }
    var version = 1
    /// Links this Umbra takes that older ones don't.
    var can: [String]? = ["snippet", "suggest", "tab"]
    var devices: [Device], workspaces: [Workspace]
    /// Left out unless Eclipse is here, or you chose to list them in Hop.
    var webApps: [WebApp]?, snippets: [Snippet]?
}

extension Workspace {
    // MARK: Links from other apps

    /// From another app. One that comes as Umbra starts waits until it's ready.
    /// Whether it's for the drop-down terminal, which leaves the window where it is.
    public static func isDropDown(link: String) -> Bool { UmbraLink(link) == .dropDown }

    public func follow(link text: String) {
        guard isOpen else { waitingLinks.append(text); return }
        guard let link = UmbraLink(text) else {
            window?.tell("Umbra can't open that link", "It isn't one this version understands.")
            return
        }
        Log.add("Opened from a link: \(text.prefix { $0 != "?" })")
        switch link {
        case .front: break
        case .folder(let path):
            var isFolder: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return missing("folder", path) }
            newTab(.local(folder: isFolder.boolValue ? path : Path.parent(path)))
        case .terminal(let name):
            if let host = hosts.first(where: { Self.same($0.name, name) }) {
                // The link didn't bring the command, but it would start it.
                if host.command.isEmpty { open(host) } else { mayRun("Connect to “\(host.name)”?", [host.command]) { [weak self] in self?.open(host) } }
            } else if let device = devices.first(where: { !$0.isMe && $0.takesSSH && Self.same($0.name, name) }) { open(device) }
            else if let me = devices.first(where: \.isMe), Self.same(me.name, name) { newTab(.local(folder: nil)) }
            else { later(text) { self.missing("device", name) } }
        case .files(let name):
            if let machine = named(name), let target = machine.target { openFiles(.device(target, name: machine.name)) }
            else if let device = devices.first(where: { !$0.isMe && $0.takesSSH && Self.same($0.name, name) }) { openFiles(.device(fileTarget(device), name: device.name)) }
            else if let phone = devices.first(where: { !$0.isMe && !$0.takesSSH && Self.same($0.name, name) }) { openFiles(.phone(phone)) }
            else { later(text) { self.missing("device", name) } }
        case .web(let name, let port):
            guard let machine = named(name) else {
                if devices.contains(where: { $0.system == "windows" && Self.same($0.name, name) }) { window?.tell("Umbra can't open web apps on Windows devices", "It can open a terminal or the files there."); return }
                return later(text) { self.missing("device", name) }
            }
            showWebApps(machine)
            guard let port else { return }
            let app = Listener(port: port), open: @MainActor () -> Void = { [weak self] in self?.webApps.open(app, on: machine) }
            // While it's open, pages in your browser can reach it too, so a page mustn't open it by itself.
            if webApps.tunnels.contains(where: { $0.machine.id == machine.id && $0.listener.port == port }) { open() }
            else { window?.confirm("Open port \(port) on “\(machine.name)”?", "Another app asked for this web app. Umbra connects to it through SSH, and your browser opens it.", yes: "Open", then: open) }
        case .workspace(let id, let name):
            guard let set = sets.first(where: { $0.id == id }) ?? sets.first(where: { !name.isEmpty && Self.same($0.name, name) }) else { return missing("workspace", name) }
            if set.commands.isEmpty { open(set) } else { mayRun("Open the workspace “\(set.name)”?", set.commands) { [weak self] in self?.open(set) } }
        case .tab(let id):
            if let session = session(linked: id) { go(to: session.id) } else { window?.tell("That terminal is closed", "The link from the other app is old.") }
        case .snippet(let id): show(snippet: id)
        case .suggest(let text, let from, let folder): suggest(text, from: from, folder: folder)
        case .dropDown: window?.showDropDown(window?.isDropDownInFront != true)
        }
    }

    private static func same(_ one: String, _ other: String) -> Bool { one.compare(other, options: .caseInsensitive) == .orderedSame }
    private func named(_ name: String) -> Machine? { hosts.first { Self.same($0.name, name) }.map(machine) ?? machines.first { Self.same($0.name, name) } }

    private func mayRun(_ title: String, _ commands: [String], _ then: @escaping @MainActor () -> Void) {
        window?.confirm(title, "Another app asked for this. As you set it up, it runs:\n\(commands.map { Safety.plain($0, most: 200) }.joined(separator: "\n"))", yes: "Open", then: then)
    }
    private func missing(_ kind: String, _ name: String) { window?.tell("Umbra can't find that \(kind)", name.isEmpty ? "The link from the other app may be old." : "“\(Safety.plain(name, most: 200))” isn't here. The link from the other app may be old.") }
    /// Your devices aren't known in the first moments.
    private func later(_ text: String, or no: @escaping @MainActor () -> Void) { if knowsDevices { no() } else { waitingLinks.append(text) } }

    func followWaiting() {
        let all = waitingLinks
        waitingLinks = []
        for one in all { follow(link: one) }
    }

    // MARK: What other apps may know

    /// Written again only when something in it changed.
    func publish() {
        var names: Set<String> = []
        // A saved host's name wins, as it does in a link.
        let places = hosts.map { ($0.name, true) } + devices.filter { !$0.isMe && $0.takesSSH }.map { ($0.name, $0.isOnline) }
        let now = LinkList(
            devices: places.filter { names.insert($0.0.lowercased()).inserted }.map { .init(name: $0.0, online: $0.1, link: UmbraLink.make(UmbraLink.scheme, "open", [("device", $0.0)])) },
            workspaces: sets.map { .init(name: $0.name, detail: $0.words, link: UmbraLink.make(UmbraLink.scheme, "workspace", [("id", $0.id)])) },
            webApps: apps.contains(.eclipse) ? webApps.tunnels.filter { isOpen && $0.isPage }.map { one in
                .init(name: one.name.isEmpty ? "Port \(one.listener.port)" : one.name, device: one.machine.name, port: one.local, page: one.page, link: UmbraLink.make(UmbraLink.scheme, "web", [("device", one.machine.name), ("port", String(one.listener.port))]))
            } : nil,
            // One you didn't name is called after its command, which can hold a secret.
            snippets: settings.snippetsInHop && apps.contains(.hop) ? snippets.map { .init(name: $0.name == String($0.command.prefix(40)) ? "Unnamed snippet" : Safety.line($0.name, most: 80), link: UmbraLink.make(UmbraLink.scheme, "snippet", [("id", $0.id)])) } : nil)
        guard now != published else { return }
        do { try linkStore.save(now); published = now } catch { Log.add("The list for other apps couldn't be saved", error) }
    }

    // MARK: Sending to other apps

    func findApps() {
        let now = Set(OtherApp.allCases.filter { scheme(of: $0) != nil })
        if now != apps { apps = now; publish(); changed() }
    }

    /// The first of its kinds of link that something here opens. Looked up each time, as the app can be updated meanwhile.
    private func scheme(of app: OtherApp) -> String? { app.schemes.first { window?.opens(scheme: $0) == true } }
    private var perihelion: String { scheme(of: .perihelion) ?? "perihelion" }

    /// Where a web page goes: your browser, or Eclipse and the Space you chose.
    public func address(for page: String) -> String {
        guard settings.pagesInEclipse, apps.contains(.eclipse), ["http", "https"].contains(URLComponents(string: page)?.scheme?.lowercased()) else { return page }
        return OtherApp.page(page, space: settings.eclipseSpace.trimmingCharacters(in: .whitespaces))
    }

    /// The text you've selected, or else what the last command printed. Hop shows it, and asks nothing until you press Return there.
    public func askHop() {
        guard let session else { return }
        var text = window?.selection ?? "", question = ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let last = session.lastOutputText(hidesSecrets: true) else {
                window?.tell("Nothing to send to Hop yet", "Select some text in the terminal first. Where Umbra knows where commands start, it can also send what the last one printed.")
                return
            }
            text = last
            if ![nil, 0, 130].contains(session.command?.code) { question = "Why did this command fail, and how do I fix it?" }
        }
        text = Safety.plain(Safety.hideSecrets(text).replacingOccurrences(of: "\t", with: "    "), most: .max).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { window?.tell("Nothing to send to Hop", "The last command printed nothing."); return }
        window?.open(OtherApp.ask(text, question: question))
    }

    /// What you've selected if it names a file, or else the folder you're in. Or the file you're editing.
    public func openInPerihelion() {
        if let document { if document.place == .here { showInPerihelion(document.path) } else { elsewhere() }; return }
        guard let session else { return }
        guard let folder = session.folder else { return elsewhere() }
        if let spot = FileSpot(window?.selection ?? "", in: folder) ?? FileSpot(folder, in: "/") { window?.open(OtherApp.file(spot, scheme: perihelion)) }
    }
    public func showInPerihelion(_ path: String) { if let spot = FileSpot(path, in: "/") { window?.open(OtherApp.file(spot, scheme: perihelion)) } }

    /// The file a program printed there, if it's one on this computer and Perihelion is here.
    func file(in line: String, at place: Int, of session: Session) -> FileSpot? {
        guard apps.contains(.perihelion), !session.isRemote, let folder = session.folder else { return nil }
        return FileLink.all(in: line).first { $0.range.contains(place) }?.spot(in: folder)
    }
    /// For a click on it. false when it isn't one.
    @discardableResult public func openFile(in line: String, at place: Int, of session: Session) -> Bool {
        guard let spot = file(in: line, at: place, of: session) else { return false }
        window?.open(OtherApp.file(spot, scheme: perihelion))
        return true
    }
    public func isFile(_ text: String, of session: Session) -> Bool {
        guard apps.contains(.perihelion), !session.isRemote, let folder = session.folder else { return false }
        return FileLink.all(in: text).contains { $0.spot(in: folder) != nil } || FileSpot(text, in: folder) != nil
    }

    /// Where the last command failed.
    public var canShowErrors: Bool { apps.contains(.perihelion) && session?.folder != nil && session?.command?.ended != nil && ![nil, 0, 130].contains(session?.command?.code) }

    /// The files and lines a failed command names, as a list in Perihelion.
    public func showErrors() {
        guard canShowErrors, let session, let folder = session.folder else { return }
        let errors = FileErrors(session.lastOutputText(hidesSecrets: true) ?? "", in: folder)
        guard !errors.items.isEmpty else { window?.tell("Nothing to show in Perihelion", "What the last command printed doesn't name a line in a file that's here."); return }
        window?.open(errors.link(scheme: perihelion))
    }

    private func elsewhere() { window?.tell("Perihelion can't open that", "It's on another computer, and Perihelion opens files on this one.") }

    public var canOpenInPerihelion: Bool { apps.contains(.perihelion) && (session?.folder != nil || document?.place == .here) }

    /// What Settings says of them.
    public var appsWords: String {
        [(OtherApp.hop, "Hop takes text from a terminal, to ask Claude about it. It can also open your devices and workspaces here."), (.eclipse, "Eclipse can show web apps and links from terminals. A Space needs to be there already, or the page won't open."), (.perihelion, "Perihelion opens the folder you're in, or a file you've selected. \(OtherApp.click) on a file's name in a terminal opens it there too, and Send To can list a failed command's errors.")]
            .filter { apps.contains($0.0) }.map(\.1).joined(separator: "\n\n")
    }

    /// For the menus and buttons: what each says and does. Empty where none of the apps is here.
    public var sending: [(title: String, run: @MainActor () -> Void)] {
        var all: [(title: String, run: @MainActor () -> Void)] = []
        if apps.contains(.hop), session != nil { all.append(("Ask Claude in Hop", { [weak self] in self?.askHop() })) }
        if canOpenInPerihelion { all.append(("Open in Perihelion", { [weak self] in self?.openInPerihelion() })) }
        if canShowErrors { all.append(("Show Errors in Perihelion", { [weak self] in self?.showErrors() })) }
        return all
    }
}
