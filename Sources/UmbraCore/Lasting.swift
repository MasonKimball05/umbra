import Foundation

/// Terminals on another computer that outlive the connection. tmux keeps the shell there. Its control mode hands over what programs print
/// as it is, so scrolling, copying, marks and alerts are Umbra's own, as in any other terminal.
enum Lasting {
    /// A server of its own, with none of your tmux settings, so neither gets in the other's way.
    private static let tmux = "tmux -u -L umbra -f /dev/null"
    static let missing = "tmux isn't installed here, so this terminal won't outlast the connection."

    static func newName() -> String { "umbra-" + UUID().uuidString.lowercased().prefix(13) }
    static func isName(_ text: String) -> Bool { text.range(of: "^umbra-[a-z0-9-]{1,40}$", options: .regularExpression) != nil }

    /// What to run on the other computer: tmux when it's there and new enough, or else an ordinary shell.
    static func command(_ name: String) -> String {
        // Programs shouldn't know about tmux: Umbra is what they talk to.
        let shell = #"exec env -u TMUX -u TMUX_PANE TERM_PROGRAM=Umbra COLORTERM=truecolor \"\$SHELL\" -l"#
        return "exec sh -c " + quoted("""
        PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"; case "$(tmux -V 2>/dev/null)" in "tmux "[4-9]*|"tmux 3."[2-9]*|"tmux 3."1[0-9]*) \
        exec \(tmux) -CC start-server \\; set -g history-limit 10000 \\; set -g default-terminal xterm-256color \\; set -g status off \\; new-session -A -D -s \(name) "\(shell)";; esac; \
        printf '\\033[2m%s\\033[0m\\r\\n' "\(missing)"; exec "$SHELL" -l
        """)
    }
    static func ending(_ name: String) -> String { "exec sh -c " + quoted("PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\"; \(tmux) kill-session -t =\(name)") }
    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    // MARK: Asking

    static func size(_ columns: Int, _ rows: Int) -> Data { Data("refresh-client -C \(columns)x\(rows)\n".utf8) }

    static func keys(_ data: Data) -> Data {
        var all = Data(), rest = data[...]
        while !rest.isEmpty {
            all += Data(("send-keys -H " + rest.prefix(500).map { String(format: "%02x", $0) }.joined(separator: " ") + "\n").utf8)
            rest = rest.dropFirst(500)
        }
        return all
    }

    /// tmux answers programs that ask for the colors, so it has to know them.
    static func colors(text: String, background: String, pane: String) -> Data {
        func color(_ hex: String) -> String { let h = Array(hex.drop { $0 == "#" }); return h.count == 6 ? "rgb:\(String(h[0...1]))/\(String(h[2...3]))/\(String(h[4...5]))" : "" }
        return Data([(10, text), (11, background)].map { "refresh-client -r \"\(pane):\\033]\($0.0);\(color($0.1))\\033\\\\\"\n" }.joined().utf8)
    }

    /// One line, so nothing is printed between its answers: how things are, the lines gone by, the screen behind a full-screen program, and the screen.
    static let ask = Data((#"display-message -p "umbra-state #{history_size} #{cursor_x} #{cursor_y} #{alternate_on} #{==:#{pane_current_command},#{b:default-shell}} #{cursor_flag} #{keypad_cursor_flag} #{keypad_flag} #{mouse_standard_flag} #{mouse_button_flag} #{mouse_any_flag} #{mouse_sgr_flag} #{session_created} #{pane_id}""#
        + " ; capture-pane -peJ -S - -E -1 ; capture-pane -peqa ; capture-pane -pe\n").utf8)

    /// The terminal as it is over there.
    struct Picture {
        var history: [Data] = [], behind: [Data] = [], screen: [Data] = []
        private let numbers: [Int]
        let pane: String
        var isAtPrompt: Bool { numbers[4] == 1 }
        var isFullScreen: Bool { numbers[3] == 1 }
        var made: Int { numbers[12] }

        init?(_ answers: [[Data]]) {
            guard answers.count == 4, let words = answers[0].first.map({ String(decoding: $0, as: UTF8.self).split(separator: " ") }), words.count == 15, words[14].hasPrefix("%") else { return nil }
            numbers = words[1...13].map { Int($0) ?? 0 }
            pane = String(words[14])
            // With none, tmux gives the first line of the screen instead.
            history = numbers[0] > 0 ? answers[1] : []
            (behind, screen) = (answers[2], answers[3])
        }

