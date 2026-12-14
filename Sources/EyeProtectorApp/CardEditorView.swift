import AnkiCore
import AppKit
import SwiftUI

/// Edits the raw HTML of the current card's note fields, with Save and Cancel.
struct CardEditorView: View {
    @Bindable var editor: CardEditModel

    var body: some View {
        VStack(spacing: 16) {
            Text("Edit note")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)

            if editor.isConfirmingDiscard {
                Text("Discard changes? Press Esc again.")
                    .font(.system(size: 14))
                    .foregroundStyle(.yellow)
            } else if let errorMessage = editor.errorMessage {
                Text(errorMessage)
                    .font(.system(size: 14))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }

            switch editor.phase {
            case .loading:
                ProgressView()
            case .loadFailed:
                Button("Retry") { Task { await editor.load() } }
            case .editing, .saving, .reloading, .closed:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array($editor.fields.enumerated()), id: \.element.id) { fieldIndex, $field in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(field.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                HtmlTextEditor(
                                    text: $field.text,
                                    isEditable: editor.phase == .editing,
                                    isFocusedOnOpen: fieldIndex == 0,
                                    onSave: { Task { await editor.save() } },
                                    onCancel: editor.requestCancel
                                )
                                .frame(height: 110)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Button(editor.isConfirmingDiscard ? "Discard" : "Cancel", action: editor.requestCancel)
                    // While editing, Esc goes through the text view so an active input method keeps it.
                    .keyboardShortcut(editor.phase == .editing ? nil : .cancelAction)
                    .disabled(editor.phase == .saving)
                // Cmd+S is handled by the text view, which has the focus while editing.
                Button(editor.phase == .editing ? "Save" : "Saving…") {
                    Task { await editor.save() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(editor.phase != .editing)
            }
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: 900)
        .task { await editor.load() }
    }
}

/// A plain-text view for raw HTML: monospaced, no smart quotes or dashes, accepts paste.
private struct HtmlTextEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let isFocusedOnOpen: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        let textView = HtmlNSTextView(frame: .zero)
        scrollView.documentView = textView
        textView.textContainer?.widthTracksTextView = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.string = text
        context.coordinator.lastTextSentUp = text
        textView.delegate = context.coordinator
        textView.isFocusedOnOpen = isFocusedOnOpen
        textView.onSave = onSave
        textView.onCancel = onCancel
        textView.isEditable = isEditable
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? HtmlNSTextView else { return }
        textView.onSave = onSave
        textView.onCancel = onCancel
        textView.isEditable = isEditable
        // Text typed in the view comes back through the binding and must not be written again.
        guard text != textView.string, text != context.coordinator.lastTextSentUp else { return }
        let keptSelection = textView.selectedRange()
        textView.string = text
        context.coordinator.lastTextSentUp = text
        let textLength = (text as NSString).length
        let keptLocation = min(keptSelection.location, textLength)
        textView.setSelectedRange(NSRange(location: keptLocation, length: min(keptSelection.length, textLength - keptLocation)))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var text: Binding<String>
        var lastTextSentUp = ""

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            lastTextSentUp = textView.string
            text.wrappedValue = textView.string
        }
    }
}

/// The HTML field view: takes focus when it opens, Tab moves between fields, Esc and Cmd+S act on the edit.
private final class HtmlNSTextView: NSTextView {
    var isFocusedOnOpen = false
    var onSave: () -> Void = {}
    var onCancel: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard isFocusedOnOpen, window != nil else { return }
        // The overlay window must be key for the text view to receive keys.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeKey()
            window.makeFirstResponder(self)
        }
    }

    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func cancelOperation(_ sender: Any?) {
        // Esc during an input method composition belongs to the input method.
        guard !hasMarkedText() else { return }
        onCancel()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let heldModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if heldModifiers == .command, event.charactersIgnoringModifiers == "s", !hasMarkedText() {
            onSave()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
