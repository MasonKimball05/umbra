import Foundation

/// The terminals open now, for Hop to find the one a program runs in. Their ids are new each time Umbra starts.
struct TabList: Codable, Equatable {
    struct Entry: Codable, Equatable { var id: String, name: String, pid: Int32?, link: String }
    var version = 1
    var app = ProcessInfo.processInfo.processIdentifier
    var tabs: [Entry]
}

/// Alerts for Hop to show. Never the command, or anything it printed.
struct AlertList: Codable, Equatable {
    struct Entry: Codable, Equatable { var id: String, tab: String, kind: String, time: Int, link: String }
    var version = 1
    var app = ProcessInfo.processInfo.processIdentifier
    var alerts: [Entry]
}

/// What Hop says it has shown.
struct ShownAlerts: Codable { var shown: [String] }

extension Workspace {
    private func link(_ session: Session) -> String { UmbraLink.make(UmbraLink.scheme, "tab", [("id", linkID(session))]) }
    private func linkID(_ session: Session) -> String { "\(launch)-\(session.id)" }
    private static func name(_ session: Session) -> String { Safety.line(session.plainName, most: 40) }

    func session(linked id: String) -> Session? { sessions.values.first { linkID($0) == id } }

    /// Written only when something in it changed. Titles change often, so not each time.
    func publishTabs() {
        guard apps.contains(.hop) else { if publishedTabs != nil { tabListStore.remove(); publishedTabs = nil }; return }
        let now = TabList(tabs: tabs.flatMap { $0.split?.sessions ?? [] }.compactMap { sessions[$0] }.map { .init(id: linkID($0), name: Self.name($0), pid: $0.pid, link: link($0)) })
        guard now != publishedTabs else { return }
        do { try tabListStore.save(now); publishedTabs = now } catch { Log.add("The list of tabs for Hop couldn't be saved", error) }
    }

    var hopTakesAlerts: Bool { settings.alertsInHop && apps.contains(.hop) }

    /// Hop shows it if you chose so. Umbra still does when Hop hasn't said within two seconds that it did.
    func alert(_ notice: Notice, _ kind: Attention, about session: Session) {
        guard hopTakesAlerts else { window?.notify(notice); return }
        let word = switch kind { case .finished: "finished"; case .failed: "failed"; case .waiting: "needs" }
        let id = UUID().uuidString
        forHop.removeAll { $0.session == session.id }
        forHop = (forHop + [(session.id, .init(id: id, tab: Self.name(session), kind: word, time: Int(Date().timeIntervalSince1970), link: link(session)))]).suffix(20)
        guard publishAlerts() else { window?.notify(notice); return }
        Main.after(hopWait) { [weak self] in
            // Gone means you've looked, or a newer one took its place.
            guard let self, isOpen, forHop.contains(where: { $0.entry.id == id }), !hopShowed(id) else { return }
            window?.notify(notice)
        }
    }

    private func hopShowed(_ id: String) -> Bool {
        let file = Folder.data.appendingPathComponent("alerts-shown.json")
        guard let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size < 65_536, let data = try? Data(contentsOf: file) else { return false }
        return (try? JSONDecoder().decode(ShownAlerts.self, from: data))?.shown.contains(id) == true
    }

    func forgetAlert(_ session: String) {
        window?.forget(notice: session)
        guard forHop.contains(where: { $0.session == session }) else { return }
        forHop.removeAll { $0.session == session }
        publishAlerts()
    }

    @discardableResult func publishAlerts() -> Bool {
        do { try alertStore.save(AlertList(alerts: forHop.map(\.entry))); return true } catch { Log.add("Alerts for Hop couldn't be saved", error); return false }
    }

    /// Nothing about you stays for others once it isn't true, or isn't wanted.
    func clearHopFiles() {
        forHop = []
        alertStore.remove()
        tabListStore.remove()
        publishedTabs = nil
    }

    /// Shows it. Only you can run it, and not with Return alone.
    func show(snippet id: String) {
        guard let snippet = snippets.first(where: { $0.id == id }) else { window?.tell("Umbra can't find that snippet", "The link from the other app may be old."); return }
        guard let session else { edit(snippet); return }
        let place = Safety.line(session.title, most: 40)
        window?.choose(snippet.name, snippet.command, ["Copy", snippet.runs ? "Run in “\(place)”" : "Type in “\(place)”", "Cancel"]) { [weak self, weak session] in
            if $0 == 0 { self?.fill(snippet, yes: "Copy") { self?.window?.copy($0.command) } }
            guard $0 == 1, let self, let session, sessions[session.id] != nil else { return }
            focus(session.id)
            use(snippet, in: session)
        }
    }
    private func edit(_ snippet: Snippet) { window?.edit(snippet: snippet) }
}
