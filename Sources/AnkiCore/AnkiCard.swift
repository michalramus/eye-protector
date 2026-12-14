/// One card to review; `question` and `answer` are HTML, `css` styles both.
public struct AnkiCard: Equatable, Sendable, Decodable {
    public let cardId: Int
    public let question: String
    public let answer: String
    public let css: String
    public let deckName: String
    /// Id of the note the card belongs to; 0 when Anki did not say.
    public let noteId: Int

    private enum CodingKeys: String, CodingKey {
        case cardId, question, answer, css, deckName
        case noteId = "note"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cardId = try container.decode(Int.self, forKey: .cardId)
        question = try container.decode(String.self, forKey: .question)
        answer = try container.decode(String.self, forKey: .answer)
        css = try container.decode(String.self, forKey: .css)
        deckName = try container.decode(String.self, forKey: .deckName)
        noteId = try container.decodeIfPresent(Int.self, forKey: .noteId) ?? 0
    }

    public init(cardId: Int, question: String, answer: String, css: String, deckName: String, noteId: Int = 0) {
        self.cardId = cardId
        self.question = question
        self.answer = answer
        self.css = css
        self.deckName = deckName
        self.noteId = noteId
    }
}

/// A grade for one card; `ease` is 1 (Again) to 4 (Easy).
public struct AnkiAnswer: Equatable, Sendable {
    public let cardId: Int
    public let ease: Int

    public init(cardId: Int, ease: Int) {
        self.cardId = cardId
        self.ease = ease
    }
}
