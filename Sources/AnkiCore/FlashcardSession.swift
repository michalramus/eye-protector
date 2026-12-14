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

    public init(cards: [AnkiCard]) {
        pendingCards = cards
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

    /// Swaps in a reloaded version of the card on screen, keeping the side shown.
    public mutating func replaceCurrentCard(with card: AnkiCard) {
        switch state {
        case .showingQuestion(let shownCard) where shownCard.cardId == card.cardId:
            state = .showingQuestion(card)
        case .showingAnswer(let shownCard) where shownCard.cardId == card.cardId:
            state = .showingAnswer(card)
        default:
            break
        }
    }

    /// Ids of the cards still waiting that belong to the note.
    public func getQueuedCardIds(forNoteId noteId: Int) -> [Int] {
        pendingCards.filter { $0.noteId == noteId }.map(\.cardId)
    }

    /// Swaps in a reloaded version of a card that is still waiting.
    public mutating func replaceQueuedCard(with card: AnkiCard) {
        guard let queuedIndex = pendingCards.firstIndex(where: { $0.cardId == card.cardId }) else { return }
        pendingCards[queuedIndex] = card
    }

    private mutating func showNextQuestion() {
        state = pendingCards.isEmpty ? .finished : .showingQuestion(pendingCards.removeFirst())
    }
}
