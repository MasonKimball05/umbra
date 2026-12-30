#if os(macOS)
import Foundation

/// Puts Umbra in Applications, when it was opened where it was downloaded.
public enum Mover {
    static let id = "com.masonkimball.Umbra"

    public static func isNeeded(_ app: URL = Bundle.main.bundleURL, home: String = Folder.home) -> Bool {
        app.pathExtension == "app" && !Umbra.isDev && ![home + "/Applications/", "/Applications/"].contains { app.path.hasPrefix($0) }
    }

    /// Copies it there. An older one goes to the Trash, and any other app of that name is left alone.
    static func move(_ app: URL, to folder: URL, isOpen: (URL) -> Bool, trash: (URL) throws -> Void) throws -> URL {
        let files = FileManager.default, place = folder.appendingPathComponent("Umbra.app"), new = folder.appendingPathComponent(".Umbra-\(UUID().uuidString).app")
        guard files.isWritableFile(atPath: folder.path) else { throw Problem("You can't add apps to that folder. Drag Umbra into Applications in Finder, which asks for a password.") }
        let isThere = files.fileExists(atPath: place.path)
        if isThere {
            // From the file, as macOS can remember an app that was there before.
            guard NSDictionary(contentsOf: place.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String == id else { throw Problem("Another app named Umbra is in Applications, so it was left alone.") }
            guard !isOpen(place) else { throw Problem("The Umbra in Applications is open. Quit it, then try again.") }
        }
        defer { try? files.removeItem(at: new) }
        try files.copyItem(at: app, to: new)
        // You've opened it already, so macOS has checked it. With this left on, it would run from a hidden place and couldn't update itself.
        _ = try? Command.run(["/usr/bin/xattr", "-dr", "com.apple.quarantine", new.path], seconds: 30)
        if isThere { try trash(place) }
        try files.moveItem(at: new, to: place)
        return place
    }

    /// Then this one quits, and the one in Applications opens.
    @MainActor public static func move(isOpen: @escaping (URL) -> Bool) throws {
        let place = try move(Bundle.main.bundleURL, to: URL(fileURLWithPath: "/Applications"), isOpen: isOpen) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
        Updates.leave(["/bin/sh", "-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$1""#, String(ProcessInfo.processInfo.processIdentifier), place.path])
    }
}
#endif
