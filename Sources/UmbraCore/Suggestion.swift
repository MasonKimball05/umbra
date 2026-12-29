import Foundation

/// Commands another app offers with a link. They wait in the notes of a terminal of their own, and only you can run them.
struct Suggestion: Equatable {
    var steps: [Step] = [], from: String, folder: String?

    /// Every line is checked, and one that's wrong refuses them all: what you see is all there is.
    init(text: String, from: String, folder: String) throws {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t")) }.filter { !$0.isEmpty }
        guard text.count <= 1500, lines.count <= 20 else { throw Problem("It's too long. Umbra takes up to 20 lines.") }
        var why: [String] = []
        for line in lines {
            // Before anything is trimmed: a hidden character at the end counts too.
            guard line.unicodeScalars.allSatisfy(Safety.isVisible) else { throw Problem("It has an invisible character in it.") }
            var command = try Safety.checkCommand(line)
            // zsh would try to run a comment.
            if command.hasPrefix("#") { why.append(command.drop { $0 == "#" || $0 == " " }.description); continue }
            if command.hasPrefix("$ ") { command = try Safety.checkCommand(String(command.dropFirst(2))) }
            guard Self.isWhole(command) else { throw Problem("Its lines only work together, as in a script, and Umbra runs one at a time.") }
            steps.append(Step(id: "link-\(steps.count + 1)", command: command, why: why.joined(separator: "\n")))
            why = []
        }
        guard !steps.isEmpty else { throw Problem("There's no command in it.") }
        self.from = Safety.line(from, most: 300)
        if folder.isEmpty { self.folder = nil } else {
            var isFolder: ObjCBool = false
            guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { throw Problem("The folder it's for isn't on this computer.") }
            self.folder = folder
        }
    }

    /// Whether a shell would run the line as it is, and not wait for more or need the one before.
    static func isWhole(_ line: String) -> Bool {
        var quote: Character?, isEscaped = false, bare = "", depth = 0
        for letter in line {
            if isEscaped { isEscaped = false; bare.append("_"); continue }
            if letter == "\\", quote != "'" { isEscaped = true; continue }
            if let open = quote { if letter == open { quote = nil; bare.append("_") }; continue }
            if "'\"`".contains(letter) { quote = letter; continue }
            if "({".contains(letter) { depth += 1 } else if ")}".contains(letter) { depth -= 1; if depth < 0 { return false } }
            bare.append(letter)
        }
        bare = bare.trimmingCharacters(in: .whitespaces)
        guard quote == nil, !isEscaped, depth == 0, !bare.replacingOccurrences(of: "<<<", with: "").contains("<<") else { return false }
        guard !["|", "&&", "||"].contains(where: { bare.hasSuffix($0) || bare.hasPrefix($0) }) else { return false }
        let words = bare.split { " \t;".contains($0) }.map(String.init)
        guard let first = words.first else { return true }
        if ["do", "done", "then", "else", "elif", "fi", "esac", "function"].contains(first) { return false }
        let ends = ["for": "done", "while": "done", "until": "done", "select": "done", "if": "fi", "case": "esac"]
        return ends[first].map(words.contains) ?? true
    }
}

extension Workspace {
    /// In a terminal of its own, which AIs can't read and no setting lets a link run.
    func suggest(_ text: String, from: String, folder: String) {
        do {
            guard sessions.values.filter({ $0.suggestedBy != nil && $0.isRunning }).count < 8 else { throw Problem("There are already 8 terminals with commands from other apps. Close one of those first.") }
            let new = try Suggestion(text: text, from: from, folder: folder)
            let session = newTab(new.folder.map { .local(folder: $0) })
            session.suggest(new)
            window?.openNotes()
        } catch {
            // A page that keeps trying mustn't bury you in messages.
            guard Date().timeIntervalSince(lastRefusal) > 5 else { return }
            lastRefusal = Date()
            window?.tell("Umbra didn't take a command from another app", error.localizedDescription)
        }
    }
}
