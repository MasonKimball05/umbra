import Foundation

/// What's in a text file, as the editor has it, and back again without changing anything you didn't.
struct TextFile: Equatable, Sendable {
    static let most: UInt64 = 2_000_000
    var text: String
    private var startsWithMark = false, isWindows = false
    private static let mark = Data([0xEF, 0xBB, 0xBF])

    init(_ data: Data, name: String) throws {
        startsWithMark = data.starts(with: Self.mark)
        let body = startsWithMark ? data.dropFirst(3) : data
        guard !body.contains(0), let text = String(validating: body, as: UTF8.self) else { throw Problem("\(name) isn't a text file, so Umbra can't show it.") }
        // Only when every line ends that way. Otherwise what's there stays as it is.
        var returns = 0, lines = 0, pairs = 0, before: UInt8 = 0
        for byte in body { if byte == 13 { returns += 1 }; if byte == 10 { lines += 1; if before == 13 { pairs += 1 } }; before = byte }
        isWindows = pairs > 0 && pairs == lines && pairs == returns
        self.text = isWindows ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
    }

    func data(_ text: String) -> Data {
        let text = isWindows ? text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n") : text
        return (startsWithMark ? Self.mark : Data()) + Data(text.utf8)
    }
}

extension FileSystem {
    /// The whole of a file that isn't too big.
    func contents(_ path: String) throws -> Data {
        let name = Path.name(path)
        guard let entry = try entry(path) else { throw Problem("\(name) isn't there any more.") }
        guard entry.kind == .file else { throw Problem("\(name) isn't a file.") }
        let reader = try reader(path)
        defer { reader.close() }
        var all = Data()
        while let part = try reader.next() {
            all += part
            // Some files, such as those in /proc, are longer than they say.
            guard all.count <= TextFile.most else { throw Problem("\(name) is too big to open here. Umbra opens text files up to 2 MB.") }
        }
        return all
    }

    /// Puts new text in a file that's there. It's whole at every moment where that's possible, and its owner, permissions and links stay.
    func replace(_ path: String, with data: Data) throws {
        let path = try real(path), name = Path.name(path)
        guard let old = try entry(path), old.kind == .file else { throw Problem("\(name) isn't a file any more.") }
        let permissions = old.permissions ?? 0o644
        guard permissions & 0o222 != 0 else { throw Problem("\(name) is read-only.") }
        func check(_ path: String) throws { guard try entry(path)?.size == UInt64(data.count) else { throw Problem("\(name) wasn't saved whole. Save it again.") } }

        // Beside it under another name, then in its place.
        let part = Path.join(Path.parent(path), ".\(UUID().uuidString.prefix(8)).umbra-part")
        if old.links == 1, let writer = try? writer(part, permissions: 0o600) {
            defer { try? remove(part) }
            do { try writer.write(data) } catch { try? writer.close(); throw error }
            try writer.close()
            try check(part)
            // A new file is yours, which the old one may not have been.
            if let new = try entry(part), new.owner == old.owner {
                keepExtras(of: path, on: part)
                try setPermissions(part, permissions)
                return try rename(part, path, replacing: true)
            }
        }
        let writer = try overwriter(path)
        do { try writer.write(data) } catch { try? writer.close(); throw error }
        try writer.close()
        try check(path)
    }

    /// The Mac's tags and lists of who may use a file.
    private func keepExtras(of path: String, on new: String) {
        #if os(macOS)
        if self is LocalFiles { copyfile(path, new, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) }
        #endif
    }
}

/// A text file open in a tab, from this computer or another. Each read and save has its own connection, so none waits open.
@MainActor public final class TextDocument: Identifiable {
    public let place: FilePlace, path: String
    public var name: String { Path.name(path) }
    /// What was read. The window's own text is newer once you've typed.
    public private(set) var text = ""
    /// Goes up when the window should show `text` again.
    public private(set) var reading = 0
    public private(set) var isLoading = false, isSaving = false, isEdited = false
    public private(set) var problem: String?
    /// Whether there's something to edit.
    public var isOpen: Bool { file != nil }
    /// The window's text now.
    public var current: (() -> String)?
    private var file: TextFile?, kept = Data(), edits = 0
    private let changed: () -> Void
    private weak var workspace: Workspace?

    init(_ place: FilePlace, _ path: String, _ workspace: Workspace) {
        (self.place, self.path, self.workspace) = (place, path, workspace)
        changed = { [weak workspace] in workspace?.changed() }
    }

    /// From the file, over anything typed here.
    public func load() {
        guard !isLoading, !isSaving else { return }
        (isLoading, problem) = (true, nil)
        changed()
        let (place, path, name) = (place, path, name)
        Main.background { () throws -> (TextFile, Data) in
            let files = try place.files()
            defer { (files as? RemoteFiles)?.stop() }
            let data = try files.contents(path)
            return (try TextFile(data, name: name), data)
        } then: { [weak self] result in
            guard let self else { return }
            isLoading = false
            switch result {
            case .success(let (file, data)):
                (self.file, kept, text, isEdited) = (file, data, file.text, false)
                reading += 1
            case .failure(let error): problem = error.localizedDescription
            }
            changed()
        }
    }

    /// Asks first if you'd lose something.
    public func reload() {
        guard isEdited else { return load() }
        workspace?.window?.confirm("Read “\(name)” again?", "What you've changed since you last saved is lost.", yes: "Read Again") { [weak self] in self?.load() }
    }

    /// The window calls it at each change you make.
    public func edited() {
        edits += 1
        guard !isEdited, isOpen else { return }
        isEdited = true
        changed()
    }

    private enum Outcome: Sendable { case saved, differs }

    public func save(then: @escaping @MainActor () -> Void = {}) { save(over: false, then) }

    private func save(over: Bool, _ then: @escaping @MainActor () -> Void) {
        guard let file, !isSaving, !isLoading else { return }
        guard isEdited || over else { return then() }
        let data = file.data(current?() ?? text), before = kept, asOf = edits, (place, path) = (place, path)
        guard data.count <= TextFile.most else { problem = "That's too long to save here. Umbra saves text files up to 2 MB."; return changed() }
        (isSaving, problem) = (true, nil)
        changed()
        Main.background { () throws -> Outcome in
            let files = try place.files()
            defer { (files as? RemoteFiles)?.stop() }
            if !over {
                guard try files.entry(path) != nil else { throw Problem("\(Path.name(path)) isn't there any more. Copy your text before you close this.") }
                if try files.contents(path) != before { return .differs }
            }
            try files.replace(path, with: data)
            return .saved
        } then: { [weak self] result in
            guard let self else { return }
            isSaving = false
            switch result {
            case .success(.saved):
                kept = data
                // You may have typed on meanwhile.
                isEdited = edits != asOf
                changed()
                if !isEdited { then() }
            case .success(.differs):
                changed()
                workspace?.window?.choose("“\(name)” has changed since you opened it", "Something else wrote to it. Saving yours replaces that.", ["Replace It", "Cancel"]) { [weak self] in if $0 == 0 { self?.save(over: true, then) } }
            case .failure(let error):
                problem = "It isn't saved. \(error.localizedDescription)"
                changed()
            }
        }
    }
}
