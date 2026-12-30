import Foundation

/// Hiding secrets from an AI, and checking the commands it suggests. Neither can catch everything.
public enum Safety {
    nonisolated(unsafe) private static let secrets: [(Regex<AnyRegexOutput>, String)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY( BLOCK)?-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY( BLOCK)?-----|$)"#, "[hidden private key]"),
        (#"([A-Za-z0-9+/=]{16,}\s+)+-----END [A-Z ]*PRIVATE KEY( BLOCK)?-----"#, "[hidden private key]"),
        (#"\b(gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|xox[abeoprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9_-]{16,}|(sk|rk|pk)_(live|test)_[A-Za-z0-9]{10,}|tskey-[A-Za-z0-9-]{10,}|A(KIA|SIA)[A-Z0-9]{16}|AIza[A-Za-z0-9_-]{30,}|npm_[A-Za-z0-9]{30,}|hf_[A-Za-z0-9]{30,})"#, "[hidden key]"),
        (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*"#, "[hidden token]"),
    ].map { (try! Regex($0.0), $0.1) }
    nonisolated(unsafe) private static let named = try! Regex(#"(?i)([A-Z0-9_.-]*(password|passwd|passphrase|secret|token|api[_-]?key|access[_-]?key|credential)[A-Z0-9_.-]*["']?\s*[=:]\s*)(["'][^"'\n]+["']|[^\s"',;]{4,})"#, as: (Substring, Substring, Substring, Substring).self)
    nonisolated(unsafe) private static let header = try! Regex(#"(?i)(authorization["']?\s*[:=]\s*["']?(bearer|basic|token)\s+)([^\s"']+)"#, as: (Substring, Substring, Substring, Substring).self)
    nonisolated(unsafe) private static let inAddress = try! Regex(#"([a-z][a-z0-9+.-]*://[^\s/:@]*:)([^\s/@]+)(@)"#, as: (Substring, Substring, Substring, Substring).self)

    /// The number of lines stays the same.
    public static func hideSecrets(_ text: String) -> String {
        var text = text
        for (pattern, label) in secrets { text = text.replacing(pattern) { label + String(repeating: "\n", count: $0.output[0].substring?.count { $0 == "\n" } ?? 0) } }
        text = text.replacing(header) { "\($0.output.1)[hidden]" }
        text = text.replacing(named) { $0.output.3.hasPrefix("[hidden") || $0.output.3.hasPrefix("$") ? String($0.output.0) : "\($0.output.1)[hidden]" }
        return text.replacing(inAddress) { "\($0.output.1)[hidden]\($0.output.3)" }
    }

    nonisolated(unsafe) private static let options: [Regex<(Substring, Substring, Substring)>] = [
        #"(?i)(\s--?[a-z0-9-]*(?:password|passwd|passphrase|secret|token|api-?key|access-?key|credentials?)[a-z0-9-]*\s+)("[^"]*"|'[^']*'|[^\s-]\S*)"#,
        #"(\b(?:curl|wget|http|https)\b.*?\s(?:-u|--user|--proxy-user)[ =]?["']?[^\s:"']+:)([^\s"']+)"#,
        #"(\b(?:mysql|mysqldump|mysqladmin|mariadb|sshpass)\b.*?\s-p)([^\s]+)"#,
        #"(\bsshpass\s+-p\s+)("[^"]*"|'[^']*'|\S+)"#,
    ].map { try! Regex($0, as: (Substring, Substring, Substring).self) }

    /// The same for something you typed, where a secret often follows an option.
    static func hideInCommand(_ command: String) -> String { options.reduce(hideSecrets(command)) { $0.replacing($1) { $0.output.2.hasPrefix("$") || $0.output.2.hasPrefix("\"$") ? String($0.output.0) : "\($0.output.1)[hidden]" } } }

    /// One visible line. Anything else could run more, or other, than what's shown.
    public static func checkCommand(_ text: String) throws -> String {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { throw Problem("The command is empty.") }
        guard command.count <= 4000 else { throw Problem("The command is too long. Put it in a script file and run that.") }
        guard command.unicodeScalars.allSatisfy(isVisible) else {
            throw Problem("The command has a line break or an invisible character. Give one command per step, on one line.")
        }
        return command
    }

    static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
        case .spaceSeparator: scalar == " "
        default: true
        }
    }

    /// One short line of what a program says, for places outside its terminal.
    static func line(_ text: String, most: Int) -> String { plain(hideSecrets(text).replacingOccurrences(of: "\n", with: " "), most: most) }

    /// What an AI writes in the notes: no control or hidden characters, and not endless.
    public static func plain(_ text: String, most: Int = 4000) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\n" || isVisible($0) || $0 == "\u{200D}" })).prefix(most).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated(unsafe) private static let risks: [(Regex<AnyRegexOutput>, String)] = [
        (#"\brm\s+(-\S+\s+)*-\S*[rf]|\bfind\b.*\s-delete\b|\bgit\s+clean\s+-\S*f|\bshred\b"#, "Deletes files"),
        (#"\bmkfs|\bdd\b.*\bof=|\bdiskutil\s+(erase|partition)|\bwipefs\b|>\s*/dev/(sd|nvme|disk|rdisk)"#, "Can erase a disk"),
        (#"\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?\S*sh\b|\b(ba|z)?sh\s+(-c\s+)?["']?[<$]\(\s*(curl|wget)"#, "Runs a script from the internet"),
        (#"\bgit\s+push\b.*(\s-f\b|--force|--delete|\s\+)|\bgit\s+reset\s+--hard|\bgit\s+branch\s+-D"#, "Can lose Git work"),
        (#"\bgit\s+push\b|\bgh\s+(pr|release|repo|issue)\s+(create|merge|delete|edit)|\b(npm|cargo)\s+publish"#, "Publishes to others"),
        (#"\b(shutdown|reboot|poweroff|halt)\b|\bsystemctl\s+(stop|disable|mask|restart|reboot|poweroff)|\bkillall\b|\bkill\s+-9|\blaunchctl\s+(bootout|unload|remove)"#, "Stops something running"),
        (#"\bdocker\s+(system|volume|image|container)\s+(prune|rm)|\bdocker\s+(rm|rmi)\b|\bdrop\s+(table|database)\b"#, "Deletes data"),
        (#"\bchmod\s+(-R\s+)?0?777\b|\bch(mod|own)\s+-R\b"#, "Changes who can use files"),
        (#"(^|[\s;&|(])(sudo|doas|su)\s"#, "Runs as administrator"),
        (#"\bbase64\s+(-d|-D|--decode)\b.*\|"#, "Runs hidden text"),
    ].map { (try! Regex($0.0).ignoresCase(), $0.1) }

    /// Umbra's own warning beside a step, whatever the AI says about it.
    public static func risk(_ command: String) -> String? { risks.first { command.contains($0.0) }?.1 }
}
