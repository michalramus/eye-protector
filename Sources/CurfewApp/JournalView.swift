import CurfewCore
import SwiftUI

/// Entry list on the left, name and text of the open entry on the right.
struct JournalView: View {
    @ObservedObject var model: JournalModel
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Journal")
                    .font(.system(size: 20, weight: .light))
                Spacer()
                Button("Close", action: model.close)
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    Button("New entry", action: model.createEntry)
                    List(model.entries, id: \.url, selection: selectedUrl) { entry in
                        Text(entry.name).lineLimit(1)
                    }
                    .scrollContentBackground(.hidden)
                }
                .frame(width: 260)

                editor
            }

            if let note = model.note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: 900, maxHeight: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: model.nameFocusRequest) {
            isNameFocused = true
            moveCursorToEnd()
        }
        .onChange(of: isNameFocused) {
            if !isNameFocused { model.commitName() }
        }
    }

    @ViewBuilder
    private var editor: some View {
        if model.draft.entry != nil {
            VStack(spacing: 8) {
                TextField("Name", text: $model.nameText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isNameFocused)
                    .onSubmit { model.commitName() }
                TextEditor(text: draftText)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
            }
        } else {
            Text("Select an entry or start a new one.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var selectedUrl: Binding<URL?> {
        Binding(
            get: { model.draft.entry?.url },
            set: { nextUrl in
                if let entry = model.entries.first(where: { $0.url == nextUrl }) {
                    model.select(entry)
                }
            }
        )
    }

    private var draftText: Binding<String> {
        Binding(get: { model.draft.text }, set: { model.updateText($0) })
    }

    /// Focusing a field selects all of it, so the cursor is moved after.
    private func moveCursorToEnd() {
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        }
    }
}

/// The shield's own content with a Journal button, or the journal in its place.
struct JournalSwitch<Content: View>: View {
    @ObservedObject var model: JournalModel
    @ViewBuilder var content: Content

    var body: some View {
        if model.isOpen {
            JournalView(model: model)
        } else {
            VStack(spacing: 22) {
                content
                Button("Journal", action: model.open)
            }
        }
    }
}