        /// What draws it in a cleared terminal.
        func drawn(pastes: Bool) -> Data {
            func lines(_ all: [Data]) -> Data { Data(all.map { line in line[..<(line.lastIndex { $0 != 32 }.map { $0 + 1 } ?? line.startIndex)] }.joined(separator: [13, 10])) }
            var all = lines(history) + (history.isEmpty ? Data() : Data([13, 10])) + lines(isFullScreen ? behind : screen)
            func set(_ text: String) { all += Data(text.utf8) }
            set("\u{1b}[0m")
            if isFullScreen {
                set("\u{1b}[?1049h\u{1b}[H")
                all += lines(screen)
                set("\u{1b}[0m")
            }
            for (index, on) in [(6, "\u{1b}[?1h"), (7, "\u{1b}="), (8, "\u{1b}[?1000h"), (9, "\u{1b}[?1002h"), (10, "\u{1b}[?1003h"), (11, "\u{1b}[?1006h")] where numbers[index] == 1 { set(on) }
            if numbers[5] == 0 { set("\u{1b}[?25l") }
            if pastes { set("\u{1b}[?2004h") }
            set("\u{1b}[\(numbers[2] + 1);\(numbers[1] + 1)H")
            return all
        }
    }
}

/// Reads tmux's control mode. Before and after it, everything is ordinary output, such as ssh asking for a password.
struct TmuxReader {
    enum Event: Equatable { case plain(Data), began, output(Data), answer([Data]), ended(String) }
    private static let start = Data("\u{1b}P1000p".utf8)
    private var rest = Data(), isInside = false, answer: [Data]?, number = Data()

    mutating func read(_ data: Data) -> [Event] {
        var events: [Event] = []
        rest += data
        if !isInside {
            guard let found = rest.range(of: Self.start) else {
                // It may be cut in two.
                let kept = (1..<Self.start.count).reversed().first { rest.suffix($0) == Self.start.prefix($0) } ?? 0
                if rest.count > kept { events.append(.plain(Data(rest.dropLast(kept)))) }
                rest = Data(rest.suffix(kept))
                return events
            }
            if found.lowerBound > rest.startIndex { events.append(.plain(Data(rest[..<found.lowerBound]))) }
            rest = Data(rest[found.upperBound...])
            isInside = true
            events.append(.began)
        }
        var from = rest.startIndex
        while isInside, let end = rest[from...].firstIndex(of: 10) {
            var line = rest[from..<end]
            while line.last == 13 { line = line.dropLast() }
            from = end + 1
            if let event = heed(Data(line)) { events.append(event) }
        }
        rest = Data(rest[from...])
        if !isInside, !rest.isEmpty {
            let after = rest.starts(with: [27, 92]) ? Data(rest.dropFirst(2)) : rest
            rest = Data()
            if !after.isEmpty { events.append(.plain(after)) }
        }
        return events
    }

    private mutating func heed(_ line: Data) -> Event? {
        let words = line.split(separator: 32, maxSplits: 3, omittingEmptySubsequences: false)
        func isWord(_ text: String) -> Bool { words[0] == Data(text.utf8) }
        if let lines = answer {
            guard words.count >= 3, isWord("%end") || isWord("%error"), words[2] == number else { answer!.append(line); return nil }
            answer = nil
            return .answer(lines)
        }
        guard let first = words.first, first.first == UInt8(ascii: "%") else { return nil }
        if isWord("%begin"), words.count >= 3 { (answer, number) = ([], Data(words[2])) }
        if isWord("%output"), words.count >= 3 { return .output(Self.plain(line.dropFirst(first.count + words[1].count + 2))) }
        if isWord("%exit") { isInside = false; return .ended(String(decoding: line.dropFirst(6), as: UTF8.self)) }
        return nil
    }

    /// tmux writes control characters and backslashes as \ and three digits.
    private static func plain(_ data: Data) -> Data {
        var all = Data(capacity: data.count), at = data.startIndex
        while at < data.endIndex {
            if data[at] == 92, at + 3 < data.endIndex, data[at + 1...at + 3].allSatisfy({ 48...55 ~= $0 }) {
                all.append(data[at + 1...at + 3].reduce(0) { $0 &* 8 &+ ($1 - 48) })
                at += 4
            } else { all.append(data[at]); at += 1 }
        }
        return all
    }
}

/// Takes out the questions that tmux has already answered, or programs would get two answers.
struct AnsweredQuestions {
    private static let all: [Data] = ["[c", "[0c", "[>c", "[>0c", "[>q", "[>0q", "[5n", "[6n", "[?996n", "[14t", "[18t",
        "]10;?\u{7}", "]10;?\u{1b}\\", "]11;?\u{7}", "]11;?\u{1b}\\"].map { (question: String) in Data("\u{1b}\(question)".utf8) }
    private var held = Data()

    mutating func without(_ data: Data) -> Data {
        guard !held.isEmpty || data.contains(27) else { return data }
        let data = held + data
        held = Data()
        var kept = Data(capacity: data.count), at = data.startIndex
        while let escape = data[at...].firstIndex(of: 27) {
            kept += data[at..<escape]
            let rest = data[escape...]
            if let question = Self.all.first(where: { rest.starts(with: $0) }) { at = escape + question.count; continue }
            if rest.count < 9, Self.all.contains(where: { $0.starts(with: rest) }) { held = Data(rest); return kept }
            kept.append(27)
            at = escape + 1
        }
        return kept + data[at...]
    }
}
