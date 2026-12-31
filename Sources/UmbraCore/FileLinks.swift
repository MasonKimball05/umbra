import Foundation

/// Places in files, as compilers and other programs print them:
///   src/app.py:12:5      File "/a/views.py", line 12      src/a.ts(12,5)      src/app.py
struct FileLink: Equatable {
    /// Where it is in the line, in letters.
    var range: Range<Int>
    var path: String, line: Int?, column: Int?

    private static let name = #"(?:\.{0,2}/|~/)?(?:[\w.@+-]+/)*[\w@+-][\w.@+-]*\.[A-Za-z]\w{0,7}"#
    // Not from the middle of a web address or a longer name.
    private static let patterns = [
        #"File "([^"]+)", line (\d+)"#,
        #"(?<![\w/:.@+-])("# + name + #")\((\d+),(\d+)\)"#,
        #"(?<![\w/:.@+-])("# + name + #"):(\d+)(?::(\d+))?"#,
        // Without a line only one with a folder, as every other word with a dot would be one.
        #"(?<![\w/:.@+-])((?:\.{0,2}/|~/)?(?:[\w.@+-]+/)+[\w@+-][\w.@+-]*\.[A-Za-z]\w{0,7})(?![\w/])"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func all(in text: String) -> [FileLink] {
        // Longer lines are data, not messages.
        guard text.utf8.count < 5000, text.contains(".") || text.contains("File \"") else { return [] }
        var found: [FileLink] = []
        for pattern in patterns {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                func part(_ index: Int) -> Substring? { index < match.numberOfRanges ? Range(match.range(at: index), in: text).map { text[$0] } : nil }
                guard let whole = Range(match.range, in: text), let path = part(1) else { continue }
                let start = text.distance(from: text.startIndex, to: whole.lowerBound), range = start..<start + text[whole].count
                guard !found.contains(where: { $0.range.overlaps(range) }) else { continue }
                found.append(FileLink(range: range, path: String(path), line: part(2).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }, column: part(3).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }))
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The file it means, if there is one.
    func spot(in folder: String) -> FileSpot? {
        guard var spot = FileSpot(path, in: folder) else { return nil }
        (spot.line, spot.column) = (line, column)
        return spot
    }
}

/// What a failed command says is wrong, and where. Perihelion shows it as a list.
struct FileErrors: Encodable, Equatable {
    struct Item: Encodable, Equatable, Hashable { var path: String, line: Int, col: Int?, message: String?, kind: String }
    var folder: String, items: [Item]
    static let most = 200

    init(_ text: String, in folder: String) {
        self.folder = folder
        items = []
        var seen: Set<Item> = [], known: [String: Bool] = [:]
        // Rust says what's wrong on the line before. Python says it after all the places.
        var before: (kind: String, message: String)?, waiting: [Item] = []
        func add(_ item: Item) { if items.count < Self.most, seen.insert(item).inserted { items.append(item) } }
        func flush(_ message: String?) {
            for (index, var item) in waiting.enumerated() { if index == waiting.count - 1, let message { item.message = message }; add(item) }
            waiting = []
        }
        for line in text.components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces), links = FileLink.all(in: line)
            if !waiting.isEmpty, !bare.isEmpty, line.first != " ", line.first != "\t", !bare.hasPrefix("File \"") { flush(Self.line(bare)) }
            guard let link = links.first(where: { $0.line != nil }), let at = link.line else {
                if let said = Self.said(bare) { before = said }
                continue
            }
            if known[link.path] == nil { known[link.path] = link.spot(in: folder) != nil }
            guard known[link.path] == true else { continue }
            let rest = String(line.dropFirst(link.range.upperBound)).trimmingCharacters(in: CharacterSet(charactersIn: " \t:,;-)]"))
            var item = Item(path: link.path, line: at, col: link.column, message: nil, kind: "error")
            if line.dropFirst(link.range.lowerBound).hasPrefix("File \"") {
                item.message = Self.line(rest)
                waiting.append(item)
                continue
            }
            if bare.hasPrefix("-->") {
                guard let now = before else { continue }
                (item.kind, item.message, before) = (now.kind, now.message, nil)
            } else if let said = Self.said(rest) {
                (item.kind, item.message) = said
            } else if rest.lowercased().hasPrefix("note:") { continue } else { item.message = Self.line(rest) }
            add(item)
        }
        flush(nil)
    }

    private static func line(_ text: String) -> String? { let words = Safety.line(text, most: 300); return words.isEmpty ? nil : words }

    /// “error[E0308]: mismatched types”
    private static func said(_ text: String) -> (kind: String, message: String)? {
        for (word, kind) in [("fatal error", "error"), ("error", "error"), ("warning", "warning")] where text.lowercased().hasPrefix(word) {
            let rest = text.dropFirst(word.count)
            guard let next = rest.first, ": [(".contains(next) else { return nil }
            let words = rest.trimmingCharacters(in: CharacterSet(charactersIn: ": "))
            return words.isEmpty ? nil : (kind, line(words) ?? "")
        }
        return nil
    }

    /// The longest link sent, as it stands after everything in it is written the way links need.
    static let longest = 60_000

    /// Fewer of them when all would be too long.
    func link(scheme: String) -> String {
        var now = self
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        while true {
            let link = UmbraLink.make(scheme, "errors", [("list", (try? encoder.encode(now)).map { String(decoding: $0, as: UTF8.self) } ?? "")])
            if link.utf8.count <= Self.longest || now.items.isEmpty { return link }
            now.items.removeLast(max(1, now.items.count / 10))
        }
    }
}
