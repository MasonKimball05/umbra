import Foundation

public enum Axis: String, Codable, Sendable { case sideBySide, stacked }

/// Terminals in a tab, split any number of times.
public indirect enum Split: Equatable, Sendable {
    case one(String)
    case two(Axis, Split, Split)

    public var sessions: [String] { switch self { case .one(let id): [id]; case .two(_, let a, let b): a.sessions + b.sessions } }

    func splitting(_ id: String, _ axis: Axis, with new: String) -> Split {
        switch self {
        case .one(id): .two(axis, self, .one(new))
        case .one: self
        case .two(let own, let a, let b): .two(own, a.splitting(id, axis, with: new), b.splitting(id, axis, with: new))
        }
    }

    func removing(_ id: String) -> Split? {
        switch self {
        case .one(let own): return own == id ? nil : self
        case .two(let axis, let a, let b):
            guard let a = a.removing(id) else { return b.removing(id) }
            guard let b = b.removing(id) else { return a }
            return .two(axis, a, b)
        }
    }
}

@MainActor public final class Tab: Identifiable {
    public nonisolated let id: Int
    /// nil for a file browser or a text file.
    public internal(set) var split: Split?
    public internal(set) var focused = ""
    public let files: FileBrowser?
    /// A text file being read or changed.
    public let document: TextDocument?
    init(id: Int, split: Split? = nil, files: FileBrowser? = nil, document: TextDocument? = nil) { self.id = id; self.split = split; self.files = files; self.document = document; focused = split?.sessions.first ?? "" }
}

/// Things only a window can do.
@MainActor public protocol WorkspaceWindow: AnyObject {
    /// The one showing now.
    var theme: Theme { get }
    func workspaceChanged()
    func showFind()
    /// Where they were last, or at one page.
    func showSettings(_ page: SettingsPage?)
    func edit(host: SavedHost?)
    func edit(snippet: Snippet?)
    /// Asks for its blanks, showing the command as it will be. `then` gets it filled in.
    func fill(_ snippet: Snippet, yes: String, then: @escaping @MainActor (Snippet) -> Void)
    func tell(_ title: String, _ words: String)
    /// Calls `then` only for yes.
    func confirm(_ title: String, _ words: String, yes: String, then: @escaping @MainActor () -> Void)
    /// Answers with which button. The last is the way out.
    func choose(_ title: String, _ words: String, _ buttons: [String], then: @escaping @MainActor (Int) -> Void)
    /// Whether you're looking at it.
    var isInFront: Bool { get }
    /// From the system, as you're elsewhere. A newer one about the same terminal takes its place.
    func notify(_ notice: Notice)
    func forget(notice session: String)
    func copy(_ text: String)
    /// To the command before or after, in the terminal in front.
    func jump(_ step: Int)
    /// The notes, if you had hidden them.
    func openNotes()
    /// A web page, in your browser or the one chosen for them, or a link to another app.
    func open(_ page: String)
    /// Whether an app here takes links like that.
    func opens(scheme: String) -> Bool
    /// The text selected in the terminal in front.
    var selection: String? { get }
    /// A folder, in the file manager.
    func open(folder: String)
    func showUpdate()
    func showNews()
    func showSetup()
    func showFeedback(crashed: Bool)
    func showWebApps()
    func showClaude()
    func showRuns()
    func showHealth()
    func showOverview()
    /// Whether that's open.
    var showsOverview: Bool { get }
    func showHistory()
    /// The main window, before any other, ready to type in.
    func comeForward()
    /// Shows or hides the terminal that comes over other apps.
    func showDropDown(_ isShown: Bool)
    var isDropDownInFront: Bool { get }
    /// A line of your own. Nothing happens if you change your mind.
    func askText(_ title: String, _ words: String, _ start: String, then: @escaping @MainActor (String) -> Void)
    /// Asks where to save a file, or with no name which one to open. Nothing happens if you change your mind.
    func pickFile(saving name: String?, in folder: String, then: @escaping @MainActor (String) -> Void)
    /// Without asking again.
    func closeWindow()
}

@MainActor public final class Workspace {
    public private(set) var tabs: [Tab] = []
    public private(set) var selected = 0
    public private(set) var sessions: [String: Session] = [:]
    public private(set) var devices: [Device] = []
    public private(set) var isTailscaleOn = true
    public private(set) var config = SSHConfig("")
    public private(set) var hosts: [SavedHost]
    public private(set) var snippets: [Snippet]
    public var settings: Preferences { didSet { if settings != oldValue { keep(settingsStore, settings); for one in sessions.values { one.wantsCommands = settings.keepsHistory }; if isTicking { publish(); if !hopTakesAlerts { forHop = []; alertStore.remove() } }; changed() } } }
    public weak var window: WorkspaceWindow?
    /// Why AIs can't connect, if they can't.
    public private(set) var aiProblem: String?

    /// Your saved workspaces.
    public private(set) var sets: [TabSet]

    public private(set) lazy var updater = Updater(self)
    public private(set) lazy var webApps = WebApps { [weak self] in self?.publish(); self?.changed() } show: { [weak self] in self?.window?.open($0) }
    public private(set) lazy var runs = SnippetRuns { [weak self] in self?.changed() }
    public private(set) lazy var health = DeviceHealth { [weak self] in self?.changed() } alert: { [weak self] in self?.window?.notify($0) } forget: { [weak self] in self?.window?.forget(notice: $0) }
    /// The Claude Code sessions you can attach to a terminal.
    public private(set) lazy var claudes = Claudes { [weak self] in self?.changed() }
    public private(set) lazy var shortcuts = ShortcutPicker(self)
    var isOpen: Bool { isTicking }
    public private(set) lazy var history = CommandHistory { [weak self] in self?.changed() }
    /// The terminal that comes over other apps. It isn't in a tab.
    public private(set) var dropDown: Session?
    /// By folder, for the list of all terminals.
    var branches: [String: String?] = [:], isReadingBranches = false
    /// What you closed, the latest last. Only until Umbra quits.
    private var closed: [(root: SavedTab.Node, place: Int)] = []

