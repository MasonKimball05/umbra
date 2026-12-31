import AppKit
import SwiftTerm
import SwiftUI
import UmbraCore
@preconcurrency import UserNotifications

/// What macOS shows while you're elsewhere. It asks you once, before the first. Its answers come on other threads.
@MainActor final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    private let pressed: (String) -> Void
    // Only a real app has one; it stops a bare program.
    private let center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil

    init(pressed: @escaping (String) -> Void) {
        self.pressed = pressed
        super.init()
        center?.delegate = self
        // Last time's terminals are gone.
        center?.removeAllDeliveredNotifications()
    }

    func show(_ notice: Notice) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.words
        content.sound = .default
        let request = UNNotificationRequest(identifier: notice.session, content: content, trigger: nil)
        center.requestAuthorization(options: [.alert, .sound]) { @Sendable isAllowed, _ in if isAllowed { UNUserNotificationCenter.current().add(request) } }
    }

    /// nil when you haven't been asked yet.
    func permission(asks: Bool, then: @escaping @MainActor @Sendable (Bool?) -> Void) {
        guard let center else { return }
        center.getNotificationSettings { @Sendable now in
            let state = now.authorizationStatus
            if state != .notDetermined { return Main.run { then(state != .denied) } }
            guard asks else { return Main.run { then(nil) } }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable isAllowed, _ in Main.run { then(isAllowed) } }
        }
    }

    func forget(_ session: String) { center?.removeDeliveredNotifications(withIdentifiers: [session]) }

    /// Also while Umbra is in front, on another tab.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .sound]) }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let session = response.notification.request.identifier
        Task { @MainActor in pressed(session) }
        done()
    }
}

/// Why a tab wants you: in words, or as a dot where there's no room.
struct AttentionMark: View {
    let attention: Attention, theme: Theme
    var isShort = false
    private var color: RGB { switch attention { case .finished: theme.ansi[2]; case .failed: theme.ansi[1]; case .waiting: theme.warning } }
    var body: some View {
        if isShort { Circle().fill(color.color).frame(width: 7, height: 7).help(attention.words) } else {
            Text(attention.words).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(color.color).lineLimit(1).fixedSize()
                .padding(.horizontal, 6).frame(height: 17).background(Capsule().fill(color.color.opacity(0.17)))
        }
    }
}

/// The strip left of a terminal, with a tick or a cross beside each finished command.
final class CommandMargin: NSView, NSViewToolTipOwner {
    static let width: CGFloat = 18
    let marks = CommandMarks()
    weak var pane: TerminalPane?
    var good = NSColor.systemGreen, bad = NSColor.systemRed
    private var shown: [(place: NSRect, tip: String)] = []

    override var isFlipped: Bool { true }
    // Only the marks themselves are in the way of a click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirty: NSRect) {
        guard let pane, let (top, height, count) = pane.lines else { return }
        let now = marks.shown(top..<top + count, in: pane).map { entry in (entry, NSRect(x: 5, y: pane.terminal.frame.minY + CGFloat(entry.row - top) * height + (height - 8) / 2, width: 8, height: 8)) }
        for (entry, place) in now {
            let path = NSBezierPath(), isBad = entry.code.map { $0 != 0 } ?? false
            (path.lineWidth, path.lineCapStyle, path.lineJoinStyle) = (1.6, .round, .round)
            func line(_ points: [(CGFloat, CGFloat)]) { for (index, point) in points.enumerated() { let at = NSPoint(x: place.minX + point.0, y: place.minY + point.1); index == 0 ? path.move(to: at) : path.line(to: at) } }
            if isBad { line([(1, 1), (7, 7)]); line([(7, 1), (1, 7)]) } else { line([(0.5, 4.5), (3, 7), (7.5, 1.5)]) }
            (isBad ? bad : good).setStroke()
            path.stroke()
        }
        let next = now.map { (place: $0.1, tip: $0.0.tip) }
        guard !next.elementsEqual(shown, by: ==) else { return }
        shown = next
        // Not while drawing.
        Main.after(0) { [weak self] in
            guard let self else { return }
            removeAllToolTips()
            for one in shown { addToolTip(one.place.insetBy(dx: -4, dy: -4), owner: self, userData: nil) }
        }
    }

    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated { shown.first { $0.place.insetBy(dx: -5, dy: -5).contains(point) }?.tip ?? "" }
    }
}

