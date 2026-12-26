import Foundation
import SwiftTerm

/// A terminal with no window, for reading what a session shows as plain text.
@MainActor final class Screen {
    private final class Silent: TerminalDelegate {
        // The window's own terminal answers a program's questions; this one must not answer twice.
        func send(source: Terminal, data: ArraySlice<UInt8>) {}
    }

    private let silent = Silent()
    private let terminal: Terminal

    init(columns: Int, rows: Int, scrollback: Int = 5000) {
        terminal = Terminal(delegate: silent, options: TerminalOptions(cols: max(2, columns), rows: max(1, rows), scrollback: scrollback))
    }

    func feed(_ data: Data) { terminal.feed(buffer: [UInt8](data)[...]) }
    func resize(columns: Int, rows: Int) { terminal.resize(cols: max(2, columns), rows: max(1, rows)) }

    struct Reading: Equatable {
        var text: String
        /// Where to read on from. The last line is read again, since it may have grown.
        var next: Int
        var isFullScreen: Bool
        /// Lines left out at the start to fit.
        var skipped: Int
    }

    /// Everything from a line on, or the whole history. A full-screen program's screen is always given whole.
    /// Secrets are hidden here with wrapped lines joined and the lines before in view: in only a part, the end of one wouldn't be recognized.
    func read(from start: Int? = nil, most: Int = 12000, hidesSecrets: Bool = true) -> Reading {
        let first = terminal.buffer.totalLinesTrimmed
        let isFullScreen = terminal.isCurrentBufferAlternate
        var lines: [String] = [], rows: [Int] = [], row = first
        while let line = terminal.getScrollInvariantLine(row: row) {
            let text = line.translateToString(trimRight: false).replacingOccurrences(of: "\0", with: " ")
            if line.isWrapped, !lines.isEmpty { lines[lines.count - 1] += text } else { lines.append(text); rows.append(row) }
            row += 1
        }
        lines = lines.map { line in line.lastIndex { $0 != " " }.map { String(line[...$0]) } ?? "" }
        while lines.last?.isEmpty == true { lines.removeLast() }
        let end = rows.isEmpty ? first : rows[max(0, lines.count - 1)]
        // Past the end after a clear: what's there now is new.
        var from = isFullScreen ? first : max(first, start ?? first)
        if from > end { from = first }
        let begin = rows.lastIndex { $0 <= from } ?? 0
        // Longer than a private key, so its start is seen.
        var look = lines.count, seen = 0
        while look > begin, seen <= most { look -= 1; seen += lines[look].count + 1 }
        look = max(0, look - 120)
        if hidesSecrets { lines.replaceSubrange(look..., with: Safety.hideSecrets(lines[look...].joined(separator: "\n")).components(separatedBy: "\n")) }
        var kept = Array(lines.dropFirst(begin))
        let missed = max(0, first - (start ?? first))
        let whole = kept.count
        var size = kept.reduce(0) { $0 + $1.count + 1 }
        var dropped = 0
        while size > most, dropped < kept.count - 1 { size -= kept[dropped].count + 1; dropped += 1 }
        kept.removeFirst(dropped)
        if let only = kept.first, kept.count == 1, only.count > most { kept[0] = String(only.suffix(most)) }
        return Reading(text: kept.joined(separator: "\n"), next: end, isFullScreen: isFullScreen, skipped: missed + whole - kept.count)
    }
}