    private let settingsStore = Store<Preferences>(name: "settings")
    private let hostStore = Store<[SavedHost]>(name: "hosts")
    private let snippetStore = Store<[Snippet]>(name: "snippets")
    private let setStore = Store<[TabSet]>(name: "workspaces")
    private let savedWebStore = Store<[SavedWebApp]>(name: "saved-web-apps")
    private let tabStore = Store<[SavedTab]>(name: "tabs")
    let linkStore = Store<LinkList>(name: "links"), tabListStore = Store<TabList>(name: "tabs-open"), alertStore = Store<AlertList>(name: "alerts")
    var publishedTabs: TabList?, forHop: [(session: String, entry: AlertList.Entry)] = [], hopWait = 2.0, lastRefusal = Date.distantPast
    /// Part of each tab's id in a link, so one from before opens nothing.
    let launch = String(UUID().uuidString.prefix(8)).lowercased()
    private var ticks = 0
    var published: LinkList?, waitingLinks: [String] = []
    private(set) var knowsDevices = false
    /// Which of the other apps are on this computer.
    public internal(set) var apps: Set<OtherApp> = []
    private var count = 0
    private var server: AIServer?
    private var isTicking = false
    private var willTell = false

    /// The version this one took over from, just now.
    private let before: String?
    /// Kept files that couldn't be read.
    private var damaged: [String] = []
    private var isTold = false

    public init() {
        before = Versions.arrive()
        settings = settingsStore.load() ?? Preferences()
        hosts = hostStore.load() ?? []
        snippets = snippetStore.load() ?? []
        sets = (setStore.load() ?? []).filter { !$0.tabs.isEmpty }
        webApps.saved = savedWebStore.load() ?? []
        claudes.closed = { [weak self] in self?.detach($0) }
        claudes.named = { [weak self] in
            guard let self else { return }
            for session in sessions.values { if let key = session.attached?.key, let name = claudes.name(key) { session.attached?.name = name } }
        }
        webApps.explain = { [weak self] in self?.window?.showWebApps() }
        damaged = [settingsStore.isDamaged ? "settings" : nil, hostStore.isDamaged ? "hosts" : nil, snippetStore.isDamaged ? "snippets" : nil, setStore.isDamaged ? "workspaces" : nil, savedWebStore.isDamaged ? "web apps" : nil].compactMap(\.self)
    }

    /// Opens last time's tabs, the way in for AIs and the list of devices.
    public func begin() {
        signal(SIGPIPE, SIG_IGN)
        if settings.restoresTabs { restore() }
        if tabs.isEmpty { newTab() }
        do { server = try AIServer(self) } catch { aiProblem = error.localizedDescription; Log.add("AIs can't connect", error) }
        // Left behind if it was cut short last time.
        clearHopFiles()
        isTicking = true
        tick()
        findApps()
        publish()
        followWaiting()
        refreshDevices()
        updater.begin()
        Main.after(1) { [weak self] in self?.greet() }
    }

    /// The one thing worth saying at the start, if there is one.
    private func greet() {
        guard isTicking else { return }
        if !damaged.isEmpty {
            window?.choose("Umbra couldn't read your \(damaged.joined(separator: " or "))", "The file was damaged, so Umbra started without it. It's still in Umbra's folder, and a backup may have what you're missing.", ["Restore from Backup…", "Not Now"]) { [weak self] in if $0 == 0 { self?.restoreBackup() } }
        } else if Crash.isRecent {
            window?.choose("Umbra quit unexpectedly last time", settings.restoresTabs ? "Your tabs are back, most with new shells. A report helps to fix it. You see all of it first." : "A report helps to fix it. You see all of it first.", ["Write a Report…", "Not Now"]) { [weak self] in if $0 == 0 { self?.window?.showFeedback(crashed: true) } }
        } else if wantsSetup { window?.showSetup() } else if !news.isEmpty { window?.showNews() }
    }

    /// What's new since the Umbra you had before.
    public var news: [News] { before.map { News.since($0, News.everything) } ?? [] }

    // MARK: Reports and backups

    /// The technical part of a report, without the names of your computers.
    public var details: String {
        var mine: Set<String> = []
        for host in hosts { mine.formUnion([host.name, host.address, host.user]) }
        for device in devices { mine.formUnion([device.name, device.target(config).address]) }
        mine.insert(Feedback.computer)
        // The longest first, as one can be part of another.
        let names: [String] = mine.sorted { $0.count > $1.count }
        return Feedback.details(hiding: names)
    }

    public func showLogs() { window?.open(folder: Log.path) }

    public func backUp() {
        window?.pickFile(saving: "Umbra Backup \(Folder.stamp().prefix(10)).json", in: Folder.home) { [weak self] path in
            guard let self else { return }
            do { try Backup(settings: settings, hosts: hosts, snippets: snippets, workspaces: sets, webApps: webApps.saved).write(to: URL(fileURLWithPath: path)) } catch {
                Log.add("Backing up didn't work", error)
                window?.tell("Umbra couldn't save the backup", error.localizedDescription)
            }
        }
    }

    /// Yours, or one of those Umbra makes before each new version.
    public func restoreBackup() {
        let own = FileManager.default.fileExists(atPath: Backup.folder.path) ? Backup.folder.path : Folder.home
        window?.pickFile(saving: nil, in: own) { [weak self] path in
            guard let self else { return }
            do {
                let found = try Backup.read(URL(fileURLWithPath: path))
                window?.confirm("Restore this backup?", "It's from \(found.made.formatted(date: .long, time: .shortened)), with your settings, \(found.words). They take the place of what you have now, and Umbra keeps a copy of that. Hosts, snippets and workspaces can run commands, so only restore a backup that's yours.", yes: "Restore") { [weak self] in self?.use(found) }
            } catch { window?.tell("Umbra can't restore that", error.localizedDescription) }
        }
    }

    func use(_ found: Backup) {
        do { try Backup.putBy("before restoring") } catch {
            Log.add("Restoring didn't work", error)
            window?.tell("Umbra couldn't keep a copy of what you have", "Nothing was changed. \(error.localizedDescription)")
            return
        }
        if let new = found.settings { settings = new }
        if let new = found.hosts { hosts = new; keep(hostStore, new) }
        if let new = found.snippets { snippets = new; keep(snippetStore, new) }
        if let new = found.workspaces { sets = new.filter { !$0.tabs.isEmpty }; keep(setStore, sets) }
        if let new = found.webApps { webApps.saved = new; keep(savedWebStore, new) }
        publish()
        changed()
    }

    public func end() {
        saveTabs()
        isTicking = false
        server?.stop()
        clearHopFiles()
        // Nothing would bring them back, so none is left running unseen.
        let ending = settings.restoresTabs ? [] : sessions.values.filter(\.outlastsUmbra)
        for session in ending { session.endThere() }
        if !ending.isEmpty { Thread.sleep(forTimeInterval: 0.5) }
        for session in sessions.values { session.hangUp() }
        for tab in tabs { tab.files?.close() }
        webApps.stopAll()
        publish()
        runs.stop()
        if settings.keepsHistory { history.finishSaving() }
        updater.finish()
    }

