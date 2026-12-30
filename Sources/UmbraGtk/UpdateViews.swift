import CGtk
import Foundation
import UmbraCore

/// How an update is going: along the bottom of the window, or taller in the update's own window and in Settings.
@MainActor final class UpdateStatus {
    let widget: Widget
    private let updater: Updater, isBar: Bool
    private let mark = gtk_image_new()!, spinner = gtk_spinner_new()!, headline = label("", "strong"), meter = gtk_progress_bar_new()!, steps = row(14), buttons = row(6)
    private let detail: Widget
    private var drawnSteps: [UpdateStep] = [], drawnButtons: [String] = [], isMoving = false, isGone = false

    init(_ updater: Updater, isBar: Bool) {
        (self.updater, self.isBar) = (updater, isBar)
        detail = label("", "muted", wraps: !isBar)
        let head = row(7, mark, spinner, headline)
        gtk_widget_set_valign(meter, GTK_ALIGN_CENTER)
        umbra_call(meter, "Update")
        if isBar {
            gtk_widget_set_size_request(meter, 150, -1)
            for part in [head, steps, buttons] { gtk_widget_set_valign(part, GTK_ALIGN_CENTER) }
            widget = styled(row(12, head, meter, grows(detail), steps, buttons), "panel", "update-bar")
        } else {
            widget = column(8, head, meter, detail, steps)
        }
        on(meter, "destroy") { [weak self] in self?.isGone = true }
    }

    /// `width` is the window's: a narrow one leaves parts of the bar out.
    func draw(width: Int = .max) {
        func show(_ part: Widget, _ now: Bool) { gtk_widget_set_visible(part, now ? 1 : 0) }
        let light = updater.light, fraction = updater.fraction
        let picture: (String, String)? = switch light {
        case .none, .working: nil
        case .new: ("software-update-available-symbolic", "accent")
        case .paused: ("media-playback-pause-symbolic", "muted")
        case .yours: ("view-refresh-symbolic", "accent")
        case .good: ("emblem-ok-symbolic", "good")
        case .bad: ("dialog-warning-symbolic", "bad")
        }
        for name in ["accent", "muted", "good", "bad"] { if name == picture?.1 { gtk_widget_add_css_class(mark, name) } else { gtk_widget_remove_css_class(mark, name) } }
        if let picture { gtk_image_set_from_icon_name(the(mark), picture.0) }
        show(mark, picture != nil)
        show(spinner, light == .working)
        gtk_spinner_set_spinning(the(spinner), light == .working ? 1 : 0)
        gtk_label_set_text(the(headline), updater.headline)
        gtk_label_set_text(the(detail), isBar ? updater.brief : updater.detail)
        // In the bar it also keeps the buttons at the far end, so it stays there without words.
        if isBar { if !updater.hasRoom(width) { gtk_label_set_text(the(detail), "") }; gtk_widget_set_tooltip_text(widget, updater.detail) } else { show(detail, !updater.detail.isEmpty) }
        show(meter, updater.isMoving)
        if let fraction { gtk_progress_bar_set_fraction(the(meter), fraction) }
        let moves = updater.isMoving && fraction == nil
        if moves, !isMoving { isMoving = true; move() } else { isMoving = moves }
        show(steps, updater.hasBar && updater.hasRoomForSteps(width))
        if updater.steps != drawnSteps {
            drawnSteps = updater.steps
            empty(steps)
            for one in drawnSteps {
                let (sign, kind) = switch one.state { case .waiting: ("○", "muted"); case .working: ("◉", "accent"); case .paused: ("◎", "muted"); case .yours: ("●", "accent"); case .done: ("✓", "good"); case .failed: ("✕", "bad") }
                let words = label(one.title, "detail", [.waiting].contains(one.state) ? "muted" : "step")
                umbra_call(words, one.spoken)
                add(row(5, label(sign, "detail", kind), words), to: steps)
            }
        }
        guard isBar else { return }
        let actions = updater.actions, titles = actions.map(\.title) + (updater.hasTab ? ["tab"] : [])
        // Only when they change, so one isn't replaced as you press it.
        guard titles != drawnButtons else { return }
        drawnButtons = titles
        empty(buttons)
        // By name: what it does is looked up when it's pressed.
        for one in actions { add(button(one.title, one.isMain ? "main" : "plain", "compact") { [updater] in updater.actions.first { $0.title == one.title }?.run() }, to: buttons) }
        if !updater.hasTab { add(button("Details", "plain", "compact") { [updater] in updater.show() }, to: buttons) }
        let hide = button("Hide", "plain", "compact") { [updater] in updater.hideBar() }
        gtk_widget_set_tooltip_text(hide, "The update carries on")
        add(hide, to: buttons)
    }

    /// Back and forth, while there's no telling how far it is.
    private func move() {
        guard isMoving, !isGone else { return }
        gtk_progress_bar_pulse(the(meter))
        Main.after(0.12) { [weak self] in self?.move() }
    }
}
