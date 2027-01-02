import SwiftUI
import UmbraCore

/// What an AI makes of this session, and its commands in order: behind you, now, and ahead.
struct NotesView: View {
    @EnvironmentObject var model: AppModel
    let session: Session
    @State private var opened: Set<String> = []

    var body: some View {
        let theme = model.theme, notes = session.notes
        let now = notes.steps.first { $0.status == .running }?.id ?? notes.steps.first { $0.status == .todo }?.id
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(session.suggestedBy != nil ? "From another app" : notes.author.isEmpty ? session.openedBy ?? "Notes" : "Notes from \(notes.author)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    IconButton(name: "sidebar.right", help: model.tip("Hide the notes", .notes)) { model.showsNotes = false }
                }
                if session.isShared { ModeSwitch(session: session) }
                if let words = session.attachedWords {
                    Text(words).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if session.attached?.told == .failed { Button("Tell It Again") { model.workspace.tellAgain(session) }.quiet(theme) }
                        Button("Relink") { model.workspace.relink(session) }.quiet(theme).disabled(!session.canRelink).help("Connect to it again and tell it how to use this terminal, if something's wrong")
                        if session.attached == nil { Button("Detach") { session.stopSharing() }.quiet(theme).help("Forget this Claude session here") }
                    }
                }
                if let source = session.suggestedSource { Text(source).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                Text(session.notesWords).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
            }.padding(.leading, 14).padding(.trailing, 10).padding(.top, 8).padding(.bottom, 12)
            Rectangle().fill(theme.border.color).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if notes.summary.isEmpty && notes.steps.isEmpty {
                        Text(session.emptyNotes).font(.system(size: 12.5)).foregroundStyle(theme.muted.color)
                    }
                    if !notes.summary.isEmpty { written(notes.summary, code: 12).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16) }
                    ForEach(Array(notes.steps.enumerated()), id: \.element.id) { index, step in
                        row(step, isNow: step.id == now, isLast: index == notes.steps.count - 1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        }.panel(theme)
    }

    private func isBehind(_ step: Step) -> Bool { ![.todo, .running].contains(step.status) }

    /// The line is lit as far as you've come.
    private func row(_ step: Step, isNow: Bool, isLast: Bool) -> some View {
        let theme = model.theme, isOpen = isNow || opened.contains(step.id)
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 3) {
                mark(step, isNow).frame(width: 16, height: 16)
                if !isLast { Capsule().fill((isBehind(step) ? theme.ai : theme.border).color).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 7) {
                if isOpen {
                    Text(step.command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
                    if let risk = step.risk { Label(risk, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.warning.color) }
                    if !step.why.isEmpty { written(step.why, code: 11.5).font(.system(size: 12)).foregroundStyle(theme.muted.color).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    HStack(spacing: 6) {
                        if step.status == .running { Text(step.byAI ? "Running, started by the AI" : "Running").font(.system(size: 12)).foregroundStyle(theme.ai.color) }
                        else if isNow { Button("Run") { run(step) }.main(theme) } else { Button(isBehind(step) ? "Run Again" : "Run") { run(step) }.quiet(theme) }
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(step.command, forType: .string) }.quiet(theme)
                        Spacer()
                        if step.status == .todo { Button("Skip") { session.setStatus(step: step.id, .skipped) }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(theme.muted.color).frame(height: 24).contentShape(Rectangle()) }
                    }
                } else {
                    Button { opened.insert(step.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(step.command).font(.system(size: 12, design: .monospaced)).foregroundStyle((isBehind(step) ? theme.muted : theme.text).color).strikethrough(step.status == .skipped).lineLimit(1)
                                if step.risk != nil, !isBehind(step) { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(theme.warning.color) }
                                Spacer(minLength: 0)
                            }
                            if !step.why.isEmpty { written(step.why, code: 11).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(2).multilineTextAlignment(.leading) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Show this step")
                }
            }.padding(.bottom, isLast ? 0 : 16)
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func mark(_ step: Step, _ isNow: Bool) -> some View {
        let theme = model.theme
        switch step.status {
        case .todo: Circle().strokeBorder((isNow ? theme.ai : theme.border.mixed(theme.muted, 0.5)).color, lineWidth: isNow ? 4 : 1.5).accessibilityLabel(isNow ? "Next" : "Later")
        case .running: ProgressView().controlSize(.mini).accessibilityLabel("Running")
        case .ran: Circle().fill((step.code ?? 0) == 0 ? theme.ai.color : theme.ansi[1].color).padding(3).help(step.ranWords).accessibilityLabel(step.ranWords)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(theme.ai.color).accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(theme.ansi[1].color).accessibilityLabel("Failed")
        case .skipped: Circle().strokeBorder(theme.border.color, lineWidth: 1.5).padding(3).accessibilityLabel("Skipped")
        }
    }

    private func run(_ step: Step) {
        do { try session.run(step: step.id) } catch Session.RunProblem.busy {
            model.confirm("Another program is running", "“\(step.command)” would be typed into it, not run by your shell.", yes: "Type It Anyway") { try? session.run(step: step.id, anyway: true) }
        } catch { model.tell("Umbra couldn't run that", error.localizedDescription) }
        model.focusTerminal()
    }
}
