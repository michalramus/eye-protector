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
