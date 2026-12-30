import Foundation

/// A command you ran, where, and how it went.
public struct PastCommand: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var command: String
    /// The other computer's address, or empty for this one, and its name then.
    var device = ""
    var name = ""
    var folder: String?
    var ran = Date()
    var code: Int32?
    /// Part of it looked like a secret, so it can't be run as it's kept.
    public var isPartial = false

    public var place: String { device.isEmpty ? "This Computer" : name }
    /// “mini, ~/projects, 5 min ago, failed (code 1)”
    public var words: String { ([place, folder.map(Path.short)].compactMap(\.self) + [Self.ago(ran)] + (code.map { $0 == 0 ? [] : ["failed (code \($0))"] } ?? [])).joined(separator: ", ") }
    public var hasFailed: Bool { code.map { $0 != 0 } ?? false }

    static func ago(_ date: Date, _ now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if minutes < 24 * 60 { return "\(minutes / 60) h ago" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

extension Path {
    /// With ~ for your own folder on this computer.
    static func short(_ path: String) -> String { path == Folder.home ? "~" : path.hasPrefix(Folder.home + "/") ? "~" + path.dropFirst(Folder.home.count) : path }
}

/// The commands you've run, if you want them kept. They're in a file only you can read, and nothing else of Umbra's gets them: no AI, app, report or backup.
@MainActor public final class CommandHistory {
    /// The latest last.
    public private(set) var all: [PastCommand]
    static let most = 2000
    private let store = Store<[PastCommand]>(name: "history")
    private var isWaiting = false
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        all = store.load() ?? []
    }

    /// nil for one that isn't kept: with a space before it, as shells do, or that can't be shown on one line.
    static func entry(_ text: String, _ session: Session) -> PastCommand? {
        guard text.first != " ", let command = try? Safety.checkCommand(text), !command.contains(".config/umbra/shell.sh") else { return nil }
        let safe = Safety.hideInCommand(command)
        // Where the prompt was: by now, a “cd” may have run.
        var one = PastCommand(command: safe, folder: session.said.folder ?? session.whereabouts.folder, isPartial: safe != command)
        if case .ssh(let target, let name, _) = session.place { (one.device, one.name) = (target.label, name) }
        return one
    }

    /// The same command in the same place is kept once.
    func add(_ one: PastCommand) {
        all.removeAll { $0.command == one.command && $0.device == one.device && $0.folder == one.folder }
        all.append(one)
        if all.count > Self.most { all.removeFirst(all.count - Self.most) }
        saveSoon()
    }

    func finish(_ id: String, code: Int32?) {
        guard let index = all.lastIndex(where: { $0.id == id }) else { return }
        all[index].code = code
        saveSoon()
    }

    public func remove(_ one: PastCommand) { all.removeAll { $0.id == one.id }; save(); changed() }
    func clear() { all = []; isWaiting = false; store.remove(); changed() }

    private func saveSoon() {
        changed()
        guard !isWaiting else { return }
        isWaiting = true
        Main.after(5) { [weak self] in if self?.isWaiting == true { self?.save() } }
    }
    func save() {
        isWaiting = false
        do { if all.isEmpty { store.remove() } else { try store.save(all) } } catch { Log.add("The command history couldn't be saved", error) }
    }
    /// At the end, if there's something new.
    func finishSaving() { if isWaiting { save() } }

    // MARK: Finding

    public struct Choice: Equatable, Identifiable, Sendable { public let id: String, name: String }
    /// Where they ran, the latest first.
    public var devices: [Choice] { unique(all.reversed().map { Choice(id: $0.device, name: $0.place) }) }
    public func folders(on device: String?) -> [Choice] { Array(unique(all.reversed().filter { device == nil || $0.device == device }.compactMap { $0.folder.map { Choice(id: $0, name: Path.short($0)) } }).prefix(30)) }
    private func unique(_ some: [Choice]) -> [Choice] { var seen: Set<String> = []; return some.filter { seen.insert($0.id).inserted } }

    /// Those with every word in them, the latest first.
    public func find(_ query: String, device: String? = nil, folder: String? = nil, most: Int = 200) -> [PastCommand] {
        let words = query.lowercased().split(separator: " ")
        return Array(all.reversed().lazy.filter { one in
            (device == nil || one.device == device) && (folder == nil || one.folder == folder) && { let text = one.command.lowercased(); return words.allSatisfy { text.contains($0) } }()
        }.prefix(most))
    }
}

extension Workspace {
    func log(_ command: ShellCommand, in session: Session) {
        guard settings.keepsHistory, session.program == nil else { return }
        if command.ended != nil {
            if let id = session.kept { history.finish(id, code: command.code); session.kept = nil }
            return
        }
        session.kept = nil
        guard let text = command.text, !session.isAIsCommand, let one = CommandHistory.entry(text, session) else { return }
        session.kept = one.id
        history.add(one)
    }

    public static let historyWords = "If you turn this on, Umbra saves each command you run, with its folder and device, in a file only you can read. It hides the secrets it recognizes, but can't catch them all. A command with a space before it isn't kept. No AI or other app gets the list."

    /// Why this terminal's commands don't show up, if they don't.
    public var historyHint: String? {
        guard settings.keepsHistory, let session, session.isRunning, !session.saysCommands else { return nil }
        if session.canSetUp { return "Commands in “\(session.title)” aren't kept yet. Choose Set Up Command Marks for it, then open a new terminal there." }
        return settings.marksCommands ? "Commands in “\(session.title)” aren't kept. It needs zsh, or bash 4.4 or later." : "Only terminals that mark their commands are kept. Turn that on in Settings, under Terminals, then open a new tab."
    }

    /// Where “Run” goes: the terminal in front.
    public var runsIn: String? { session.map { one in "“\(one.title)”" + (one.whereabouts.folder.map { ", in \(Path.short($0))" } ?? "") } }

    /// In the terminal in front. Asks first when that isn't where it ran, or it could do harm.
    public func run(_ one: PastCommand) {
        guard !one.isPartial else { return }
        guard let session else { window?.tell("There's no terminal in front", "Go to a terminal first, then press Run."); return }
        var device = ""
        if case .ssh(let target, _, _) = session.place { device = target.label }
        let run: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            do {
                if session.isInCommand { throw Session.RunProblem.busy }
                try session.type(one.command)
                window?.comeForward()
            } catch { window?.tell("Umbra couldn't run that", error.localizedDescription) }
        }
        var why: [String] = []
        if device != one.device { why.append("It ran on \(one.device.isEmpty ? "this computer" : "“\(one.name)”"), and the terminal in front is on \(device.isEmpty ? "this computer" : "“\(session.title)”").") }
        if let risk = Safety.risk(one.command) { why.append("Careful: \(risk.prefix(1).lowercased() + risk.dropFirst()).") }
        guard !why.isEmpty else { return run() }
        window?.confirm("Run this in “\(session.title)”?", one.command + "\n\n" + why.joined(separator: " "), yes: "Run", then: run)
    }

    public func clearHistory() {
        window?.confirm("Clear the command history?", "Umbra forgets every command it has kept. Your shell's own history stays.", yes: "Clear") { [weak self] in self?.history.clear() }
    }
}