    private func tick() {
        guard isTicking else { return }
        for session in sessions.values { session.watch(); session.watchConnection(); if session.hasNotes { session.tick() } }
        ticks += 1
        if ticks % 5 == 1 {
            publishTabs()
            for session in sessions.values { session.keepFolder() }
            // How long each has been at it.
            if window?.showsOverview == true { readBranches(); changed() }
        }
        // Once it's known which are on.
        if ticks % 75 == 0, knowsDevices { keepUpHealth() }
        Main.after(0.4) { [weak self] in self?.tick() }
    }

    /// Several changes at once redraw the window once.
    func changed() {
        guard !willTell else { return }
        willTell = true
        Main.run { [weak self] in
            self?.willTell = false
            self?.looked()
            self?.window?.workspaceChanged()
        }
    }

    private func keep<T>(_ store: Store<T>, _ value: T) {
        do { try store.save(value); isTold = false } catch {
            Log.add("Umbra couldn't save your \(store.name)", error)
            // Once, not at every change.
            if !isTold { isTold = true; window?.tell("Umbra couldn't save your \(store.name)", "Changes are lost when Umbra quits. \(error.localizedDescription)") }
        }
    }

    // MARK: Lasting terminals

    /// Another computer you can have terminals last on. A host that runs a command of its own is left to that.
    public struct Lasts: Identifiable, Equatable { public let id: String, name: String }
    public var canLast: [Lasts] {
        var seen: Set<String> = []
        let all = devices.filter { !$0.isMe && $0.takesSSH && $0.system != "windows" }.map { Lasts(id: $0.target(config).label, name: $0.name) }
            + hosts.filter { $0.command.isEmpty }.map { Lasts(id: SSHTarget($0).label, name: $0.name) }
        return all.filter { seen.insert($0.id).inserted }
    }
    public func lasts(on id: String) -> Bool { settings.lasting.contains(id) }
    public func setLasts(_ isOn: Bool, on id: String) { settings.lasting = settings.lasting.filter { $0 != id } + (isOn ? [id] : []) }
    private func lasts(_ place: Session.Place) -> Bool { if case .ssh(let target, _, "") = place { lasts(on: target.label) } else { false } }

    /// Terminals with something to lose when Umbra closes.
    public var busyCount: Int { sessions.values.filter { $0.isBusy && !(settings.restoresTabs && $0.outlastsUmbra) }.count }

    /// Files you've changed and not saved.
    public var unsaved: [TextDocument] { tabs.compactMap(\.document).filter(\.isEdited) }

