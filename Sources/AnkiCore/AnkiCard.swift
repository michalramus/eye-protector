/// One card to review; `question` and `answer` are HTML, `css` styles both.
public struct AnkiCard: Equatable, Sendable, Decodable {
    public let cardId: Int
    public let question: String
    public let answer: String
    public let css: String
    public let deckName: String

    public init(cardId: Int, question: String, answer: String, css: String, deckName: String) {
        self.cardId = cardId
        self.question = question
        self.answer = answer
        self.css = css
        self.deckName = deckName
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
