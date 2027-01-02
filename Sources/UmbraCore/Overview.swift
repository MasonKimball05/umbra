import Foundation

/// One terminal in the list of them all.
public struct Glance: Identifiable, Equatable, Sendable {
    /// The most pressing last.
    public enum State: Int, Sendable { case ended, unopened, ready, working, finished, failed, waiting
        public var words: String { switch self { case .ended: "Ended"; case .unopened: "Not started"; case .ready: "Ready"; case .working: "Working"; case .finished: "Done"; case .failed: "Failed"; case .waiting: "Needs you" } }
        public var attention: Attention? { switch self { case .finished: .finished; case .failed: .failed; case .waiting: .waiting; default: nil } }
    }
    public let id: String
    public let title: String
    public let state: State
    /// What it's doing, or did last.
    public let doing: String
    /// “mini, ~/projects/umbra”
    public let place: String
    public let branch: String?
    public let isRemote: Bool, isShared: Bool, isInFront: Bool
}

/// A folder's Git branch, read from its files, so no program of the folder's choosing runs.
enum GitHead {
    static func branch(of folder: String) -> String? {
        var at = folder
        while at.hasPrefix("/"), at != "/" {
            let git = at + "/.git"
            var info = stat()
            if stat(git, &info) == 0 {
                var place = git
                // A worktree or submodule keeps it elsewhere.
                if info.st_mode & S_IFMT == S_IFREG {
                    guard let line = line(of: git), line.hasPrefix("gitdir: ") else { return nil }
                    let there = String(line.dropFirst(8))
                    place = there.hasPrefix("/") ? there : at + "/" + there
                }
                guard let head = line(of: place + "/HEAD"), !head.isEmpty else { return nil }
                return Safety.line(head.hasPrefix("ref: refs/heads/") ? String(head.dropFirst(16)) : String(head.prefix(7)), most: 100)
            }
            at = Path.parent(at)
        }
        return nil
    }

    /// Only of a small, ordinary file: another kind could keep us waiting.
    private static func line(of path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 5000, let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
    }
}

extension Session {
    /// Why it wants you, also once you've looked and gone without answering.
    var wants: Attention? { programStatus?.state == .blocked || state == .waitingForPassword ? .waiting : attention }

    var glance: (state: Glance.State, doing: String) {
        let text = command?.text.map { "“\(Safety.plain(Safety.hideInCommand($0), most: 200))”" }
        let app = programStatus.map { $0.app.isEmpty ? "A program" : $0.app }
        let last = command.flatMap { one in one.ended == nil ? nil : "\(text ?? "The last command") \(one.words)" }
        if isReconnecting { return (.ended, "Reconnecting") }
        if isUnopened { return (.unopened, "Starts when you open it") }
        if !isRunning { return (.ended, "Not running") }
        if programStatus?.state == .blocked { return (.waiting, "\(app!) needs you" + (programStatus!.message.isEmpty ? "" : ": \(Safety.line(programStatus!.message, most: 160))")) }
        if state == .waitingForPassword { return (.waiting, "It's asking for a password") }
        let doing = programStatus?.state == .working ? "\(app!) is working" : isInCommand ? "\(text ?? "A command") \(command!.words)" : last
        switch attention {
        case .waiting: return (.waiting, doing ?? "A program asked for you")
        case .failed: return (.failed, doing ?? "A command failed")
        case .finished: return (.finished, doing ?? "A command finished")
        case nil: break
        }
        if programStatus?.state == .working || isInCommand { return (.working, doing!) }
        if !hasMarks, state == .running { return (.working, "A program is running") }
        return (.ready, last ?? (isRemote ? "Connected" : "Nothing yet"))
    }
}

extension Workspace {
    /// Every open terminal, in the order of your tabs.
    public var glances: [Glance] {
        (tabs.flatMap { $0.split?.sessions ?? [] }.compactMap { sessions[$0] } + [dropDown].compactMap(\.self)).map { one in
            let (state, doing) = one.glance, whereabouts = one.whereabouts
            let device = if case .ssh(_, let name, _) = one.place { name } else { "This Computer" }
            return Glance(id: one.id, title: one === dropDown ? "Drop-Down Terminal" : one.title, state: state, doing: doing, place: ([device] + [whereabouts.folder.map(Path.short)].compactMap(\.self)).joined(separator: ", "),
                          branch: one.isRemote ? whereabouts.branch : whereabouts.folder.flatMap { branches[$0] ?? nil }, isRemote: one.isRemote, isShared: one.isShared, isInFront: one === session)
        }
    }

    /// “4 terminals, 1 needs you, 2 working”
    public static func words(_ all: [Glance]) -> String {
        func some(_ states: Glance.State...) -> Int { all.count { states.contains($0.state) } }
        var words = ["\(all.count) terminal\(all.count == 1 ? "" : "s")"]
        let waiting = some(.waiting), failed = some(.failed), done = some(.finished), working = some(.working)
        if waiting > 0 { words.append("\(waiting) need\(waiting == 1 ? "s" : "") you") }
        if failed > 0 { words.append("\(failed) failed") }
        if done > 0 { words.append("\(done) done") }
        if working > 0 { words.append("\(working) working") }
        return words.joined(separator: ", ")
    }

    /// Reads the branches away from the window, as a folder can be on a slow disk.
    public func readBranches() {
        guard window?.showsOverview == true, !isReadingBranches else { return }
        let folders = Set(sessions.values.compactMap { $0.isRemote ? nil : $0.folder })
        isReadingBranches = true
        Main.background { Dictionary(uniqueKeysWithValues: folders.map { ($0, GitHead.branch(of: $0)) }) } then: { [weak self] result in
            guard let self else { return }
            isReadingBranches = false
            if case .success(let found) = result, found != branches { branches = found; changed() }
        }
    }

    // MARK: The next one

    /// Terminals that want you, apart from what's in front: the most pressing first, then in the order of your tabs from here on.
    var wanting: [String] {
        let after = tabs.indices.map { tabs[(selected + 1 + $0) % tabs.count] }
        let all = after.filter { $0 !== tab }.flatMap { $0.split?.sessions ?? [] } + [dropDown?.id].compactMap { $0 }
        return all.enumerated().compactMap { index, id in sessions[id]?.wants.map { (id, $0.rawValue, index) } }.sorted { ($1.1, $0.2) < ($0.1, $1.2) }.map(\.0)
    }

    /// The words on its button, or nil when nothing wants you.
    public var nextCount: Int { wanting.count }
    public var nextButton: String? { let count = wanting.count; return count == 0 ? nil : "Next for You (\(count))" }
    public static let nextHelp = "Next One That Needs Me"

    public func goToNext() {
        guard let id = wanting.first else { window?.tell("Nothing needs you now", "When a terminal waits for you, or a long command finishes or fails in another tab, this goes to it."); return }
        go(to: id)
    }

    /// Shows it, from any window.
    public func go(to id: String) {
        if id.hasPrefix(DeviceHealth.mark) { window?.comeForward(); showHealth(); return }
        if dropDown?.id == id { window?.showDropDown(true); return }
        focus(id)
        window?.comeForward()
    }
}