    /// What you'd lose if Umbra closed now, or nil.
    public var leaving: String? {
        let files = unsaved, busy = busyCount
        var words: [String] = []
        if files.count == 1 { words.append("What you've changed in “\(files[0].name)” isn't saved, and will be lost.") }
        if files.count > 1 { words.append("\(files.count) files have changes that aren't saved. They will be lost.") }
        if busy == 1 { words.append("A terminal is still busy or connected, and will be closed.") }
        if busy > 1 { words.append("\(busy) terminals are still busy or connected, and will be closed.") }
        if runs.isRunning { words.append("A snippet is still running on your devices.") }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    // MARK: Computers

    /// What can be reached without a terminal: your devices, then saved hosts that aren't among them.
    public var machines: [Machine] {
        var seen: Set<String> = []
        let own = devices.filter { !$0.isMe && $0.takesSSH && $0.system != "windows" }.map { Machine(target: $0.target(config), name: $0.name, isOnline: $0.isOnline) }
        return (own + hosts.map { Machine(target: SSHTarget($0), name: $0.name, isOnline: true) }).filter { seen.insert($0.id).inserted }
    }
    public var thisMachine: Machine { Machine(target: nil, name: "This Computer", isOnline: true) }
    public func machine(_ device: Device) -> Machine? { let id = device.target(config).label; return device.isMe ? nil : machines.first { $0.id == id } }
    public func machine(_ host: SavedHost) -> Machine { let id = SSHTarget(host).label; return machines.first { $0.id == id } ?? Machine(target: SSHTarget(host), name: host.name, isOnline: true) }

    /// The web apps on it, or on the one in front of you, or the last one looked at.
    public func showWebApps(_ machine: Machine? = nil) {
        var wanted = machine
        if wanted == nil, case .ssh(let target, _, _) = session?.place { wanted = machines.first { $0.target == target } }
        if let wanted, wanted.id != webApps.machine?.id || !webApps.isLooking { webApps.look(at: wanted) }
        else if webApps.machine == nil, let only = machines.first(where: \.isOnline) { webApps.look(at: only) }
        window?.showWebApps()
    }

    /// Under a name of yours, in the sidebar and search.
    public func save(_ tunnel: Tunnel) { save(tunnel.listener, on: tunnel.machine, name: tunnel.name) }
    public func save(_ row: WebApps.Row) { if let machine = webApps.machine { save(row.listener, on: machine, name: row.name) } }
    private func save(_ listener: Listener, on machine: Machine, name: String) {
        guard let target = machine.target, !webApps.saved.contains(where: { $0.isSame(target, listener.port) }) else { return }
        ask(webApp: SavedWebApp(name: name, target: target, machine: machine.name, port: listener.port, host: listener.host), "Save this web app", "It's listed with your devices and in search, and opens in one press. Umbra keeps its name, device and port, not what's on the page.")
    }
    public func rename(_ one: SavedWebApp) { ask(webApp: one, "Rename web app", "") }
    private func ask(webApp one: SavedWebApp, _ title: String, _ words: String) {
        window?.askText(title, words, one.name) { [weak self] name in
            let name = Safety.line(name, most: 60)
            guard let self, !name.isEmpty else { return }
            var new = one
            new.name = name
            webApps.saved = webApps.saved.filter { $0.id != one.id } + [new]
            webApps.rename(new)
            keep(savedWebStore, webApps.saved)
            publish()
            changed()
        }
    }
    public func delete(_ one: SavedWebApp) {
        window?.confirm("Remove “\(one.name)” from your web apps?", "Only the saved entry goes. The app itself goes on there.", yes: "Remove") { [weak self] in
            guard let self else { return }
            webApps.saved.removeAll { $0.id == one.id }
            keep(savedWebStore, webApps.saved)
            changed()
        }
    }

    public func showRuns(_ snippet: Snippet? = nil) {
        if !runs.isRunning { runs.clear(); runs.snippet = snippet ?? runs.snippet.flatMap { old in snippets.first { $0.id == old.id } } ?? snippets.first }
        window?.showRuns()
    }

    // MARK: Saved workspaces

    /// The tabs open now, under a name. Under one that's taken, it takes that one's place.
    public func saveSet() {
        let now = savedTabs(isFresh: true)
        guard !now.isEmpty else { window?.tell("There's nothing to save", "A workspace keeps terminals. Files and web apps aren't part of it."); return }
        window?.askText("Save these tabs as a workspace", "Opening it later opens the same terminals and splits, on the same devices. Files aren't part of it.", "") { [weak self] name in
            guard let self else { return }
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            guard let old = sets.first(where: { $0.name.lowercased() == name.lowercased() }) else { return put(TabSet(name: name, tabs: now)) }
            replace(old, with: now)
        }
    }
    /// With the tabs open now.
    public func replace(_ old: TabSet) {
        let now = savedTabs(isFresh: true)
        guard !now.isEmpty else { window?.tell("There's nothing to save", "A workspace keeps terminals, and none is open."); return }
        replace(old, with: now)
    }
    private func replace(_ old: TabSet, with tabs: [SavedTab]) {
        window?.confirm("Replace the workspace “\(old.name)”?", "It had \(old.words). It will have the tabs open now.", yes: "Replace") { [weak self] in var new = old; new.tabs = tabs; self?.put(new) }
    }
    public func rename(_ old: TabSet) {
        window?.askText("Rename workspace", "", old.name) { [weak self] name in
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            var new = old
            new.name = name
            self?.put(new)
        }
    }
    private func put(_ set: TabSet) {
        if let index = sets.firstIndex(where: { $0.id == set.id }) { sets[index] = set } else { sets.append(set) }
        sets.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        keep(setStore, sets)
        publish()
        changed()
    }
    public func delete(_ set: TabSet) {
        window?.confirm("Delete the workspace “\(set.name)”?", "Your open tabs stay as they are.", yes: "Delete") { [weak self] in
            guard let self else { return }
            sets.removeAll { $0.id == set.id }
            keep(setStore, sets)
            publish()
            changed()
        }
    }

    /// Beside the tabs that are open. None is closed.
    public func open(_ set: TabSet) {
        let first = tabs.count
        append(set.tabs)
        select(first)
    }

    // MARK: Tabs and splits

    public var tab: Tab? { tabs.indices.contains(selected) ? tabs[selected] : nil }
    public var session: Session? { tab.flatMap { sessions[$0.focused] } }
    /// Whose notes to show: this terminal's, or those of the one beside it that has some.
    public var noted: Session? {
        if let session, session.hasNotes { return session }
        return tab?.split?.sessions.lazy.compactMap { self.sessions[$0] }.first { $0.hasNotes }
    }
    public func title(_ tab: Tab) -> String { tab.document.map { $0.name + ($0.isEdited ? " •" : "") } ?? (tab.files != nil ? "Files" : sessions[tab.focused]?.title ?? "") }

    private func add(_ tab: Tab, select: Bool = true) {
        let place = tabs.isEmpty ? 0 : selected + 1
        tabs.insert(tab, at: place)
        if select { selected = place }
        changed()
    }

    private func makeSession(_ place: Session.Place, openedBy: String? = nil, lasting: String? = nil) -> Session {
        count += 1
        let session = Session(id: "s\(count)", place: place, openedBy: openedBy)
        sessions[session.id] = session
        session.marksCommands = settings.marksCommands
        session.wantsCommands = settings.keepsHistory
        if case .ssh(let target, _, _) = place { session.isSetUp = settings.setUp.contains(target.label) }
        session.ran = { [weak self, weak session] in if let session { self?.log($0, in: session) } }
        session.lasting = lasting ?? (lasts(place) ? Lasting.newName() : nil)
        session.colors = { [weak self] in self?.window.map { ($0.theme.text, $0.theme.background) } ?? (RGB(0xffffff), RGB(0)) }
        session.changed = { [weak self] in self?.changed() }
        session.happened = { [weak self, weak session] in if let session { self?.heed($0, in: session) } }
        session.ended = { [weak self, weak session] _ in
            guard let self, let session else { return }
            // One you left on purpose goes. One that failed, or that an AI is working with, stays to be read.
            if !session.failed, !session.isShared { if dropDown !== session { remember(.one(session.restored, session.customTitle), from: session.id) }; remove(session.id) } else { session.sayEnded() }
        }
        return session
    }

    @discardableResult public func newTab(_ place: Session.Place? = nil) -> Session {
        let session = makeSession(place ?? .local(folder: self.session?.folder))
        count += 1
        add(Tab(id: count, split: .one(session.id)))
        return session
    }

    /// A tab of its own for installing an update. It goes when that has worked, and stays to be read when it hasn't.
    func runInstaller(_ argv: [String], title: String, ended: @escaping @MainActor (Bool) -> Void, closed: @escaping @MainActor () -> Void) {
        let session = newTab(.local(folder: Folder.home))
        session.program = argv
        session.customTitle = title
        session.closed = closed
        session.ended = { [weak self, weak session] code in
            guard let self, let session else { return }
            // The last tab would take the window with it.
            if code == 0 { session.closed = {}; if tabs.count == 1 { newTab() }; remove(session.id) } else { session.sayEnded() }
            ended(code == 0)
        }
    }
    func showInstaller() { if let id = sessions.values.first(where: { $0.program != nil })?.id { focus(id) } }

    public func open(_ device: Device) { newTab(.ssh(device.target(config), name: device.name, command: "")) }
    public func open(_ host: SavedHost) { newTab(.ssh(SSHTarget(host), name: host.name, command: host.command)) }

    /// `name`, `user@name` or `user@name:22`, as typed in the palette.
    public static func target(_ text: String) -> SSHTarget? {
        var rest = text.trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("ssh ") { rest = String(rest.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
        var target = SSHTarget(address: rest)
        if let at = rest.lastIndex(of: "@") { target.user = String(rest[..<at]); target.address = String(rest[rest.index(after: at)...]) }
        let parts = target.address.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let port = Int(parts[1]) { target.address = String(parts[0]); target.port = port }
        return (try? SSH.check(target)) == nil ? nil : target
    }

    public func split(_ axis: Axis) {
        guard let tab, let split = tab.split, let from = session else { return }
        let new = makeSession(from.restored)
        tab.split = split.splitting(from.id, axis, with: new.id)
        tab.focused = new.id
        changed()
    }

    /// From a terminal on another computer, that computer's files.
    public func openFiles(_ place: FilePlace? = nil) {
        var place = place
        if place == nil, case .ssh(let target, let name, _) = session?.place { place = .device(target, name: name) }
        if let index = tabs.firstIndex(where: { $0.files != nil }) {
            selected = index
            if let place, tabs[index].files?.right.place != place { tabs[index].files?.right.go(to: place) }
            return changed()
        }
        let browser = FileBrowser { [weak self] in self?.changed() } edit: { [weak self] in self?.edit($0, $1) }
        browser.left.go(to: .here)
        if let place { browser.right.go(to: place) }
        count += 1
        add(Tab(id: count, files: browser))
    }

    /// A text file, in a tab of its own. One that's open already comes to the front.
    public func edit(_ place: FilePlace, _ path: String) {
        if let index = tabs.firstIndex(where: { $0.document?.place == place && $0.document?.path == path }) { return select(index) }
        let document = TextDocument(place, path, self)
        count += 1
        add(Tab(id: count, document: document))
        document.load()
    }
    public var document: TextDocument? { tab?.document }

    public func select(_ index: Int) { if tabs.indices.contains(index), index != selected { selected = index; changed() } }
    public func selectNext(_ step: Int) { if !tabs.isEmpty { select((selected + step + tabs.count) % tabs.count) } }
    public func move(from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else { return }
        let current = tab?.id
        tabs.insert(tabs.remove(at: from), at: to)
        selected = tabs.firstIndex { $0.id == current } ?? 0
        changed()
    }

    public func focus(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.split?.sessions.contains(id) == true }) else { return }
        guard tabs[index].focused != id || index != selected else { return }
        tabs[index].focused = id
        selected = index
        changed()
    }

    public func focusNext(_ step: Int) {
        guard let all = tab?.split?.sessions, let at = all.firstIndex(of: tab!.focused) else { return }
        focus(all[(at + step + all.count) % all.count])
    }

    /// Closes the terminal in front, or the whole tab, asking first if something's running.
    public func close(tab index: Int? = nil) {
        guard let tab = index.map({ tabs.indices.contains($0) ? tabs[$0] : nil }) ?? tab else { return }
        if let document = tab.document {
            guard document.isEdited else { return drop(tab) }
            window?.choose("Save “\(document.name)” before closing?", "What you've changed is lost otherwise.", ["Save", "Don't Save", "Cancel"]) { [weak self] in
                if $0 == 0 { document.save { self?.drop(tab) } } else if $0 == 1 { self?.drop(tab) }
            }
            return
        }
        if let files = tab.files {
            let close: @MainActor @Sendable () -> Void = { [weak self] in files.close(); self?.drop(tab) }
            if files.isCopying { window?.confirm("Stop copying?", "Files are still being copied. The ones already done stay.", yes: "Stop", then: close) } else { close() }
            return
        }
        let ids = index == nil ? [tab.focused] : tab.split?.sessions ?? []
        let busy = ids.compactMap { sessions[$0] }.filter { $0.isBusy || $0.outlastsUmbra }
        let close: @MainActor @Sendable () -> Void = { [weak self] in
            // Before they end, while their folders are known.
            if let split = tab.split, let root = self?.node(index == nil ? .one(tab.focused) : split) { self?.remember(root.fresh, from: ids[0]) }
            for id in ids { self?.sessions[id]?.endThere(); self?.remove(id) }
        }
        if busy.isEmpty { close() } else {
            window?.confirm("Close “\(busy[0].title)”?", busy[0].isReconnecting ? "Umbra can't reach the other computer now, so the terminal may keep running there." : busy[0].outlastsUmbra ? "This ends it on the other computer too, with anything running in it. To leave it running, quit Umbra instead. It comes back when you open Umbra again." : busy[0].isRemote ? "You'll be disconnected." : "A program is still running in it.", yes: "Close", then: close)
        }
    }

    private func remember(_ root: SavedTab.Node, from id: String) {
        closed.append((root, tabs.firstIndex { $0.split?.sessions.contains(id) == true } ?? tabs.count))
        if closed.count > 20 { closed.removeFirst() }
    }

    public var canReopen: Bool { !closed.isEmpty }
    /// The latest you closed: the same places, names and splits, with new shells.
    public func reopenTab() {
        guard let last = closed.popLast() else { return }
        append([SavedTab(root: last.root)])
        let new = tabs.removeLast(), place = min(last.place, tabs.count)
        tabs.insert(new, at: place)
        new.focused = new.split?.sessions.first ?? ""
        selected = place
        changed()
    }

    // MARK: The drop-down terminal

    /// The one there is, or a new one.
    public func dropDownSession() -> Session {
        if let dropDown { return dropDown }
        let session = makeSession(.local(folder: Folder.home))
        dropDown = session
        return session
    }
    /// Out of the way of other apps, and here for longer.
    public func moveDropDownToTab() {
        guard let session = dropDown else { return }
        dropDown = nil
        window?.showDropDown(false)
        count += 1
        add(Tab(id: count, split: .one(session.id)))
        window?.comeForward()
    }

    private func drop(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: index)
        if index < selected || selected >= tabs.count { selected = max(0, selected - 1) }
        changed()
        if tabs.isEmpty { window?.closeWindow() }
    }

