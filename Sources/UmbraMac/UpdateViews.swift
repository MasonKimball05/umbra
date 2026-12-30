import SwiftUI
import UmbraCore

/// One mark for how the update stands.
struct UpdateMark: View {
    let light: UpdateLight, theme: Theme
    var body: some View {
        Group {
            switch light {
            case .none: EmptyView()
            case .working: ProgressView().controlSize(.small).scaleEffect(0.8)
            case .new: picture("arrow.down.circle.fill", theme.accent)
            case .paused: picture("pause.circle.fill", theme.muted)
            case .yours: picture("arrow.clockwise.circle.fill", theme.accent)
            case .good: picture("checkmark.circle.fill", theme.ansi[2])
            case .bad: picture("exclamationmark.triangle.fill", theme.ansi[1])
            }
        }.frame(width: light == .none ? 0 : 18, height: 18).accessibilityHidden(true)
    }
    private func picture(_ name: String, _ color: RGB) -> some View { Image(systemName: name).font(.system(size: 14)).foregroundStyle(color.color) }
}

/// Download, Check, Restart: which are done, and which it's at.
struct UpdateSteps: View {
    let steps: [UpdateStep], theme: Theme
    var body: some View {
        HStack(spacing: 14) {
            ForEach(steps, id: \.title) { one in
                HStack(spacing: 5) {
                    switch one.state {
                    case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
                    case .working: Image(systemName: "circle.dotted.circle").foregroundStyle(theme.accent.color)
                    case .paused: Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
                    case .yours: Image(systemName: "circle.fill").foregroundStyle(theme.accent.color)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.ansi[2].color)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(theme.ansi[1].color)
                    }
                    Text(one.title).fontWeight([.waiting, .done].contains(one.state) ? .regular : .semibold).foregroundStyle(one.state == .waiting ? .secondary : .primary)
                }.accessibilityElement(children: .ignore).accessibilityLabel(one.spoken)
            }
        }.font(.system(size: 12)).lineLimit(1).fixedSize()
    }
}

/// Filled as far as it's got, or moving while that can't be told.
struct UpdateMeter: View {
    let fraction: Double?, theme: Theme
    var body: some View {
        Group { if let fraction { ProgressView(value: fraction) } else { ProgressView() } }.progressViewStyle(.linear).tint(theme.accent.color).accessibilityLabel("Update")
    }
}

/// All of it, in the update's window and in Settings, whose colors are the system's.
struct UpdateStatus: View {
    // Not the updater itself: it stays the same object, so nothing would be drawn again.
    @EnvironmentObject var model: AppModel
    var body: some View {
        let updater = model.workspace.updater, theme = model.theme
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) { UpdateMark(light: updater.light, theme: theme); Text(updater.headline).fontWeight(.semibold).monospacedDigit() }
            if updater.isMoving { UpdateMeter(fraction: updater.fraction, theme: theme) }
            if !updater.detail.isEmpty { Text(updater.detail).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
            if updater.hasBar { UpdateSteps(steps: updater.steps, theme: theme).padding(.top, 2) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Along the bottom of the window while an update you asked for is under way.
struct UpdateBar: View {
    @EnvironmentObject var model: AppModel
    let width: CGFloat
    var body: some View {
        let updater = model.workspace.updater, theme = model.theme
        HStack(spacing: 12) {
            HStack(spacing: 7) { UpdateMark(light: updater.light, theme: theme); Text(updater.headline).fontWeight(.medium).monospacedDigit().lineLimit(1).truncationMode(.tail) }.layoutPriority(1)
            if updater.isMoving { UpdateMeter(fraction: updater.fraction, theme: theme).frame(minWidth: 60, maxWidth: 150) }
            if updater.hasRoom(Int(width)) { Text(updater.brief).foregroundStyle(theme.muted.color).monospacedDigit().lineLimit(1).truncationMode(.tail) }
            Spacer(minLength: 0)
            if updater.hasRoomForSteps(Int(width)) { UpdateSteps(steps: updater.steps, theme: theme) }
            HStack(spacing: 6) {
                ForEach(updater.actions, id: \.title) { one in if one.isMain { Button(one.title, action: one.run).main(theme) } else { Button(one.title, action: one.run).quiet(theme) } }
                if !updater.hasTab { Button("Details") { updater.show() }.quiet(theme) }
                Button("Hide") { updater.hideBar() }.quiet(theme).help("The update carries on")
            }.fixedSize()
        }
        .font(.system(size: 12.5)).padding(.horizontal, 12).frame(height: 40).panel(theme)
        .help(updater.detail).accessibilityElement(children: .contain).accessibilityLabel("Umbra Update")
    }
}
