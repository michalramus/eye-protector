/// One field of a note; `value` is the raw HTML as stored in Anki.
public struct AnkiNoteField: Equatable, Sendable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// A note with its fields in the order Anki shows them.
public struct AnkiNote: Equatable, Sendable {
    public let noteId: Int
    public let modelName: String
    public let fields: [AnkiNoteField]

    public init(noteId: Int, modelName: String, fields: [AnkiNoteField]) {
        self.noteId = noteId
        self.modelName = modelName
        self.fields = fields
    }
}
