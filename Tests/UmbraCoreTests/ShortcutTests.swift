import Foundation
import Testing
@testable import UmbraCore

@Suite struct ShortcutTests {
    @Test func usualOnesDontClash() {
        var seen: [Keys: Shortcut] = [:]
        for one in Shortcut.here {
            guard let keys = one.usual else { continue }
            #expect(seen.updateValue(one, forKey: keys) == nil, "\(one)")
            #expect(Preferences().problem(with: keys, for: one) == nil && Preferences().keys(for: one) == keys && !Preferences().isChanged(one), "\(one)")
        }
        #expect(seen.count > 30 && !Shortcut.fixed.contains { $0.keys.contains { Keys($0) == nil } })
        #expect(Set(Shortcut.here.map(\.title)).count == Shortcut.here.count)
    }

    @Test func keysAsWords() throws {
        for text in ["ctrl+alt+shift+cmd+t", "cmd+plus", "ctrl+-", "f12", "ctrl+pageup", "cmd+`"] { #expect(Keys(text)?.text == text) }
        #expect(Keys([.control, .shift], "=") == Keys(.control, "+") && Keys(.command, "T") == Keys("cmd+t"))
        for bad in ["", " ", "\r", "\u{1b}", "\u{7f}", "\t", "f13", "return", "\u{F700}"] { #expect(Keys(.control, bad) == nil, "\(bad.debugDescription)") }
        #expect(Keys("oops+t") == nil && Keys("") == nil)
        #if os(macOS)
        #expect(Keys("shift+cmd+t")?.title == "⇧⌘T" && Keys("alt+cmd+left")?.title == "⌥⌘←" && Preferences().tip("New tab", .newTab) == "New tab (⌘T)")
        #else
        #expect(Keys("ctrl+shift+t")?.title == "Ctrl+Shift+T" && Keys("ctrl+plus")?.title == "Ctrl++" && Preferences().tip("New tab", .newTab) == "New tab (Ctrl+Shift+T)")
        #endif
    }

    @Test func terminalsKeepTheirKeys() {
        let settings = Preferences()
        for text in ["t", "shift+t", "ctrl+c", "ctrl+r", "alt+b", "up", "ctrl+left", "shift+pageup"] { #expect(settings.problem(with: Keys(text)!, for: .newTab) != nil, "\(text)") }
        #if os(macOS)
        let free = ["cmd+j", "ctrl+alt+cmd+x", "f5"], fixed = ["cmd+q", "cmd+c", "cmd+3", "ctrl+cmd+f"]
        #else
        let free = ["ctrl+shift+x", "ctrl+alt+x", "f5", "ctrl+."], fixed = ["ctrl+shift+c", "alt+3", "ctrl+f"]
        #expect(settings.problem(with: Keys("ctrl+t")!, for: .saveFile) == nil && settings.problem(with: Keys("ctrl+shift+cmd+t")!, for: .newTab) != nil)
        #endif
        for text in free { #expect(settings.problem(with: Keys(text)!, for: .newTab) == nil, "\(text)") }
        for text in fixed { #expect(settings.problem(with: Keys(text)!, for: .newTab)?.contains("always") == true, "\(text)") }
        #if os(macOS)
        var one = settings
        one.set(Keys("f12"), for: .notes)
        #expect(one.keys(for: .notes) == Keys("f12"))
        one.dropDownKey = .f12
        #expect(one.keys(for: .notes) == Shortcut.notes.usual && one.problem(with: Keys("f12")!, for: .files) != nil)
        #endif
    }

    @Test func keptAcrossComputers() throws {
        var one = Preferences()
        one.set(Keys("f5"), for: .newTab)
        one.set(nil, for: .find)
        one.shortcuts["elsewhere.newTab"] = "f7"
        let back = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(one))
        #expect(back == one && back.keys(for: .newTab) == Keys("f5") && back.keys(for: .find) == nil && back.tip("Find", .find) == "Find")
        // Nonsense in the file does no harm, and the usual keys come back.
        one.shortcuts[Shortcut.newTab.id] = "t"
        one.shortcuts[Shortcut.files.id] = "what"
        #expect(one.keys(for: .newTab) == Shortcut.newTab.usual && one.keys(for: .files) == Shortcut.files.usual)
        one.forgetShortcuts()
        #expect(one.shortcuts == ["elsewhere.newTab": "f7"])
        // Yours comes before the usual one of something else.
        one.shortcuts[Shortcut.notes.id] = Shortcut.palette.usual!.text
        #expect(one.keys(for: .palette) == nil && one.shortcut(on: Shortcut.palette.usual!) == .notes)
    }
}

extension WorkspaceTests {
    @Test func changingShortcuts() {
        let workspace = Workspace(), window = FakeWindow(), picker = workspace.shortcuts
        workspace.window = window
        workspace.settings = Preferences()
        picker.press(Keys("f5"))
        #expect(workspace.settings == Preferences())
        picker.start(.newTab)
        picker.press(nil)
        #expect(picker.problem != nil && picker.picking == .newTab)
        picker.press(Keys("t"))
        #expect(picker.problem != nil && !picker.words.isEmpty)
        // Something else's: only when you say so, and that one is left with none.
        let taken = Shortcut.splitSide.usual!
        picker.press(taken)
        #expect(picker.wanted == taken && picker.problem == nil && picker.words.contains("Split Side by Side") && workspace.settings == Preferences())
        picker.cancel()
        #expect(picker.picking == nil && workspace.settings == Preferences())
        picker.start(.newTab)
        #expect(!picker.answer())
        picker.press(taken)
        #expect(picker.answer())
        #expect(picker.picking == nil && workspace.settings.keys(for: .newTab) == taken && workspace.settings.keys(for: .splitSide) == nil && picker.canReset)
        // Its usual keys are taken now, so it asks.
        picker.useUsual(.splitSide)
        #expect(picker.wanted == taken)
        picker.take()
        #expect(workspace.settings.keys(for: .splitSide) == taken && workspace.settings.keys(for: .newTab) == nil)
        picker.useUsual(.newTab)
        #expect(workspace.settings == Preferences() && !picker.canReset)
        picker.start(.find)
        picker.useNone()
        #expect(workspace.settings.keys(for: .find) == nil)
        picker.reset()
        #expect(window.asked == ["Reset every shortcut?"] && workspace.settings == Preferences())
    }

    @Test func searchSaysTheKeys() throws {
        let workspace = Workspace()
        func keys(_ title: String) -> String? { workspace.actions(title).first { $0.title == title }?.keys }
        try workspace.save(Snippet(name: "Clear", command: "clear"))
        #expect(keys("New Tab") == Shortcut.newTab.usual?.title && keys("Find in Terminal") == Shortcut.find.usual?.title && keys("Check for Updates") == "")
        // A name of yours isn't Umbra's own.
        #expect(keys("Clear") == "")
        workspace.settings.set(Keys("f7"), for: .newTab)
        #expect(keys("New Tab") == "F7")
        for title in ["Browse Files", "All Terminals", "Command History", "Settings", "Web Apps on Your Devices", "Run a Snippet on Several Devices", "New Host"] { #expect(keys(title)?.isEmpty == false, "\(title)") }
    }
}
