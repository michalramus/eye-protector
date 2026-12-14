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

            if let errorMessage = editor.errorMessage {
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
                        ForEach($editor.fields) { $field in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(field.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.secondary)
                                HtmlTextEditor(text: $field.text, onCancel: editor.cancel)
                                    .frame(height: 110)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .disabled(editor.phase == .saving)
            }

            HStack(spacing: 12) {
                Button("Cancel", action: editor.cancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(editor.phase == .saving)
                Button(editor.phase == .saving ? "Saving…" : "Save") {
                    Task { await editor.save() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(editor.phase != .editing)
                // Second shortcut for the same action.
                Button("Save") { Task { await editor.save() } }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(editor.phase != .editing)
                    .frame(width: 0, height: 0)
                    .opacity(0)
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
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        let textView = CancelAwareTextView(frame: .zero)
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
        textView.delegate = context.coordinator
        textView.onCancel = onCancel
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? CancelAwareTextView else { return }
        textView.onCancel = onCancel
        if textView.string != text { textView.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}

/// Esc cancels the edit instead of opening AppKit's word completion.
private final class CancelAwareTextView: NSTextView {
    var onCancel: () -> Void = {}

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }
}
