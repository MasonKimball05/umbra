import Foundation

/// Copying files and folders between two devices, through this one. Off the window's thread.
public final class Transfer: @unchecked Sendable {
    public enum Clash: Sendable { case replace, keepBoth, skip }
    public struct Progress: Sendable, Equatable {
        public var file = ""
        public var done: UInt64 = 0
        public var total: UInt64 = 0
        public var files = 0
        /// Links to folders and special files, which aren't copied.
        public var skipped: [String] = []
        public var share: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
    }
    struct Stopped: Error {}

    private struct Step { var from: String; var to: String; var entry: Entry }

    private let from: FileSystem, to: FileSystem
    private let lock = NSLock()
    private var isStopped = false
    private var progress = Progress()
    private var told = Date.distantPast
    private let report: @Sendable (Progress) -> Void

    init(from: FileSystem, to: FileSystem, report: @escaping @Sendable (Progress) -> Void = { _ in }) {
        self.from = from
        self.to = to
        self.report = report
    }

    public func stop() { lock.withLock { isStopped = true } }
    private func check() throws { if lock.withLock({ isStopped }) { throw Stopped() } }

    func copy(_ names: [String], in source: String, into folder: String, clash: Clash) throws -> Progress {
        guard from.place != to.place || source != folder || clash == .keepBoth else { throw Problem("That's the same folder.") }
        var folders: [String] = [], files: [Step] = []
        for name in names {
            let path = Path.join(source, name)
            guard Entry.isSafe(name), let entry = try from.entry(path) else { throw Problem("\(name) isn't there any more.") }
            if from.place == to.place, entry.kind == .folder, (folder + "/").hasPrefix(path + "/") { throw Problem("\(name) can't be copied into itself.") }
            var target = Path.join(folder, name)
            if let there = try to.entry(target) {
                switch clash {
                case .skip: continue
                case .keepBoth: target = try free(target)
                case .replace:
                    guard (there.kind == .folder) == (entry.kind == .folder) else { throw Problem("\(name) is a file in one place and a folder in the other.") }
                }
            }
            try plan(path, target, entry, isTop: true, &folders, &files)
        }
        progress.total = files.reduce(0) { $0 + $1.entry.size }
        report(progress)
        for folder in folders {
            try check()
            if let there = try to.entry(folder) { guard there.kind == .folder else { throw Problem("\(Path.name(folder)) is a file in one place and a folder in the other.") } } else { try to.makeFolder(folder) }
        }
        for step in files { try copy(step) }
        progress.file = ""
        report(progress)
        return progress
    }

    private func plan(_ path: String, _ target: String, _ entry: Entry, isTop: Bool, _ folders: inout [String], _ files: inout [Step]) throws {
        try check()
        switch entry.kind {
        case .file: files.append(Step(from: path, to: target, entry: entry))
        case .folder:
            folders.append(target)
            for inside in try from.list(path) {
                let (from, to) = (Path.join(path, inside.name), Path.join(target, inside.name))
                if inside.kind == .link {
                    // A link to a file is copied as that file. One to a folder could go round for ever.
                    if let real = try? self.from.entry(from), real.kind == .file { try plan(from, to, real, isTop: false, &folders, &files) } else { progress.skipped.append(from) }
                } else { try plan(from, to, inside, isTop: false, &folders, &files) }
            }
        default: progress.skipped.append(path)
        }
    }

    /// "photo 2.jpg", as Finder does.
    private func free(_ path: String) throws -> String {
        let name = Path.name(path) as NSString
        let (stem, ending) = name.pathExtension.isEmpty || name.hasPrefix(".") ? (name as String, "") : (name.deletingPathExtension, "." + name.pathExtension)
        for number in 2..<1000 {
            let next = Path.join(Path.parent(path), "\(stem) \(number)\(ending)")
            if try to.entry(next) == nil { return next }
        }
        throw Problem("There are too many copies of \(name).")
    }

    /// Under another name until it's whole, so a broken copy never looks like the file.
    private func copy(_ step: Step) throws {
        try check()
        progress.file = Path.name(step.to)
        let part = Path.join(Path.parent(step.to), ".\(UUID().uuidString.prefix(8)).umbra-part")
        let reader = try from.reader(step.from)
        var isOpen = true
        defer { if isOpen { reader.close() } }
        let writer = try to.writer(part, permissions: step.entry.permissions)
        do {
            var count: UInt64 = 0
            do {
                while let data = try reader.next() {
                    try check()
                    try writer.write(data)
                    count += UInt64(data.count)
                    progress.done += UInt64(data.count)
                    if Date().timeIntervalSince(told) > 0.1 { told = Date(); report(progress) }
                }
            } catch { try? writer.close(); throw error }
            reader.close()
            isOpen = false
            try writer.close()
            guard try to.entry(part)?.size == count else { throw Problem("\(progress.file) didn't arrive whole.") }
            if let there = try to.entry(step.to), there.kind == .folder { throw Problem("\(progress.file) is a file in one place and a folder in the other.") }
            try to.rename(part, step.to, replacing: true)
            progress.files += 1
        } catch {
            try? to.remove(part)
            throw error
        }
    }
}
