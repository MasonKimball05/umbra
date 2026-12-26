import AppKit
import UmbraCore

/// The icon you picked: in the Dock while Umbra runs, and on the app itself, as Get Info would put it there, for when it doesn't.
@MainActor enum Icon {
    static func picture(_ icon: AppIcon) -> NSImage? { Bundle.main.url(forResource: icon.rawValue, withExtension: "png", subdirectory: "icons").flatMap(NSImage.init(contentsOf:)) }

    static func show(_ icon: AppIcon) { NSApp.applicationIconImage = icon == .earthshine ? nil : picture(icon) }

    /// Only when you pick one, so an icon you've put on it yourself stays until then.
    static func keep(_ icon: AppIcon) { NSWorkspace.shared.setIcon(icon == .earthshine ? nil : picture(icon), forFile: Bundle.main.bundlePath) }

    /// A new version of the app comes without it.
    static func restore(_ icon: AppIcon) { if !FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Icon\r") { keep(icon) } }
}