    func remove(_ id: String) {
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.closed()
        forgetAlert(id)
        if dropDown === session { dropDown = nil; window?.showDropDown(false); changed() }
        guard let tab = tabs.first(where: { $0.split?.sessions.contains(id) == true }) else { return }
        let before = tab.split!.sessions
        guard let rest = tab.split!.removing(id) else { return drop(tab) }
        tab.split = rest
        if tab.focused == id { tab.focused = rest.sessions[min(max(0, before.firstIndex(of: id)! - 1), rest.sessions.count - 1)] }
        changed()
    }

    // MARK: Alerts

    private func isWatched(_ session: Session) -> Bool { session === dropDown ? window?.isDropDownInFront == true : window?.isInFront == true && tab?.split?.sessions.contains(session.id) == true }

    /// Whatever's in front of you needs no mark. Call it when the window comes to the front.
    public func looked() {
        if window?.isDropDownInFront == true, let dropDown, dropDown.attention != nil { dropDown.attention = nil; forgetAlert(dropDown.id) }
        guard window?.isInFront == true else { return }
        for session in tab?.split?.sessions.compactMap({ sessions[$0] }) ?? [] where session.attention != nil {
            session.attention = nil
            forgetAlert(session.id)
        }
    }

    /// The most pressing of its terminals.
    public func attention(_ tab: Tab) -> Attention? { (tab.split?.sessions ?? []).compactMap { sessions[$0]?.attention }.max { $0.rawValue < $1.rawValue } }

