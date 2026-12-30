import AppKit
import Carbon.HIToolbox
import SwiftUI
import UmbraCore

/// A key that works in every app. Carbon still has the only way that needs no permission.
@MainActor final class HotKey {
    nonisolated(unsafe) private var key: EventHotKeyRef?
    nonisolated(unsafe) private var handler: EventHandlerRef?
    private let pressed: @MainActor () -> Void

    /// nil if another app has it.
    init?(_ choice: DropDownKey, pressed: @escaping @MainActor () -> Void) {
        self.pressed = pressed
        let (code, keys): (Int, Int) = switch choice {
        case .off: (0, 0)
        case .optionGrave: (kVK_ANSI_Grave, optionKey)
        case .controlGrave: (kVK_ANSI_Grave, controlKey)
        case .controlOptionT: (kVK_ANSI_T, controlKey | optionKey)
        case .f12: (kVK_F12, 0)
        }
        guard choice != .off else { return nil }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // It's the only one Umbra has, and Carbon calls on the main thread.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            MainActor.assumeIsolated { Unmanaged<HotKey>.fromOpaque(me!).takeUnretainedValue().pressed() }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard RegisterEventHotKey(UInt32(code), UInt32(keys), EventHotKeyID(signature: OSType(0x554D_4252), id: 1), GetApplicationEventTarget(), 0, &key) == noErr else { return nil }
    }

    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// The terminal that comes down over whatever you're doing, on the screen with the pointer. Your other app stays active.
@MainActor final class DropDown {
    final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private unowned let model: AppModel
    private var panel: Panel?
    init(_ model: AppModel) { self.model = model }

    var isShown: Bool { panel?.isVisible == true }
    var isInFront: Bool { isShown && panel?.isKeyWindow == true }

    func toggle() { if isInFront { hide() } else { show() } }

    func show() {
        let session = model.workspace.dropDownSession(), panel = panel ?? make()
        self.panel = panel
        let wasShown = panel.isVisible
        panel.contentView = NSHostingView(rootView: DropDownView(session: session).environmentObject(model))
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let room = screen?.visibleFrame, !wasShown {
            let height = max(260, (room.height * 0.45).rounded()), place = NSRect(x: room.minX, y: room.maxY - height, width: room.width, height: height)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.setFrame(place, display: true) } else {
                panel.setFrame(place.offsetBy(dx: 0, dy: 40), display: true)
                panel.alphaValue = 0
                NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().setFrame(place, display: true); panel.animator().alphaValue = 1 }
                // Never left unseen, as when the screen was off meanwhile.
                Main.after(0.3) { [weak self] in if self?.isShown == true, panel.alphaValue < 1 { panel.setFrame(place, display: true); panel.alphaValue = 1 } }
            }
        }
        panel.makeKeyAndOrderFront(nil)
        model.workspace.looked()
        Main.after(0.05) { [weak self] in if let self, isShown { panel.makeFirstResponder(model.view(session).terminal) } }
    }

    func hide() {
        panel?.orderOut(nil)
        // Moved to a tab, or ended: left here, it would take the terminal back from the window.
        Main.run { [weak self] in if let self, model.workspace.dropDown == nil { panel?.contentView = nil } }
    }

    private func make() -> Panel {
        let new = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        new.title = "Drop-Down Terminal"
        new.isReleasedWhenClosed = false
        new.hidesOnDeactivate = false
        new.level = .floating
        // Also over an app that fills the screen.
        new.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        new.isOpaque = false
        new.backgroundColor = .clear
        new.hasShadow = true
        return new
    }
}

private struct DropDownView: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    var body: some View {
        let theme = model.theme, key = model.workspace.settings.dropDownKey, shape = UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
        VStack(spacing: 0) {
            TerminalFrame.Holder(pane: model.view(session)) {}
            HStack(spacing: 8) {
                Text("Drop-Down Terminal").foregroundStyle(theme.muted.color)
                Spacer()
                Button("Move to a Tab") { model.workspace.moveDropDownToTab() }.quiet(theme).help("Keep it in Umbra's window")
                Button(key == .off ? "Hide" : "Hide (\(key.name))") { model.showDropDown(false) }.quiet(theme).help("It goes on running")
            }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 38).background(theme.chrome.color)
        }
        .background(theme.background.color).foregroundStyle(theme.text.color).clipShape(shape).overlay(shape.strokeBorder(theme.border.color).allowsHitTesting(false))
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }
}
