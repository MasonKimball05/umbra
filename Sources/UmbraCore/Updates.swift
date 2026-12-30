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
    var size = 0
    /// The oldest system it runs on, if this computer's is older.
    public var needs: String?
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
        return Release(version: version, changes: changes(found.body ?? ""), file: file, name: name, digest: String(digest.dropFirst(7)), size: asset.size, needs: needs(found.body ?? "", have: system))
    }

    /// What this Mac runs. Ubuntu's own packages say what they need.
    static var system: String? {
        #if os(macOS)
        let now = ProcessInfo.processInfo.operatingSystemVersion
        return "\(now.majorVersion).\(now.minorVersion).\(now.patchVersion)"
        #else
        return nil
        #endif
    }

    /// From a line in the release's words that GitHub doesn't show (scripts/release-notes.sh).
    static func needs(_ body: String, have: String?) -> String? {
        guard let have, let line = body.range(of: #"<!-- needs macOS [0-9.]{1,12} -->"#, options: .regularExpression) else { return nil }
        let wanted = String(body[line].dropFirst(17).dropLast(4))
        return isNewer(wanted, than: have) ? "macOS " + (wanted.hasSuffix(".0") ? String(wanted.dropLast(2)) : wanted) : nil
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
            if lines.count == 40 { break }
        }
        return lines
    }

    // MARK: Getting files

    /// nil when there are no releases yet.
    static func ask() throws -> Data? {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("latest.json")
        guard try fetch(latest, to: file, seconds: 30) else { return nil }
        guard size(file) < 5_000_000 else { throw Problem("GitHub's answer was too long.") }
        return try Data(contentsOf: file)
    }

    private static func size(_ file: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? .max }

    static func privateFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("umbra-update-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// GitHub's answer. False when it isn't there.
    private static func fetch(_ link: URL, to file: URL, seconds: Double) throws -> Bool {
        #if os(macOS)
        let argv = ["/usr/bin/curl", "--silent", "--show-error", "--fail", "--location", "--proto", "=https", "--proto-redir", "=https", "--max-filesize", "5000000", "--user-agent", "Umbra", "--output", file.path, link.absoluteString]
        let missing = "error: 404"
        #else
        // Part of every Ubuntu.
        let argv = ["/usr/lib/apt/apt-helper", "-o", "Acquire::https::User-Agent=Umbra", "-o", "Acquire::Retries=1", "download-file", link.absoluteString, file.path]
        let missing = "404"
        #endif
        let result = try Command.run(argv, seconds: seconds), said = result.problem + String(decoding: result.output, as: UTF8.self)
        if result.code == 0, FileManager.default.fileExists(atPath: file.path) { return true }
        if said.contains(missing) { return false }
        let why = Download.reason(said).words
        throw Problem("Umbra couldn't check for updates. " + why.prefix(1).uppercased() + why.dropFirst() + ".")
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

    #if os(macOS)
    // MARK: On the Mac

    /// Why this copy can't update itself, if it can't.
    static func problem(_ app: URL) -> String? {
        if app.pathExtension != "app" || team(app) == nil { return "This copy of Umbra wasn't signed with a Developer ID, so it can't check a new one. Download it from the release page." }
        if app.path.contains("/AppTranslocation/") { return "Move Umbra to your Applications folder first. It can't update itself where it is." }
        if !FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) { return "Umbra can't write to the folder it's in. Download it from the release page." }
        return nil
    }

    /// Where the new version waits until Umbra quits, and the old one until the new one has started.
    static var work: URL { Folder.data.appendingPathComponent("update") }

    /// Opens the download and checks what's in it. The new app, ready to be put in place.
    static func unpack(_ zip: URL, _ release: Release, over app: URL) throws -> URL {
        defer { try? FileManager.default.removeItem(at: zip) }
        let folder = work.appendingPathComponent("new")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appendingPathComponent("Umbra.app")
        do {
            guard try Command.run(["/usr/bin/ditto", "-x", "-k", zip.path, folder.path], seconds: 120).code == 0 else { throw Problem("The download couldn't be opened. There may not be enough room on this disk.") }
            try check(new, version: release.version, against: app)
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return new
    }

    /// Swaps the apps as Umbra quits. It's checked again, since it may have waited for days. A copy of this one is kept.
    static func putInPlace(_ new: URL, over app: URL, check: (URL) throws -> Void) throws {
        let files = FileManager.default, old = work.appendingPathComponent("old.app")
        try check(new)
        for left in [old, work.appendingPathComponent("started"), work.appendingPathComponent("failed")] { try? files.removeItem(at: left) }
        try files.copyItem(at: app, to: old)
        // On the app's own disk, so the swap is one step.
        let near = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: near) }
        let ready = near.appendingPathComponent("Umbra.app")
        try files.moveItem(at: new, to: ready)
        _ = try files.replaceItemAt(app, withItemAt: ready)
    }

    /// Opens the new Umbra once this one has gone. If that ends without having started, the old one goes back.
    static func opening(_ app: URL, _ version: String, pid: Int32 = ProcessInfo.processInfo.processIdentifier, open: String = "/usr/bin/open", tries: Int = 450) -> [String] {
        ["/bin/sh", "-c", #"""
        app=$1 work=$2 version=$3 open=$4 tries=$5
        # The path as itself, whatever is in it.
        all="^$(printf '%s' "$app/Contents/MacOS/Umbra" | sed 's/[][\.*^$(){}?+|]/\\&/g')( |\$)"
        while kill -0 "$0" 2>/dev/null; do sleep 0.1; done
        "$open" "$app"
        i=0; while [ ! -e "$work/started" ] && [ $i -lt "$tries" ]; do sleep 0.2; i=$((i+1)); done
        if [ ! -e "$work/started" ] && [ -d "$work/old.app" ] && ! pgrep -f "$all" >/dev/null; then
          rm -rf "$work/bad.app"
          mv "$app" "$work/bad.app" || exit 0
          mv "$work/old.app" "$app" || { mv "$work/bad.app" "$app"; exit 0; }
          printf '%s' "$version" > "$work/failed"
          "$open" "$app"
        fi
        """#, String(pid), app.path, work.path, version, open, String(tries)]
    }

    /// Said once this copy has run for a few seconds: the old one needn't go back.
    static func started() { if FileManager.default.fileExists(atPath: work.path) { try? Data().write(to: work.appendingPathComponent("started")) } }
    /// The version that didn't start, if this one was put back. Told once.
    static func putBack() -> String? {
        let file = work.appendingPathComponent("failed")
        defer { try? FileManager.default.removeItem(at: file) }
        return (try? String(contentsOf: file, encoding: .utf8)).map { Safety.plain($0, most: 30) }
    }
    static func tidy() { try? FileManager.default.removeItem(at: work) }

    /// It must be Umbra, the version the release says, and whole, signed by whoever signed this one.
    static func check(_ new: URL, version: String, against app: URL) throws {
        let info = Bundle(url: new)?.infoDictionary, id = "com.masonkimball.Umbra"
        guard info?["CFBundleIdentifier"] as? String == id, info?["CFBundleShortVersionString"] as? String == version else { throw Problem("The download isn't Umbra \(version), so it wasn't installed.") }
        if let needs = info?["LSMinimumSystemVersion"] as? String, let system, isNewer(needs, than: system) { throw Problem("Umbra \(version) needs macOS \(needs) or later, so it wasn't installed.") }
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

    /// Starts something that outlives Umbra.
    static func leave(_ argv: [String]) {
        do { try Child(argv).run() } catch { Log.add("Umbra couldn't open itself again", error) }
    }

    #if !os(macOS)
    static func openAgain() { leave(["/bin/sh", "-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; exec "$1""#, String(ProcessInfo.processInfo.processIdentifier), program]) }
    #endif
}

/// What Umbra says and does about new versions. It never interrupts: a button appears, and the rest starts when you
/// press it, unless you've asked for updates to go in by themselves.
@MainActor public final class Updater {
    public enum State: Equatable, Sendable {
        case idle, checking, latest, found(Release), downloading(Release)
        /// The download or the checks didn't work, and why.
        case stopped(Release, String)
        /// On the Mac: here and checked. It goes in when Umbra quits.
        case ready(Release)
        /// On Ubuntu: apt is at it in a tab, then done.
        case installing(Release), installed(Release)
        case failed(String)
    }
    public private(set) var state = State.idle { didSet { if state != oldValue { workspace?.changed() } } }
    /// While it's downloading.
    public private(set) var progress = Progress() { didSet { if progress != oldValue { workspace?.changed() } } }
    /// Which of the steps it's at, or stopped at.
    private(set) var at = 0
    /// You pressed Update, so it may show how it's going.
    var isAsked = false
    /// What the bar was hidden at.
    var hidden = "" { didSet { if hidden != oldValue { workspace?.changed() } } }
    /// Ubuntu's tab is there, at work or stopped.
    public private(set) var hasTab = false
    /// When GitHub last answered.
    private(set) var lastHeard: Date?
    private weak var workspace: Workspace?
    private(set) var willOpenAgain = false
    private var download: Download?, folder: URL?
    /// The checked new app, waiting.
    private var waiting: URL?
    private var lastCheck = Date.distantPast

    init(_ workspace: Workspace) { self.workspace = workspace }

    // MARK: Looking

    /// A little after opening, then once a day.
    func begin() {
        guard !Umbra.isDev else { return }
        #if os(macOS)
        if let version = Updates.putBack() {
            workspace?.settings.skippedUpdate = version
            Log.add("Umbra \(version) didn't start, and was taken out again")
            workspace?.window?.tell("Umbra \(version) didn't start", "Your last version, \(Umbra.version), was put back. Umbra won't offer \(version) by itself again.")
        }
        Main.after(5) { Updates.started() }
        Main.after(120) { [weak self] in if let self, download == nil, waiting == nil, folder == nil { Main.background { Updates.tidy() } then: { _ in } } }
        #endif
        wait(20)
    }
    /// By the clock on the wall: a sleeping computer doesn't put it off.
    private func wait(_ seconds: Double) {
        Main.after(seconds) { [weak self] in
            guard let self, workspace?.isOpen == true else { return }
            if workspace?.settings.checksForUpdates == true, Date().timeIntervalSince(lastCheck) >= 86400 { check(asked: false) }
            wait(3600)
        }
    }

    /// The button that appears when there's something to do.
    public var button: String? {
        switch state {
        case .found, .stopped: "Update"
        // None longer than this, or the buttons beside it lose their names.
        case .downloading: progress.isPaused ? "Paused" : at == 0 ? progress.fraction.map { "Updating \(min(99, Int($0 * 100)))%" } ?? "Updating…" : "Updating…"
        case .installing: "Updating…"
        case .ready, .installed: "Update Ready"
        default: nil
        }
    }

    /// The one it's about.
    public var release: Release? {
        switch state { case .found(let one), .downloading(let one), .stopped(let one, _), .ready(let one), .installing(let one), .installed(let one): one; default: nil }
    }

    /// For Settings.
    public var words: String {
        switch state {
        case .idle: "You have Umbra \(Umbra.version)."
        case .checking: "Checking…"
        case .latest: "Umbra \(Umbra.version) is the latest version."
        case .found(let new): "Umbra \(new.version) is available. You have \(Umbra.version)."
        case .downloading(let new): "Umbra \(new.version): \(progress.title)"
        case .stopped(let new, let why): "Umbra \(new.version) isn't installed. \(why)"
        case .ready(let new): "Umbra \(new.version) is ready, and goes in when you quit Umbra."
        case .installing(let new): "Umbra \(new.version) is being installed in its own tab."
        case .installed(let new): "Umbra \(new.version) is installed. Restart Umbra to use it."
        case .failed(let why): why
        }
    }

    /// Why this copy can't install that one itself, if it can't.
    public var problem: String? {
        if let needs = release?.needs { return "This version needs \(needs) or later. The one you have keeps working." }
        #if os(macOS)
        return Updates.problem(Bundle.main.bundleURL)
        #else
        return Updates.problem()
        #endif
    }

    public func check(asked: Bool, then: (@MainActor @Sendable () -> Void)? = nil) {
        // It would become the real one, with your real settings.
        if Umbra.isDev { state = .failed(Umbra.devWords); then?(); return }
        switch state { case .checking, .downloading, .installing, .installed: then?(); return; default: if hasTab { then?(); return } }
        // One that's waiting stays, unless there's one newer still.
        let before = state
        lastCheck = Date()
        // Nothing moves in the window for a look you didn't ask for.
        let isQuiet = if case .ready = before { !asked } else { false }
        if !isQuiet { state = .checking }
        Main.background { try Updates.ask().flatMap { try Updates.newer($0, than: Umbra.version) } } then: { [weak self] result in
            if let self, !isQuiet || state == before { heard(result, asked: asked, before: before) }
            then?()
        }
    }

    func heard(_ result: Result<Release?, Error>, asked: Bool, before: State = .idle) {
        if case .success = result { lastHeard = Date() }
        if case .ready(let here) = before {
            guard case .success(let new?) = result, Updates.isNewer(new.version, than: here.version) else { state = before; return }
            forget()
        }
        switch result {
        // Offline, most often. It's asked again later.
        case .failure(let error):
            state = asked ? .failed(error.localizedDescription) : before
        case .success(nil): state = .latest
        case .success(let new?):
            let isUnwanted = !asked && new.version == workspace?.settings.skippedUpdate
            state = isUnwanted ? .idle : .found(new)
            #if os(macOS)
            if !asked, !isUnwanted, workspace?.settings.installsUpdates == true, problem == nil { install(asked: false) }
            #endif
        }
    }

    /// From the menu or the palette: always says what it found.
    public func checkAndTell() {
        check(asked: true) { [weak self] in
            guard let self else { return }
            switch state {
            case .failed: workspace?.window?.tell("Umbra couldn't check for updates", words)
            case .latest: workspace?.window?.tell("Updates", words)
            default: show()
            }
        }
    }

    // MARK: Doing

    /// The button: the window with what's new, how it's going and the choices.
    public func show() { if hasTab { workspace?.showInstaller() } else if release != nil { workspace?.window?.showUpdate() } }

    /// Also after it stopped, or was put off.
    public func install() { if hasTab { show() } else { install(asked: true) } }
    private func install(asked: Bool) {
        let new: Release
        switch state { case .found(let one), .stopped(let one, _): new = one; default: return }
        if let problem { workspace?.window?.tell("Umbra can't install this itself", problem); return }
        (isAsked, hidden, at) = (asked, "", 0)
        do { try start(new) } catch { stop(new, error.localizedDescription) }
    }

    private func start(_ new: Release) throws {
        #if os(macOS)
        let folder = Updates.work, app = Bundle.main.bundleURL
        try Folder.prepare()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #else
        let folder = try self.folder ?? Updates.privateFolder()
        #endif
        self.folder = folder
        let coming = Download(new.file, to: folder.appendingPathComponent(new.name), digest: new.digest, total: new.size)
        download = coming
        progress = coming.view()
        state = .downloading(new)
        follow(coming)
        Main.background {
            let file = try coming.fetch()
            #if os(macOS)
            return try Updates.unpack(file, new, over: app)
            #else
            // apt reads it as another user. Only you can change it.
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            return file
            #endif
        } then: { [weak self] (result: Result<URL, Error>) in
            // Canceled meanwhile.
            guard let self, download === coming else { return }
            download = nil
            at = coming.isChecking ? 1 : 0
            switch result {
            case .failure(let error): stop(new, error.localizedDescription)
            case .success(let file): arrived(new, file)
            }
        }
    }

    private func follow(_ coming: Download) {
        Main.after(1) { [weak self] in
            guard let self, download === coming else { return }
            at = coming.isChecking ? 1 : 0
            progress = coming.view()
            follow(coming)
        }
    }

    public func pause() {
        guard let download else { return }
        download.pause(!progress.isPaused)
        progress = download.view()
    }

    public func cancel() {
        guard case .downloading(let new) = state else { return }
        forget()
        state = .found(new)
    }

    /// Not offered again by itself.
    public func skip() {
        guard let new = release else { return }
        workspace?.settings.skippedUpdate = new.version
        hasTab = false
        forget()
        state = .idle
    }

    /// Lets go of what has come so far.
    private func forget() {
        download?.cancel()
        let left = folder, before = download
        (download, folder, waiting) = (nil, nil, nil)
        guard let left else { return }
        // The program that was writing there needs a moment to end.
        Main.after(before == nil ? 0 : 1) { [weak self] in if self?.folder != left { try? FileManager.default.removeItem(at: left) } }
    }

    private func stop(_ new: Release, _ why: String) {
        Log.add("Umbra \(new.version) couldn't be installed: \(why)")
        state = .stopped(new, why)
    }

    private func arrived(_ new: Release, _ file: URL) {
        #if os(macOS)
        waiting = file
        state = .ready(new)
        #else
        install(Updates.installing(file, new.version), new)
        #endif
    }

    /// In a tab. If it doesn't work, the tab stays, says why and can try again.
    func install(_ argv: [String], _ new: Release) {
        (at, hasTab) = (2, true)
        state = .installing(new)
        workspace?.runInstaller(argv, title: Self.tab) { [weak self] worked in
            guard let self, hasTab else { return }
            guard worked else { return stop(new, "The tab “\(Self.tab)” says why, and can try again.") }
            hasTab = false
            forget()
            state = .installed(new)
        } closed: { [weak self] in
            guard let self, hasTab else { return }
            hasTab = false
            forget()
            state = .found(new)
        }
    }

    /// What restarting would end.
    public var cost: String {
        let tabs = workspace?.settings.restoresTabs == true ? "Your tabs come back, most with new shells." : "Your terminals will be closed."
        return tabs + (workspace?.leaving.map { " " + $0 } ?? "")
    }

    public func restart() {
        switch state { case .ready, .installed: break; default: return }
        willOpenAgain = true
        workspace?.window?.closeWindow()
    }

    /// As Umbra ends: what's waiting goes in, and the new Umbra opens if you asked for that.
    func finish() {
        download?.cancel()
        #if os(macOS)
        guard case .ready(let new) = state, let waiting else { return }
        let app = Bundle.main.bundleURL
        do { try Updates.putInPlace(waiting, over: app) { try Updates.check($0, version: new.version, against: app) } } catch { Log.add("Umbra \(new.version) couldn't be put in place", error) }
        if willOpenAgain { Updates.leave(Updates.opening(app, new.version)) }
        #else
        if willOpenAgain { Updates.openAgain() }
        #endif
    }
}
