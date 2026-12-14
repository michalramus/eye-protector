import Observation

/// Edits the raw HTML fields of one card's note, then hands back the reloaded card.
@MainActor
@Observable
public final class CardEditModel {
    public enum Phase: Equatable {
        case loading
        case loadFailed
        case editing
        case saving
        case reloading
        case closed
    }

    /// One note field with the text being edited.
    public struct EditableField: Equatable, Identifiable {
        public let name: String
        public let savedText: String
        public var text: String
        public var id: String { name }
    }

    public private(set) var phase: Phase = .loading
    public var fields: [EditableField] = [] {
        didSet { isConfirmingDiscard = false }
    }
    public private(set) var errorMessage: String?
    /// True after a first cancel request with unsaved changes; the next one discards them.
    public private(set) var isConfirmingDiscard = false

    public var hasUnsavedChanges: Bool { fields.contains { $0.text != $0.savedText } }

    private let cardId: Int
    private let noteId: Int
    private let fetchNote: @Sendable (Int) async throws -> AnkiNote
    private let saveFields: @Sendable (Int, [String: String]) async throws -> Void
    private let reloadCard: @Sendable (Int) async throws -> AnkiCard
    private let onSaved: @MainActor (AnkiCard) -> Void
    private let onCancelled: @MainActor () -> Void

    public init(
        cardId: Int,
        noteId: Int,
        fetchNote: @escaping @Sendable (Int) async throws -> AnkiNote,
        saveFields: @escaping @Sendable (Int, [String: String]) async throws -> Void,
        reloadCard: @escaping @Sendable (Int) async throws -> AnkiCard,
        onSaved: @escaping @MainActor (AnkiCard) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        self.cardId = cardId
        self.noteId = noteId
        self.fetchNote = fetchNote
        self.saveFields = saveFields
        self.reloadCard = reloadCard
        self.onSaved = onSaved
        self.onCancelled = onCancelled
    }

    /// Fetches the note's current fields; also the retry after a failed load.
    public func load() async {
        guard phase == .loading || phase == .loadFailed else { return }
        phase = .loading
        errorMessage = nil
        do {
            let note = try await fetchNote(noteId)
            guard phase == .loading else { return }
            fields = note.fields.map { EditableField(name: $0.name, savedText: $0.value, text: $0.value) }
            phase = .editing
        } catch {
            guard phase == .loading else { return }
            errorMessage = Self.makeMessage(for: error)
            phase = .loadFailed
        }
    }

    /// Sends the changed fields, then reloads the card; on failure the edits stay.
    public func save() async {
        guard phase == .editing else { return }
        let changedFields = Dictionary(
            uniqueKeysWithValues: fields.filter { $0.text != $0.savedText }.map { ($0.name, $0.text) })
        guard !changedFields.isEmpty || hasSavedFields else {
            cancel()
            return
        }
        phase = .saving
        errorMessage = nil
        do {
            if !changedFields.isEmpty {
                try await saveFields(noteId, changedFields)
                fields = fields.map {
                    guard let sentText = changedFields[$0.name] else { return $0 }
                    return EditableField(name: $0.name, savedText: sentText, text: $0.text)
                }
                hasSavedFields = true
            }
            phase = .reloading
            let savedCard = try await reloadCard(cardId)
            // A cancel during the reload already closed the editor; the card still refreshes.
            phase = .closed
            onSaved(savedCard)
        } catch {
            guard phase != .closed else { return }
            errorMessage = Self.makeMessage(for: error)
            phase = .editing
        }
    }

    /// Cancels at once, or first asks to confirm when there are unsaved changes.
    public func requestCancel() {
        if hasUnsavedChanges && !isConfirmingDiscard && phase == .editing {
            isConfirmingDiscard = true
        } else {
            cancel()
        }
    }

    /// Closes without sending anything; ignored while a save is running.
    public func cancel() {
        guard phase != .saving, phase != .closed else { return }
        phase = .closed
        onCancelled()
    }

    /// True once Anki holds the edits, so a retry only has to reload the card.
    private var hasSavedFields = false

    private static func makeMessage(for error: Error) -> String {
        switch error as? AnkiError {
        case .transport: "Anki is not reachable. Your edits are kept."
        case .anki(let message): "Anki: \(message). Your edits are kept."
        default: "Could not talk to Anki. Your edits are kept."
        }
    }
}
