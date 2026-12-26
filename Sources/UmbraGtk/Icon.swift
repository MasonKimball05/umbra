import CGtk
import Foundation
import UmbraCore

/// The icon you picked. The desktop takes an app's icon from your own icon folder first, so that's where it goes.
@MainActor enum Icon {
    /// Beside the app when installed, and in the project while it's being built.
    private static let folder: URL? = {
        let me = URL(fileURLWithPath: (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0]).deletingLastPathComponent()
        var places = [me.deletingLastPathComponent().appendingPathComponent("share/umbra/icons")], up = me
        for _ in 0..<5 { places.append(up.appendingPathComponent("Resources/icons")); up.deleteLastPathComponent() }
        return places.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("earthshine.png").path) }
    }()

    static func file(_ icon: AppIcon) -> String? { folder?.appendingPathComponent(icon.rawValue + ".png").path }

    static func keep(_ icon: AppIcon) throws {
        guard let file = file(icon) else { throw CocoaError(.fileNoSuchFile) }
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        let theme = base.appendingPathComponent("icons/hicolor"), apps = theme.appendingPathComponent("512x512/apps")
        let mine = apps.appendingPathComponent("com.masonkimball.Umbra.png")
        if icon == .earthshine {
            // The app comes with this one.
            if FileManager.default.fileExists(atPath: mine.path) { try FileManager.default.removeItem(at: mine) }
        } else {
            try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
            try Data(contentsOf: URL(fileURLWithPath: file)).write(to: mine, options: .atomic)
        }
        // How the desktop hears that there's something new in it.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: theme.path)
    }
}
