import AppKit
import SwiftUI
import UmbraCore

/// The text of a file, kept while its tab is open so switching tabs keeps your place and what you can undo.
@MainActor final class TextPane: NSObject, NSTextViewDelegate {
    let scroller = NSTextView.scrollableTextView()
    var view: NSTextView { scroller.documentView as! NSTextView }
    private unowned let document: TextDocument
    private var reading = 0, styled = ""

    init(_ document: TextDocument) {
        self.document = document
        super.init()
        let view = view
        view.delegate = self
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        // It's code or settings as often as words, so nothing is corrected.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.setAccessibilityLabel(document.name)
        document.current = { [weak view] in view?.string ?? "" }
    }

    func update(_ theme: Theme, _ settings: Preferences) {
        let view = view
        if reading != document.reading {
            reading = document.reading
            view.string = document.text
            view.undoManager?.removeAllActions()
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
        // What's typed while it's saved is kept, and stays unsaved.
        view.isEditable = document.isOpen && !document.isLoading
        let now = "\(theme.name) \(settings.fontName) \(settings.fontSize)"
        guard now != styled else { return }
        styled = now
        let size = CGFloat(settings.fontSize)
        view.font = (settings.fontName.isEmpty ? nil : NSFont(name: settings.fontName, size: size)) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        view.textColor = theme.text.native
        view.backgroundColor = theme.background.native
        view.insertionPointColor = theme.accent.native
        view.selectedTextAttributes = [.backgroundColor: theme.selection.native, .foregroundColor: theme.text.native]
        scroller.drawsBackground = false
        scroller.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
    }

    func textDidChange(_ note: Notification) { document.edited() }
}

struct EditorView: View {
    @EnvironmentObject var model: AppModel
    let document: TextDocument

    var body: some View {
        let theme = model.theme
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(document.place.name): \(Path.parent(document.path))").font(.system(size: 11.5)).foregroundStyle(theme.muted.color).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                if document.isLoading || document.isSaving { ProgressView().controlSize(.small) }
                if document.isOpen {
                    Text(document.isSaving ? "Saving" : document.isEdited ? "Not saved" : "Saved").font(.system(size: 12)).foregroundStyle((document.isEdited ? theme.warning : theme.muted).color)
                    Button("Read Again") { document.reload() }.quiet(theme).disabled(document.isLoading || document.isSaving).help("Show the file as it is now")
                    Button("Save") { document.save() }.main(theme).disabled(!document.isEdited || document.isSaving).help(model.tip("Save", .saveFile))
                }
            }.padding(.leading, 14).padding(.trailing, 10).frame(height: 50)
            Rectangle().fill(theme.border.color).frame(height: 1)
            if let problem = document.problem {
                HStack { Text(problem).font(.system(size: 12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Spacer(); if !document.isOpen { Button("Try Again") { document.load() }.quiet(theme) } }
                    .padding(10).background(theme.warning.color.opacity(0.15))
            }
            if document.isOpen { Holder(pane: model.editor(document), theme: theme, settings: model.workspace.settings, reading: document.reading) } else { Spacer() }
        }.panel(theme)
    }

    private struct Holder: NSViewRepresentable {
        let pane: TextPane, theme: Theme, settings: Preferences, reading: Int
        func makeNSView(context: Context) -> NSScrollView { pane.scroller }
        func updateNSView(_ view: NSScrollView, context: Context) { pane.update(theme, settings) }
    }
}
