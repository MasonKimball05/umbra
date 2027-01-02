import SwiftUI
import UmbraCore

/// Which Claude Code session may use the terminal you were in.
struct ClaudePage: View {
    static let title = "Attach Claude"
    @EnvironmentObject var model: AppModel

    var body: some View {
        let theme = model.theme, workspace = model.workspace, claudes = workspace.claudes
        VStack(alignment: .leading, spacing: 14) {
            if let session = workspace.claudeTerminal {
                Text("Choose a Claude Code session to work with you in “\(session.title)”. It can read that terminal and recommend commands, and no other AI can. Umbra tells it so.").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true)
                if let words = session.attachedWords {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").foregroundStyle(theme.ai.color).accessibilityHidden(true)
                        Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if session.attached != nil { Button("Tell It Again") { workspace.tellAgain(session) }.quiet(theme).disabled(!session.canRelink).help("Send it the message again, with how this terminal is set now") }
                        Button("Relink") { workspace.relink(session) }.quiet(theme).disabled(!session.canRelink).help("Connect to it again and tell it how to use this terminal, if something's wrong")
                        Button("Detach") { session.stopSharing() }.quiet(theme).help("Claude can no longer read it. A command it started is interrupted.")
                    }.padding(12).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
                }
                HStack(spacing: 8) {
                    Text("Claude sessions open here").fontWeight(.semibold)
                    if claudes.isLooking { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Look Again") { claudes.look() }.quiet(theme).disabled(claudes.isLooking)
                }
                if let help = claudes.help {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(help.title).fontWeight(.semibold)
                        Text(verbatim: help.words).foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if claudes.setup == .missing {
                            let line = Umbra.connect(Bundle.main.executableURL!.deletingLastPathComponent())
                            HStack(spacing: 8) {
                                Text(verbatim: line).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button("Copy") { model.copy(line) }.main(theme)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(RoundedRectangle(cornerRadius: CGFloat(theme.layout.controlRadius)).fill(theme.chrome.color))
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(claudes.all) { row($0, session, theme) }
                        if claudes.all.isEmpty, !claudes.isLooking { Text("None is open on this computer. Start Claude Code in a terminal or in the Claude app, then press Look Again.").foregroundStyle(theme.muted.color).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
                    }
                }.frame(maxHeight: .infinity)
                HStack(spacing: 8) {
                    Button("Connect Claude Code…") { model.showSettings(.ai) }.quiet(theme).help("The line to run once, so that Claude Code can use Umbra")
                    Spacer()
                    if session.canShare { Button("Share with All AIs…") { workspace.askToShare(session) }.quiet(theme).help("Any AI on this computer that uses Umbra can read this terminal") }
                }
            } else { Text("That terminal is closed. Choose Attach Claude in another one.").foregroundStyle(theme.muted.color) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ one: ClaudeSession, _ session: Session, _ theme: Theme) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: one.name).lineLimit(1).foregroundStyle(one.canAttach ? theme.text.color : theme.muted.color)
                    Text(verbatim: one.words).font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if session.isAttached(to: one) { Text("Attached").foregroundStyle(theme.ai.color) }
                else if model.workspace.claudes.isInside(one, session) { Text("In this terminal").foregroundStyle(theme.muted.color) }
                else if one.canAttach { Button("Attach") { model.workspace.attach(one, to: session) }.main(theme).accessibilityLabel("Attach \(one.name)") }
            }.padding(.horizontal, 2).frame(height: 44)
            Rectangle().fill(theme.border.color).frame(height: 1)
        }
    }
}