extension TerminalPane: TerminalRows {
    private func look(_ part: TerminalContentRegion) -> TerminalContentSnapshot? { terminal.terminalContentSnapshot(region: part, buffer: .normal) }

    var columns: Int { terminal.terminalDimensions.cols }
    func text(_ row: Int) -> String { look(.rows(row..<row + 1))?.rows.first?.text ?? "" }
    var all: (first: Int, lines: [String]) { look(.all).map { ($0.capturedRange.lowerBound, $0.rows.map(\.text)) } ?? (0, []) }

    /// The first line in sight, how tall lines are, and how many there are.
    var lines: (top: Int, height: CGFloat, count: Int)? {
        // At the end, as it mostly is, there's nothing to copy.
        guard let now = look(terminal.scrollPosition == 1 || !terminal.canScroll ? .rows(0..<0) : .viewport), !now.inputState.isAlternateBuffer, now.dimensions.rows > 0 else { return nil }
        return (terminal.scrollPosition == 1 || !terminal.canScroll ? now.liveTopRow : now.capturedRange.lowerBound, terminal.getOptimalFrameSize().height / CGFloat(now.dimensions.rows), now.dimensions.rows)
    }

    /// The file named at this point in the window, in Perihelion. A long line goes on in the rows below.
    func openFile(at point: NSPoint) {
        guard let workspace else { return }
        let place = convert(point, from: nil), size = terminal.getOptimalFrameSize(), grid = terminal.terminalDimensions
        // The size has room for a scroll bar where the system always shows one.
        let bar = terminal.subviews.lazy.compactMap { $0 as? NSScroller }.first { !$0.isHidden && $0.scrollerStyle == .legacy }?.frame.width ?? 0
        guard grid.cols > 0, grid.rows > 0, let screen = terminal.terminalContentSnapshot(region: .viewport, buffer: .active) else { return }
        let row = Int((place.y - terminal.frame.minY) / (size.height / CGFloat(grid.rows))), column = Int((place.x - terminal.frame.minX) / ((size.width - bar) / CGFloat(grid.cols)))
        guard screen.rows.indices.contains(row), column >= 0 else { return }
        var first = row, last = row
        while first > 0, screen.rows[first].isWrapped { first -= 1 }
        while last + 1 < screen.rows.count, screen.rows[last + 1].isWrapped { last += 1 }
        var line = "", at: Int?
        for index in first...last {
            var cell = 0
            for one in screen.rows[index].cells {
                if index == row, cell == column { at = line.count - (one.width == 0 ? 1 : 0) }
                if one.width > 0 { line += one.text.isEmpty || one.text == "\0" ? " " : one.text }
                cell += 1
            }
        }
        if let at { workspace.openFile(in: line, at: at, of: session) }
    }

    func heed(_ mark: CommandMark) {
        guard let now = look(.rows(0..<0)), !now.inputState.isAlternateBuffer else { return }
        margin.marks.heed(mark, at: now.cursorRow, in: self)
        margin.needsDisplay = true
    }

    func jump(_ step: Int) {
        guard let top = lines?.top else { return }
        let first = top - terminal.terminalStateSnapshot().viewportRow
        terminal.scrollTo(row: margin.marks.next(step, from: top, in: self).map { $0 - first } ?? 1 << 30)
        margin.needsDisplay = true
    }

    /// Once it has stopped changing size.
    func refit() {
        refits += 1
        let now = refits
        Main.after(0.25) { [weak self] in
            guard let self, refits == now else { return }
            margin.marks.refit(in: self)
            margin.needsDisplay = true
        }
    }
}
