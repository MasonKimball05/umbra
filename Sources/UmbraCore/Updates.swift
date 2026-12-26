import Foundation
#if os(macOS)
import Security
#endif

/// A newer Umbra, from its releases on GitHub.
public struct Release: Equatable, Sendable {
    public let version: String
    /// What's new, a line each.
    public let changes: [String]
    let file: URL, name: String
    /// The file's SHA-256, as GitHub gives it.
    let digest: String
    public var page: String { Updates.place + "tag/v" + version }
}

/// Finding, checking and putting in place. Asking GitHub says nothing about you.
enum Updates {
    static let latest = URL(string: "https://api.github.com/repos/MasonKimball05/umbra/releases/latest")!
    static let place = "https://github.com/MasonKimball05/umbra/releases/"
    static let most = 300_000_000

    static func fileName(_ version: String) -> String {
        #if os(macOS)
        "Umbra-\(version).zip"
        #elseif arch(x86_64)
        "umbra_\(version)_amd64.deb"
        #else
        "umbra_\(version)_arm64.deb"
        #endif
    }

    /// From GitHub's answer: the release, if it's newer and has a file for this computer that can be checked.
    static func newer(_ data: Data, than current: String) throws -> Release? {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: String, digest: String?, size: Int }
            let tag_name: String, body: String?, draft: Bool?, prerelease: Bool?, assets: [Asset]
        }
        guard let found = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem("GitHub's answer didn't make sense. Try again later.") }
        guard found.draft != true, found.prerelease != true, found.tag_name.range(of: #"^v[0-9]{1,6}(\.[0-9]{1,6}){1,3}$"#, options: .regularExpression) != nil else { return nil }
        let version = String(found.tag_name.dropFirst()), name = fileName(version)
        guard isNewer(version, than: current), let asset = found.assets.first(where: { $0.name == name }), asset.size <= most,
              // Only from where Umbra's own releases are.
              asset.browser_download_url == place + "download/v\(version)/\(name)", let file = URL(string: asset.browser_download_url),
              let digest = asset.digest, digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
        return Release(version: version, changes: changes(found.body ?? ""), file: file, name: name, digest: String(digest.dropFirst(7)))
    }

    /// As numbers: 0.10 comes after 0.9, and 1.0 is 1.0.0.
    static func isNewer(_ version: String, than current: String) -> Bool {
        var a = version.split(separator: ".").map { Int($0) ?? 0 }, b = current.split(separator: ".").map { Int($0) ?? 0 }
        while a.count < b.count { a.append(0) }
        while b.count < a.count { b.append(0) }
        return b.lexicographicallyPrecedes(a)
    }

    /// The release's own list as plain lines, without GitHub's links and names.
    static func changes(_ body: String) -> [String] {
        var lines: [String] = []
        for raw in body.replacingOccurrences(of: "\r", with: "").split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard let bullet = ["* ", "- ", "+ "].first(where: line.hasPrefix), !line.contains("made their first contribution") else { continue }
            line.removeFirst(bullet.count)
            for (pattern, new) in [(#"\s+by @[\w-]+ in https?://\S+$"#, ""), (#"\[([^\]]+)\]\([^)]+\)"#, "$1"), (#"\*\*|`"#, "")] { line = line.replacingOccurrences(of: pattern, with: new, options: .regularExpression) }
            line = Safety.plain(line, most: 160).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { lines.append(line) }
            if lines.count == 8 { break }
        }
        return lines
    }

    // MARK: Getting files

    /// nil when there are no releases yet.
    static func ask() throws -> Data? {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("latest.json")
        guard try fetch(latest, to: file, digest: nil, seconds: 30) else { return nil }
        guard size(file) < 5_000_000 else { throw Problem("GitHub's answer was too long.") }
        return try Data(contentsOf: file)
    }

    private static func size(_ file: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? .max }

    static func privateFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("umbra-update-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// False when it isn't there.
    static func fetch(_ link: URL, to file: URL, digest: String?, seconds: Double) throws -> Bool {
        #if os(macOS)
        let argv = ["/usr/bin/curl", "--silent", "--show-error", "--fail", "--location", "--proto", "=https", "--proto-redir", "=https", "--max-filesize", String(most), "--user-agent", "Umbra", "--output", file.path, link.absoluteString]
        let missing = "error: 404"
        #else
        // Part of every Ubuntu. It checks the file as well.
        let argv = ["/usr/lib/apt/apt-helper", "-o", "Acquire::https::User-Agent=Umbra", "-o", "Acquire::Retries=1", "download-file", link.absoluteString, file.path] + (digest.map { ["SHA256:" + $0] } ?? [])
        let missing = "404"
        #endif
        let result = try Command.run(argv, seconds: seconds)
        guard result.code == 0, FileManager.default.fileExists(atPath: file.path) else {
            if digest == nil, (result.problem + String(decoding: result.output, as: UTF8.self)).contains(missing) { return false }
            throw Problem(digest == nil ? "Umbra couldn't reach GitHub. Check your internet connection and try again." : "The download didn't come through, or isn't the file GitHub has. Nothing was changed.")
        }
        return true
    }

    /// Whether the file is the one GitHub has.
    static func matches(_ file: URL, _ digest: String) -> Bool {
        #if os(macOS)
        let argv = ["/usr/bin/shasum", "-a", "256", file.path]
        #else
        let argv = ["/usr/bin/sha256sum", file.path]
        #endif
        return (try? Command.run(argv, seconds: 60)).map { $0.code == 0 && String(decoding: $0.output, as: UTF8.self).lowercased().hasPrefix(digest + " ") } ?? false
    }

    static func download(_ release: Release, into folder: URL) throws -> URL {
        let file = folder.appendingPathComponent(release.name)
        guard try fetch(release.file, to: file, digest: release.digest, seconds: 900), matches(file, release.digest) else { throw Problem("The download isn't the file GitHub has, so it wasn't installed.") }
        return file
    }

    #if os(macOS)
    // MARK: On the Mac

    /// Why this copy can't update itself, if it can't.
    static func problem(_ app: URL) -> String? {
        if app.pathExtension != "app" || team(app) == nil { return "This copy of Umbra wasn't signed with a Developer ID, so it can't check a new one. Download it from the release page." }
        if app.path.contains("/AppTranslocation/") { return "Move Umbra to your Applications folder first. It can't update itself where it is." }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) { return "Umbra can't write to the folder it's in. Download it from the release page." }
        return nil
    }

    /// Downloads the new app next to this one, checks it, and swaps them.
    static func install(_ release: Release, over app: URL) throws {
        // On the same disk, so the swap is one step.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = try download(release, into: folder), new = folder.appendingPathComponent("Umbra.app")
        guard try Command.run(["/usr/bin/ditto", "-x", "-k", zip.path, folder.path], seconds: 120).code == 0 else { throw Problem("The download couldn't be opened. Nothing was changed.") }
        try check(new, version: release.version, against: app)
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
    }

    /// It must be Umbra, the version the release says, and whole, signed by whoever signed this one.
    static func check(_ new: URL, version: String, against app: URL) throws {
        let info = Bundle(url: new)?.infoDictionary, id = "com.masonkimball.Umbra"
        guard info?["CFBundleIdentifier"] as? String == id, info?["CFBundleShortVersionString"] as? String == version else { throw Problem("The download isn't Umbra \(version), so it wasn't installed.") }
        guard let team = team(app), isSigned(new, by: team, id: id) else { throw Problem("The download isn't signed by Umbra's maker, so it wasn't installed.") }
    }

    static func isSigned(_ app: URL, by team: String, id: String) -> Bool {
        var code: SecStaticCode?, rule: SecRequirement?
        // The two marks are what makes it a Developer ID, and not another of Apple's certificates.
        let words = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"\(team)\" and identifier \"\(id)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecRequirementCreateWithString(words as CFString, [], &rule) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess
    }

    /// The Developer ID team that signed it. nil for one built without.
    static func team(_ app: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code, SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
    #else
    // MARK: On Ubuntu

    static let program = "/usr/bin/umbra"
    static func problem() -> String? {
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? ""
        if me != program && me != program + " (deleted)" { return "This copy of Umbra wasn't installed from a package. Download the new one from the release page." }
        return FileManager.default.isExecutableFile(atPath: "/usr/lib/apt/apt-helper") ? nil : "Umbra needs apt to update itself. Download the new one from the release page."
    }

    /// Run in a terminal: sudo asks for your password there, as it would for any package.
    static func installing(_ file: URL, _ version: String) -> [String] {
        ["/bin/sh", "-c", #"printf 'Installing Umbra %s. Ubuntu may ask for your password.\n\n$ sudo apt install %s\n' "$1" "$2"; exec sudo apt install "$2""#, "umbra", version, file.path]
    }
    #endif

    /// Opens the new Umbra once this one has gone.
    static func openAgain() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        #if os(macOS)
        let open = ["/usr/bin/open", Bundle.main.bundlePath]
        #else
        let open = [program]
        #endif
        process.arguments = ["-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; exec "$@""#, String(ProcessInfo.processInfo.processIdentifier)] + open
        try? Launch.alone { try process.run() }
    }
}

/// What Umbra says and does about new versions. It never interrupts: a button appears, and the rest starts when you press it.
@MainActor public final class Updater {
    public enum State: Equatable, Sendable { case idle, checking, latest, found(Release), downloading(Release), installing(Release), installed(Release), failed(String) }
    public private(set) var state = State.idle { didSet { if state != oldValue { workspace?.changed() } } }
    private weak var workspace: Workspace?
    private(set) var willOpenAgain = false

    init(_ workspace: Workspace) { self.workspace = workspace }

    /// A little after opening, then once a day.
    func begin() { wait(20) }
    private func wait(_ seconds: Double) {
        Main.after(seconds) { [weak self] in
            guard let self, workspace?.isOpen == true else { return }
            if workspace?.settings.checksForUpdates == true { check(asked: false) }
            wait(86400)
        }
    }

    /// The button that appears when there's something to do.
    public var button: String? {
        switch state {
        case .found: "Update"
        case .downloading, .installing: "Updating…"
        case .installed: "Restart to Update"
        default: nil
        }
    }

    /// For Settings.
    public var words: String {
        switch state {
        case .idle: "You have Umbra \(Umbra.version)."
        case .checking: "Checking…"
        case .latest: "Umbra \(Umbra.version) is the latest version."
        case .found(let new): "Umbra \(new.version) is available. You have \(Umbra.version)."
        case .downloading(let new): "Downloading Umbra \(new.version)…"
        case .installing(let new): "Umbra \(new.version) is being installed in its own tab."
        case .installed(let new): "Umbra \(new.version) is installed. Restart Umbra to use it."
        case .failed(let why): why
        }
    }

    public func check(asked: Bool, then: (@MainActor @Sendable () -> Void)? = nil) {
        switch state { case .checking, .downloading, .installing, .installed: then?(); return; default: break }
        let before = state
        state = .checking
        Main.background { try Updates.ask().flatMap { try Updates.newer($0, than: Umbra.version) } } then: { [weak self] result in
            self?.heard(result, asked: asked, before: before)
            then?()
        }
    }

    func heard(_ result: Result<Release?, Error>, asked: Bool, before: State = .idle) {
        switch result {
        // Offline, most often. It's asked again later.
        case .failure(let error): state = asked ? .failed(error.localizedDescription) : before
        case .success(nil): state = .latest
        case .success(let new?): state = !asked && new.version == workspace?.settings.skippedUpdate ? .idle : .found(new)
        }
    }

    /// From the menu or the palette: always says what it found.
    public func checkAndTell() {
        check(asked: true) { [weak self] in
            guard let self else { return }
            switch state {
            case .found, .installed: show()
            case .failed: workspace?.window?.tell("Umbra couldn't check for updates", words)
            default: workspace?.window?.tell("Updates", words)
            }
        }
    }

    /// The button: what's new, and the choice.
    public func show() {
        guard let window = workspace?.window else { return }
        switch state {
        case .found(let new):
            #if os(macOS)
            let problem = Updates.problem(Bundle.main.bundleURL)
            #else
            let problem = Updates.problem()
            #endif
            #if os(macOS)
            let how = ""
            #else
            let how = "It opens a tab where Ubuntu asks for your password."
            #endif
            let words = ["You have \(Umbra.version).", new.changes.map { "• " + $0 }.joined(separator: "\n"), problem ?? how].filter { !$0.isEmpty }.joined(separator: "\n\n")
            window.choose("Umbra \(new.version) is available", words, [problem == nil ? "Update" : "Open Release Page", "Skip This Version", "Later"]) { [weak self] answer in
                guard let self, state == .found(new) else { return }
                if answer == 1 { workspace?.settings.skippedUpdate = new.version; state = .idle }
                if answer == 0 { if problem == nil { install(new) } else { workspace?.window?.open(new.page) } }
            }
        case .installed(let new): offerRestart(new)
        case .installing: workspace?.showInstaller()
        default: break
        }
    }

    private func install(_ new: Release) {
        state = .downloading(new)
        #if os(macOS)
        let app = Bundle.main.bundleURL
        Main.background { try Updates.install(new, over: app) } then: { [weak self] result in
            switch result {
            case .failure(let error): self?.fail(new, error.localizedDescription)
            case .success: self?.finished(new)
            }
        }
        #else
        Main.background {
            let folder = try Updates.privateFolder()
            do {
                let file = try Updates.download(new, into: folder)
                // apt reads it as another user. Only you can change it.
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
                try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
                return file
            } catch { try? FileManager.default.removeItem(at: folder); throw error }
        } then: { [weak self] (result: Result<URL, Error>) in
            guard let self else { return }
            switch result {
            case .failure(let error): fail(new, error.localizedDescription)
            case .success(let file):
                state = .installing(new)
                workspace?.runInstaller(Updates.installing(file, new.version), title: "Updating Umbra") { [weak self] worked in
                    if worked { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()); self?.finished(new) }
                } closed: { [weak self] in
                    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                    if let self, state == .installing(new) { state = .found(new) }
                }
            }
        }
        #endif
    }

    private func fail(_ new: Release, _ why: String) {
        // Still there to try again.
        state = .found(new)
        workspace?.window?.tell("Umbra couldn't update", why)
    }

    private func finished(_ new: Release) {
        state = .installed(new)
        offerRestart(new)
    }

    private func offerRestart(_ new: Release) {
        let busy = workspace?.sessions.values.filter(\.isBusy).count ?? 0
        let lost = busy == 0 ? "" : busy == 1 ? " A terminal is still busy or connected, and will be closed." : " \(busy) terminals are still busy or connected, and will be closed."
        let tabs = workspace?.settings.restoresTabs == true ? "Your tabs come back with new shells." : "Your terminals will be closed."
        workspace?.window?.choose("Umbra \(new.version) is installed", "Restart Umbra to use it. \(tabs)\(lost)", ["Restart", "Later"]) { [weak self] answer in
            guard answer == 0 else { return }
            self?.willOpenAgain = true
            self?.workspace?.window?.closeWindow()
        }
    }
}
