import Foundation

/// A tab as it's kept: where each of its terminals is, not what's in them.
struct SavedTab: Codable, Equatable, Sendable {
    indirect enum Node: Codable, Equatable, Sendable {
        /// Where, your name for it, and tmux's name for one that lasts.
        case one(Session.Place, String, String? = nil)
        case two(Axis, Node, Node)

        var all: [(place: Session.Place, title: String)] { switch self { case .one(let place, let title, _): [(place, title)]; case .two(_, let a, let b): a.all + b.all } }
        /// New terminals, not the same ones again.
        var fresh: Node { switch self { case .one(let place, let title, _): .one(place, title); case .two(let axis, let a, let b): .two(axis, a.fresh, b.fresh) } }
    }
    var root: Node
}

/// Tabs you open together. In the window it's called a workspace.
public struct TabSet: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    var tabs: [SavedTab]

    var targets: [SSHTarget] { tabs.flatMap(\.root.all).compactMap { if case .ssh(let target, _, _) = $0.place { target } else { nil } } }

    /// What its terminals run after signing in, as you set them up.
    var commands: [String] { tabs.flatMap(\.root.all).compactMap { if case .ssh(_, _, let command) = $0.place, !command.isEmpty { command } else { nil } } }

    /// "3 tabs: mini, umbra, Work"
    public var words: String {
        let names = tabs.map { tab in
            let first = tab.root.all[0]
            if !first.title.isEmpty { return first.title }
            switch first.place {
            case .ssh(_, let name, _): return name
            case .local(let folder): return folder.map { $0 == Folder.home ? "Home" : Path.name($0) } ?? "Home"
            }
        }
        return "\(tabs.count) tab\(tabs.count == 1 ? "" : "s"): \(names.joined(separator: ", "))"
    }
}
