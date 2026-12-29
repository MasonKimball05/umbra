import Foundation

public enum FilePlace: Equatable, Sendable {
    case here
    case device(SSHTarget, name: String)
    /// Only takes files, through Tailscale: a phone has no SSH.
    case phone(Device)

    public var name: String { switch self { case .here: "This Computer"; case .device(_, let name): name; case .phone(let device): device.name } }
}

extension FilePlace {
    /// Its files, over a connection of its own. Off the window's thread.
    func files() throws -> FileSystem { if case .device(let target, _) = self { try RemoteFiles(target) } else { LocalFiles() } }
}

/// Two places side by side, to copy between.
@MainActor public final class FileBrowser {
    @MainActor public final class Pane {
        public private(set) var place: FilePlace?
        public private(set) var path = ""
        public private(set) var entries: [Entry] = []
        public private(set) var isLoading = false
        public private(set) var problem: String?
        public var selection: Set<String> = []
        public var showsHidden = false { didSet { selection = []; changed() } }
        fileprivate var files: FileSystem?
        fileprivate let changed: () -> Void
        fileprivate let edit: (FilePlace, String) -> Void
        private var visit = 0

        init(changed: @escaping () -> Void, edit: @escaping (FilePlace, String) -> Void) { self.changed = changed; self.edit = edit }

        /// Folders first, then by name.
        public var visible: [Entry] {
            entries.filter { showsHidden || !$0.isHidden }.sorted { ($0.kind == .folder ? 0 : 1, $0.name.lowercased()) < ($1.kind == .folder ? 0 : 1, $1.name.lowercased()) }
        }

        public func go(to new: FilePlace) {
            close()
            place = new
            path = ""
            entries = []
            selection = []
            load("")
        }

        public func open(_ folder: String) { load(folder) }
        /// A folder opens here, and a file in a tab of its own.
        public func open(_ entry: Entry) {
            guard let place else { return }
            let path = Path.join(path, entry.name)
            switch entry.kind {
            case .folder: load(path)
            case .file: edit(place, path)
            case .link:
                guard let files else { return }
                Main.background { try files.entry(path)?.kind } then: { [weak self] found in
                    if case .success(.file) = found { self?.edit(place, path) } else { self?.load(path) }
                }
            case .other: problem = "\(entry.name) isn't a file that can be opened."; changed()
            }
        }
        public func up() { if path != "/" && !path.isEmpty { load(Path.parent(path)) } }
        public func reload() { load(path) }

        private func load(_ folder: String) {
            visit += 1
            let (mine, place, old, was) = (visit, place, files, path)
            problem = nil
            if case .phone = place { isLoading = false; return changed() }
            guard let place else { return }
            isLoading = true
            changed()
            Main.background { () throws -> (FileSystem, String, [Entry]) in
                let files: FileSystem
                if let old, (old as? RemoteFiles)?.isOpen != false { files = old } else {
                    files = try place.files()
                }
                let path = folder.isEmpty ? try files.home() : folder
                return (files, path, try files.list(path))
            } then: { [weak self] result in
                guard let self, mine == visit else {
                    if case .success(let (files, _, _)) = result, files !== self?.files { (files as? RemoteFiles)?.stop() }
                    return
                }
                isLoading = false
                switch result {
                case .success(let (files, path, entries)):
                    self.files = files
                    self.path = path
                    self.entries = entries
                    selection = path == was ? selection.intersection(entries.map(\.name)) : []
                case .failure(let error): problem = error.localizedDescription
                }
                changed()
            }
        }

        fileprivate func doing(_ work: @escaping @Sendable (FileSystem) throws -> Void) {
            guard let files else { return }
            Main.background { try work(files) } then: { [weak self] result in
                if case .failure(let error) = result { self?.problem = error.localizedDescription; self?.changed() } else { self?.reload() }
            }
        }

        public func makeFolder(_ name: String) {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard Entry.isSafe(name) else { problem = "That can't be a folder's name."; return changed() }
            let path = Path.join(path, name)
            doing { try $0.makeFolder(path) }
        }

        public func rename(_ entry: Entry, to name: String) {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard name != entry.name else { return }
            guard Entry.isSafe(name) else { problem = "That can't be a name."; return changed() }
            let (from, to) = (Path.join(path, entry.name), Path.join(path, name))
            doing { try $0.rename(from, to, replacing: false) }
        }

        func close() { visit += 1; (files as? RemoteFiles)?.stop(); files = nil }
    }

    public let left: Pane
    public let right: Pane
    public private(set) var progress: Transfer.Progress?
    /// How the last copy went.
    public private(set) var result: String?
    private var transfer: Transfer?
    private let changed: () -> Void

    init(changed: @escaping () -> Void, edit: @escaping (FilePlace, String) -> Void = { _, _ in }) {
        self.changed = changed
        left = Pane(changed: changed, edit: edit)
        right = Pane(changed: changed, edit: edit)
    }

    public var isCopying: Bool { progress != nil }

    /// Names already in the other pane, to ask about before copying.
    public func clashes(from: Pane) -> [String] {
        let there = Set((from === left ? right : left).entries.map(\.name))
        return from.selection.filter(there.contains).sorted()
    }

    public func canCopy(from: Pane) -> Bool {
        let to = from === left ? right : left
        guard !isCopying, !from.selection.isEmpty, from.files != nil else { return false }
        if case .phone = to.place { return from.place == .here }
        return to.files != nil
    }

    public func copy(from: Pane, clash: Transfer.Clash = .replace) {
        let to = from === left ? right : left
        guard canCopy(from: from), let source = from.files else { return }
        let (names, folder) = (from.selection.sorted(), from.path)
        result = nil
        progress = Transfer.Progress()
        changed()
        if case .phone(let device) = to.place {
            Main.background { try Tailnet.send(names.map { Path.join(folder, $0) }, to: device) } then: { [weak self] outcome in
                self?.finish(outcome.map { "Sent to \(device.name)." }, to)
            }
            return
        }
        guard let target = to.files else { return }
        let transfer = Transfer(from: source, to: target) { [weak self] now in
            Main.run { if self?.progress != nil { self?.progress = now; self?.changed() } }
        }
        self.transfer = transfer
        let into = to.path
        Main.background { try transfer.copy(names, in: folder, into: into, clash: clash) } then: { [weak self] outcome in
            self?.finish(outcome.map { done in
                let files = done.files == 1 ? "1 file" : "\(done.files) files"
                return "Copied \(files)." + (done.skipped.isEmpty ? "" : " Skipped \(done.skipped.count) that can't be copied, such as links to folders.")
            }, to)
        }
    }

    private func finish(_ outcome: Result<String, Error>, _ pane: Pane) {
        progress = nil
        transfer = nil
        switch outcome {
        case .success(let words): result = words
        case .failure(is Transfer.Stopped): result = "Stopped. Files already copied are still there."
        case .failure(let error): result = "Copying stopped: \(error.localizedDescription)"
        }
        pane.reload()
        changed()
    }

    public func stopCopying() { transfer?.stop() }
    public func close() { stopCopying(); left.close(); right.close() }
}
