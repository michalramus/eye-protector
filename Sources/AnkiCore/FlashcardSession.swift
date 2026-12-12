/// Walks through a few cards: question, reveal, grade, next, finished.
public struct FlashcardSession: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case showingQuestion(AnkiCard)
        case showingAnswer(AnkiCard)
        case finished
    }

    public private(set) var state: State
    /// Grades given so far, in review order.
    public private(set) var answers: [AnkiAnswer] = []
    private var pendingCards: [AnkiCard]

    public init(cards: [AnkiCard], limit: Int) {
        pendingCards = Array(cards.prefix(max(0, limit)))
        state = .finished
        showNextQuestion()
    }

    public mutating func revealAnswer() {
        guard case .showingQuestion(let card) = state else { return }
        state = .showingAnswer(card)
    }

    /// Records the grade (ease 1 to 4) for the revealed card and moves on.
    public mutating func grade(ease: Int) {
        guard case .showingAnswer(let card) = state, (1...4).contains(ease) else { return }
        answers.append(AnkiAnswer(cardId: card.cardId, ease: ease))
        showNextQuestion()
    }

    private mutating func showNextQuestion() {
        state = pendingCards.isEmpty ? .finished : .showingQuestion(pendingCards.removeFirst())
    }
}