    func heed(_ event: Session.Happening, in session: Session) {
        guard session.program == nil, sessions[session.id] != nil, !isWatched(session) else { return }
        // Titles are Umbra's own words, so no program can pass its message off as something else.
        let name = Safety.line(session.plainName, most: 40), long = Double(settings.longCommand)
        let title: String, words: String, tells: Bool, gap: Double
        switch event {
        case .ended(let code, let seconds):
            guard seconds >= long else { return }
            let isBad = code.map { $0 != 0 } ?? false
            session.attention = isBad ? .failed : .finished
            title = isBad ? "A command failed" : "A command finished"
            words = "In “\(name)”, after \(ShellCommand.time(seconds))" + (isBad ? " (code \(code!))" : "")
            (tells, gap) = (settings.tellsWhenDone, 0)
        case .done(let app, let isGood, let seconds):
            guard seconds >= long else { return }
            session.attention = isGood ? .finished : .failed
            title = isGood ? "A program is done" : "A program ran into a problem"
            words = "\(app.isEmpty ? "The program" : app) in “\(name)”, after \(ShellCommand.time(seconds))"
            (tells, gap) = (settings.tellsWhenDone, 3)
        case .asked(let message):
            gap = session.attention == .waiting ? 15 : 3
            session.attention = .waiting
            title = "A terminal needs you"
            let said = Safety.line(message, most: 160)
            words = "“\(name)”" + (said.isEmpty ? "" : " says: \(said)")
            tells = settings.tellsWhenNeeded
        case .rang:
            // Some programs ring again and again.
            guard session.attention != .waiting else { return }
            session.attention = .waiting
            title = "A terminal needs you"
            words = "“\(name)” rang its bell."
            (tells, gap) = (settings.tellsWhenNeeded, 3)
        }
        guard tells, Date().timeIntervalSince(session.lastNotice) >= gap else { return }
        session.lastNotice = Date()
        alert(Notice(session: session.id, title: title, words: words), session.attention ?? .finished, about: session)
    }

    /// What the last command printed, on the clipboard.
    public func copyLastOutput() {
        guard let session else { return }
        guard let text = session.lastOutputText(hidesSecrets: false) else { return explainMarks(session) }
        if text.isEmpty { window?.tell("Nothing to copy", "The last command printed nothing.") } else { window?.copy(text) }
    }

    public func jump(_ step: Int) {
        guard let session else { return }
        if session.hasMarks { window?.jump(step) } else { explainMarks(session) }
    }

    private func explainMarks(_ session: Session) {
        if session.canSetUp { return setUp(session) }
        window?.tell("Umbra can't tell where commands start yet", settings.marksCommands
            ? "It can once you've run one in this terminal. This works in bash 4.4 or later and zsh."
            : "“Mark each command” is off in Settings, under Terminals. Turn it on, then open a new tab.")
    }

    /// The same on another computer, which has to be told once.
    public func setUp(_ session: Session) {
        window?.confirm("Set up command marks on \(session.isRemote ? "“\(session.title)”" : "this computer")?", "Umbra can then tell you when a command there finishes, and whether it worked. It types one line into this terminal, which should be at a prompt. The line saves a small script in ~/.config/umbra on that computer and adds a line to ~/.bashrc and ~/.zshrc to load it.", yes: "Set Up") { [weak self] in
            do {
                try session.type(ShellHook.remote)
                guard let self, case .ssh(let target, _, _) = session.place else { return }
                if !settings.setUp.contains(target.label) { settings.setUp.append(target.label) }
                session.isSetUp = true
            } catch { self?.window?.tell("Umbra couldn't type that", error.localizedDescription) }
        }
    }

    // MARK: Restoring

    private var lastSaved: [SavedTab]?

    /// At the end, and now and then in case there's no proper end.
    public func saveTabs() {
        let now = settings.restoresTabs ? savedTabs(isFresh: false) : []
        guard now != lastSaved else { return }
        lastSaved = now
        keep(tabStore, now)
    }

    private func savedTabs(isFresh: Bool) -> [SavedTab] {
        tabs.compactMap { $0.split.flatMap(node).map { SavedTab(root: isFresh ? $0.fresh : $0) } }
    }

    private func node(_ split: Split) -> SavedTab.Node? {
        switch split {
        case .one(let id): return sessions[id].flatMap { $0.program == nil ? $0 : nil }.map { .one($0.restored, $0.customTitle, $0.lasting) }
        case .two(let axis, let a, let b):
            guard let a = node(a) else { return node(b) }
            guard let b = node(b) else { return a }
            return .two(axis, a, b)
        }
    }

    private func restore() { append(tabStore.load() ?? []) }

    private func append(_ saved: [SavedTab]) {
        func split(_ node: SavedTab.Node) -> Split {
            switch node {
            case .one(let place, let title, let lasting):
                let session = makeSession(place, lasting: lasting)
                session.isKept = lasting != nil
                session.customTitle = title
                return .one(session.id)
            case .two(let axis, let a, let b): return .two(axis, split(a), split(b))
            }
        }
        for one in saved {
            let root = split(one.root)
            count += 1
            tabs.append(Tab(id: count, split: root))
        }
    }

    // MARK: Hosts and snippets

    public func refreshDevices() {
        Main.background { (Tailnet.load(), SSHConfig.load()) } then: { [weak self] result in
            guard let self, case .success(let (found, config)) = result else { return }
            findApps()
            if found != nil && found! != devices || config != self.config || isTailscaleOn != (found != nil) {
                if let found { devices = found }
                isTailscaleOn = found != nil
                self.config = config
                changed()
            }
            if !knowsDevices { knowsDevices = true; if isTicking { followWaiting() } }
            publish()
            Main.after(20) { [weak self] in if self?.isTicking == true { self?.saveTabs(); self?.refreshDevices() } }
        }
    }

    public func save(_ host: SavedHost) throws {
        var host = host
        host.name = host.name.trimmingCharacters(in: .whitespaces)
        host.address = host.address.trimmingCharacters(in: .whitespaces)
        host.user = host.user.trimmingCharacters(in: .whitespaces)
        try SSH.check(SSHTarget(host))
        if host.name.isEmpty { host.name = host.address }
        if let index = hosts.firstIndex(where: { $0.id == host.id }) { hosts[index] = host } else { hosts.append(host) }
        hosts.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        keep(hostStore, hosts)
        publish()
        changed()
    }
    public func delete(_ host: SavedHost) { hosts.removeAll { $0.id == host.id }; keep(hostStore, hosts); publish(); changed() }

