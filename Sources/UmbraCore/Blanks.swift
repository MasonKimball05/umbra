import Foundation

/// The parts of a snippet you fill in each time, such as {name}.
extension Snippet {
    public static let blankHint = "For a part that changes, put a name in braces, such as docker logs {name}. Umbra asks for it each time."

    /// In pieces: words to keep, and the names of blanks. Braces that mean something to a shell or a program, such as ${HOME}, {a,b} and {{.Names}}, aren't blanks.
    private static func pieces(_ command: String) -> [(text: String, isBlank: Bool)] {
        let all = Array(command)
        var found: [(String, Bool)] = [], plain = "", at = 0
        while at < all.count {
            if all[at] == "{", at == 0 || !"$%#@^{\\".contains(all[at - 1]), let end = all[(at + 1)...].prefix(41).firstIndex(of: "}") {
                let name = all[(at + 1)..<end]
                if let first = name.first, first.isLetter, name.last != " ", name.allSatisfy({ $0.isLetter || $0.isNumber || "_- ".contains($0) }) {
                    if !plain.isEmpty { found.append((plain, false)); plain = "" }
                    found.append((String(name), true))
                    at = end + 1
                    continue
                }
            }
            plain.append(all[at])
            at += 1
        }
        if !plain.isEmpty { found.append((plain, false)) }
        return found
    }

    /// Each once, in order, whether or not Umbra asks for them.
    public var possibleBlanks: [String] { Self.pieces(command).filter(\.isBlank).map(\.text).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// What Umbra asks for before it types this.
    public var blanks: [String] { asks == true ? possibleBlanks : [] }
    /// One from before there were blanks keeps any braces it has. With none, the next you add is asked for.
    public var withAsks: Snippet { var one = self; one.asks = possibleBlanks.isEmpty || asks == true; return one }
    public var asksWords: String { "Ask me each time for: " + possibleBlanks.joined(separator: ", ") }

    /// With what you've typed so far.
    public func preview(_ values: [String: String]) -> String {
        guard asks == true else { return command }
        return Self.pieces(command).map { piece in piece.isBlank ? values[piece.text].flatMap { $0.isEmpty ? nil : $0 } ?? "{\(piece.text)}" : piece.text }.joined()
    }

    /// Ready to type. What you typed goes in as it is, once, so braces in it stay.
    public func filled(_ values: [String: String]) throws -> Snippet {
        for name in blanks {
            let value = values[name] ?? ""
            guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { throw Problem("Fill in “\(name)” first.") }
            guard value.unicodeScalars.allSatisfy(Safety.isVisible) else { throw Problem("“\(name)” has a line break or an invisible character in it.") }
        }
        var one = self
        (one.command, one.asks) = (preview(values), false)
        return one
    }

    /// Umbra's own warning about a command.
    public static func risk(_ command: String) -> String? { command.split(whereSeparator: \.isNewline).lazy.compactMap { Safety.risk(String($0)) }.first }
}

extension Workspace {
    /// Asks for its blanks, if it has any. Cancel does nothing.
    func fill(_ snippet: Snippet, yes: String, then: @escaping @MainActor (Snippet) -> Void) {
        if snippet.blanks.isEmpty { then(snippet) } else { window?.fill(snippet, yes: yes, then: then) }
    }

    /// Types it where you are, after asking for its blanks.
    public func use(_ snippet: Snippet) { if let session { use(snippet, in: session) } }

    /// In the terminal it was for, even if you've moved on since.
    func use(_ snippet: Snippet, in session: Session) {
        let asks = !snippet.blanks.isEmpty
        fill(snippet, yes: snippet.runs ? "Run" : "Type") { [weak self, weak session] snippet in
            guard let self, let session, sessions[session.id] != nil else { self?.window?.tell("That terminal has closed", "The snippet wasn't typed anywhere."); return }
            if asks { focus(session.id) }
            // It's your own text, so a snippet of several lines is fine.
            let text = snippet.command.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r")
            session.send(Data((text + (snippet.runs ? "\r" : "")).utf8))
        }
    }
}