    public func save(_ snippet: Snippet) throws {
        guard !snippet.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem("Type a command for the snippet.") }
        var snippet = snippet.withAsks
        // One called after its command is called after the new one.
        if let old = snippets.first(where: { $0.id == snippet.id }), old.name == snippet.name, old.name == String(old.command.prefix(40)) { snippet.name = "" }
        if snippet.name.trimmingCharacters(in: .whitespaces).isEmpty { snippet.name = String(snippet.command.prefix(40)) }
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) { snippets[index] = snippet } else { snippets.append(snippet) }
        keep(snippetStore, snippets)
        publish()
        changed()
    }
    public func delete(_ snippet: Snippet) { snippets.removeAll { $0.id == snippet.id }; keep(snippetStore, snippets); publish(); changed() }

    // MARK: AI

    var sharedSessions: [Session] { sessions.values.filter(\.isShared).sorted { Int($0.id.dropFirst())! < Int($1.id.dropFirst())! } }

    /// A tab of its own, in view but without taking the keys from what you're typing in.
    func openForAI(title: String, folder: String?, by client: String) throws -> Session {
        guard sessions.values.filter({ $0.openedBy != nil }).count < 8 else { throw Problem("There are already 8 sessions opened by AIs. Use one of those, or ask for one to be closed.") }
        if let folder {
            var isFolder: ObjCBool = false
            guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { throw Problem("folder must be the full path of a folder on this computer.") }
        }
        let session = makeSession(.local(folder: folder), openedBy: client)
        session.customTitle = title
        count += 1
        tabs.append(Tab(id: count, split: .one(session.id)))
        // Without a window's size yet, it starts with this one.
        session.start(columns: 100, rows: 30)
        changed()
        return session
    }

    /// What a tab is doing, in a few words, and how far along an AI's steps are.
    public func status(_ tab: Tab) -> (words: String, progress: Double?) {
        if let document = tab.document { return (document.isSaving ? "Saving" : document.isEdited ? "Not saved" : "On \(document.place.name)", nil) }
        guard let session = sessions[tab.focused] else { return (tab.files == nil ? "" : "Files", nil) }
        let steps = session.hasNotes ? session.notes.steps : [], behind = steps.filter { ![.todo, .running].contains($0.status) }.count
        if let running = steps.first(where: { $0.status == .running }) { return ("Running \(running.command.prefix(60))", Double(behind) / Double(steps.count)) }
        if !steps.isEmpty { return ("\(behind) of \(steps.count) steps done", Double(behind) / Double(steps.count)) }
        if let wants = attention(tab) { return (wants.words, nil) }
        if let status = session.programStatus, status.state == .working || status.state == .blocked {
            let app = status.app.isEmpty ? "A program" : status.app
            return (status.state == .working ? "\(app) is working" : "\(app) needs you", nil)
        }
        switch session.state {
        case .ended: return (session.isReconnecting ? "Reconnecting" : session.isUnopened ? "Not started" : "Ended", nil)
        case .waitingForPassword: return ("Waiting for a password", nil)
        case .running where !session.isRemote: return ("Running", nil)
        default: return (session.isRemote ? "Connected" : "Ready", nil)
        }
    }

    // MARK: Command palette

    public struct Action: Identifiable {
        public let title: String
        public let detail: String
        public let kind: Kind
        public let run: @MainActor () -> Void
        /// Its shortcut in words, if it has one.
        public var keys = ""
        /// What it's about, for its picture.
        public enum Kind: Sendable { case command, tab, host, files, snippet, look, ai, web, tabs }
        public var id: String { title + "\n" + detail }
    }

    private func everything() -> [Action] {
        func action(_ title: String, _ detail: String = "", _ kind: Action.Kind = .command, _ run: @escaping @MainActor () -> Void) -> Action { Action(title: title, detail: detail, kind: kind, run: run) }
        var all = [
            action("New Tab") { [weak self] in self?.newTab() },
            action("Split Side by Side") { [weak self] in self?.split(.sideBySide) },
            action("Split Top and Bottom") { [weak self] in self?.split(.stacked) },
            action("Browse Files", "", .files) { [weak self] in self?.openFiles() },
            action("Find in Terminal") { [weak self] in self?.window?.showFind() },
            action("Copy Last Output", "What the last command printed") { [weak self] in self?.copyLastOutput() },
            action("Previous Command") { [weak self] in self?.jump(-1) },
            action("Next Command") { [weak self] in self?.jump(1) },
            action("Close Terminal") { [weak self] in self?.close() },
            action("New Host") { [weak self] in self?.window?.edit(host: nil) },
            action("New Snippet") { [weak self] in self?.window?.edit(snippet: nil) },
            action("Save Tabs as Workspace", "To open them together again", .tabs) { [weak self] in self?.saveSet() },
            action("Web Apps on Your Devices", "Open one in your browser", .web) { [weak self] in self?.showWebApps() },
            action("Device Health", "Disks, memory, updates and more", .host) { [weak self] in self?.showHealth() },
            action("Run a Snippet on Several Devices", "", .snippet) { [weak self] in self?.showRuns() },
            action("All Terminals", "What each is doing, and where", .tab) { [weak self] in self?.window?.showOverview() },
            action("Command History", settings.keepsHistory ? "Find a command and run it again" : "Off until you turn it on") { [weak self] in self?.window?.showHistory() },
            action("Drop-Down Terminal", "One that comes over other apps", .tab) { [weak self] in self?.window?.showDropDown(true) },
            action("Settings") { [weak self] in self?.window?.showSettings(nil) },
            action("Check for Updates", "You have \(Umbra.version)") { [weak self] in self?.updater.checkAndTell() },
            action("Set Up Umbra", "The screens a new Umbra starts with") { [weak self] in self?.window?.showSetup() },
            action("What's New", "In each version of Umbra") { [weak self] in self?.window?.showNews() },
            action("Send Feedback", "Report a problem or ask for something") { [weak self] in self?.window?.showFeedback(crashed: false) },
            action("Show Logs", "Errors and crashes, kept on this computer") { [weak self] in self?.showLogs() },
            action("Back Up Settings", "With your hosts, snippets, workspaces and saved web apps") { [weak self] in self?.backUp() },
            action("Restore from Backup") { [weak self] in self?.restoreBackup() },
        ]
        all += SettingsPage.allCases.map { page in action("Settings: \(page.title)", page.words) { [weak self] in self?.window?.showSettings(page) } }
        if canReopen { all.insert(action("Reopen Closed Tab", "With a new shell", .tab) { [weak self] in self?.reopenTab() }, at: 1) }
        if let next = wanting.first.flatMap({ sessions[$0] }) { all.insert(action(Self.nextHelp, "\(next.title): \(next.wants?.words ?? "")", .tab) { [weak self] in self?.goToNext() }, at: 0) }
        if settings.layout != .hop { all.append(action(settings.showsSidebar ? "Hide Sidebar" : "Show Sidebar") { [weak self] in self?.settings.showsSidebar.toggle() }) }
        all += sending.map { one in action(one.title, one.title.hasSuffix("Hop") ? "What you've selected, or the last output" : one.title.hasPrefix("Show") ? "The files and lines the last command named" : "This folder, or the file you've selected") { one.run() } }
        // Only Umbra's own: what comes next has names you gave.
        for index in all.indices { all[index].keys = Shortcut.named(all[index].title).flatMap { settings.keys(for: $0)?.title } ?? "" }
        if let document, document.isEdited { all.insert(action("Save \(document.name)", document.place.name, .files) { document.save() }, at: 0) }
        if let session {
            if session.canSetUp { all.append(action("Set Up Command Marks on \(session.isRemote ? session.title : "This Computer")", "Alerts and results") { [weak self] in self?.setUp(session) }) }
            all.append(session.isShared
                ? action("Stop AI Access", session.title, .ai) { session.stopSharing() }
                : action("Share This Terminal with AIs", session.title, .ai) { [weak self] in self?.askToShare(session) })
            all.append(action("Attach a Claude Session", session.title, .ai) { [weak self] in self?.showClaude(session) })
            if !session.isShared { all[all.count - 2].keys = settings.keys(for: .shareAI)?.title ?? "" }
            if session.canRelink, let one = session.attached ?? session.lost { all.append(action("Relink “\(one.name)”", session.title, .ai) { [weak self] in self?.relink(session) }) }
        }
        all += tabs.enumerated().filter { $0.offset != selected }.map { index, tab in action(title(tab), "Go to tab \(index + 1)", .tab) { [weak self] in self?.select(index) } }
        all += hosts.map { host in action(host.name, "Connect to \(SSHTarget(host).label)", .host) { [weak self] in self?.open(host) } }
        all += devices.filter { !$0.isMe && $0.takesSSH }.map { device in action(device.name, device.isOnline ? "Connect over Tailscale" : "Connect over Tailscale (offline)", .host) { [weak self] in self?.open(device) } }
        all += devices.filter { !$0.isMe && $0.takesSSH }.map { device in action("Files on \(device.name)", device.isOnline ? "" : "Offline", .files) { [weak self] in self.map { $0.openFiles(.device($0.fileTarget(device), name: device.name)) } } }
        all += hosts.map { host in action("Files on \(host.name)", "", .files) { [weak self] in self?.openFiles(.device(SSHTarget(host), name: host.name)) } }
        all += snippets.map { snippet in action(snippet.name, snippet.runs ? "Run snippet" : "Type snippet", .snippet) { [weak self] in self?.use(snippet) } }
        all += sets.map { set in action(set.name, "Open workspace, \(set.words)", .tabs) { [weak self] in self?.open(set) } }
        all += machines.map { machine in action("Web Apps on \(machine.name)", machine.isOnline ? "" : "Offline", .web) { [weak self] in self?.showWebApps(machine) } }
        all += webApps.saved.map { one in action(one.name, "Saved web app on \(one.machine)", .web) { [weak self] in self?.webApps.open(one) } }
        all += webApps.remembered.map { one in action(one.name, "Web app on \(one.machine.name)", .web) { [weak self] in self?.openWebApp(one.listener, on: one.machine, name: one.name) } }
        all += Layout.allCases.filter { $0 != settings.layout }.map { layout in action("Layout: \(layout.name)", layout.words, .look) { [weak self] in self?.settings.use(layout) } }
        all += Theme.all.map { theme in action("Theme: \(theme.name)", theme.isDark ? "Dark" : "Light", .look) { [weak self] in self?.use(theme) } }
        return all
    }

    /// With its window, which says how it's going.
    private func openWebApp(_ listener: Listener, on machine: Machine, name: String) {
        if webApps.machine?.id != machine.id { webApps.look(at: machine) }
        webApps.open(listener, on: machine, name: name)
        window?.showWebApps()
    }

    func fileTarget(_ device: Device) -> SSHTarget { device.target(config) }

    public func actions(_ query: String) -> [Action] {
        let query = query.trimmingCharacters(in: .whitespaces)
        var found = Fuzzy.sort(everything(), query) { $0.title }
        if (query.hasPrefix("ssh ") || query.contains("@")), let target = Self.target(query) {
            found.insert(Action(title: "Connect to \(target.label)", detail: "SSH", kind: .host) { [weak self] in self?.newTab(.ssh(target, name: target.address, command: "")) }, at: 0)
        }
        return found
    }

    public func use(_ theme: Theme) {
        if theme.isDark { settings.darkTheme = theme.name } else { settings.lightTheme = theme.name }
        // Picking a dark theme in light mode should show it.
        if let window, window.theme.isDark != theme.isDark { settings.appearance = theme.isDark ? .dark : .light }
    }

    public func askToShare(_ session: Session) {
        guard session.canShare else { if !session.isShared { window?.tell("This tab can't be shared", "It's installing an update, and may ask for your password.") }; return }
        window?.confirm("Share “\(session.title)” with AIs?", "Any AI tool on this computer that uses Umbra, such as Claude Code, can read this terminal, including what's already in it, and send it to its provider. Umbra hides secrets it recognizes, but it can't catch them all. The AI can recommend commands; it runs them only if you switch this terminal to Run.", yes: "Share") { session.share() }
    }
}

public enum Fuzzy {
    /// Higher is better; nil when the letters aren't all there in order.
    static func score(_ text: String, _ query: String) -> Int? {
        let text = Array(text.lowercased()), query = Array(query.lowercased().filter { $0 != " " })
        var at = 0, score = 0, last = -2
        for letter in query {
            guard let found = text[at...].firstIndex(of: letter) else { return nil }
            let startsWord = found == 0 || !(text[found - 1].isLetter || text[found - 1].isNumber)
            score += found == last + 1 ? 8 : startsWord ? 6 : 1
            score -= min(3, found - at)
            last = found
            at = found + 1
        }
        return score * 10 - text.count / 4
    }

    static func sort<T>(_ all: [T], _ query: String, by name: (T) -> String) -> [T] {
        guard !query.isEmpty else { return all }
        return all.enumerated().compactMap { index, one in score(name(one), query).map { (one, $0, index) } }.sorted { ($1.1, $0.2) < ($0.1, $1.2) }.map(\.0)
    }
}
