import Testing

@testable import AnkiCore

private func makeCard(_ cardId: Int) -> AnkiCard {
    AnkiCard(cardId: cardId, question: "q\(cardId)", answer: "a\(cardId)", css: "", deckName: "D")
}

@Test("A session shows the first card's question")
func sessionStartsOnQuestion() {
    let session = FlashcardSession(cards: [makeCard(1), makeCard(2)])
    #expect(session.state == .showingQuestion(makeCard(1)))
}

@Test("Revealing shows the answer of the same card")
func revealShowsAnswer() {
    var session = FlashcardSession(cards: [makeCard(1)])
    session.revealAnswer()
    #expect(session.state == .showingAnswer(makeCard(1)))
}

@Test("Grading moves to the next question, then finishes and collects grades")
func gradingFlowFinishes() {
    var session = FlashcardSession(cards: [makeCard(1), makeCard(2)])
    session.revealAnswer()
    session.grade(ease: 3)
    #expect(session.state == .showingQuestion(makeCard(2)))
    session.revealAnswer()
    session.grade(ease: 1)
    #expect(session.state == .finished)
    #expect(session.answers == [AnkiAnswer(cardId: 1, ease: 3), AnkiAnswer(cardId: 2, ease: 1)])
}

@Test("Grading before the answer is revealed is ignored")
func gradeNeedsReveal() {
    var session = FlashcardSession(cards: [makeCard(1)])
    session.grade(ease: 3)
    #expect(session.state == .showingQuestion(makeCard(1)))
    #expect(session.answers.isEmpty)
}

@Test("Out-of-range ease is ignored")
func gradeRejectsBadEase() {
    var session = FlashcardSession(cards: [makeCard(1)])
    session.revealAnswer()
    session.grade(ease: 5)
    #expect(session.state == .showingAnswer(makeCard(1)))
    #expect(session.answers.isEmpty)
}

@Test("Replacing the current card keeps the side shown and the answers given")
func replaceCurrentCardKeepsState() {
    let editedCard = AnkiCard(cardId: 1, question: "new q", answer: "new a", css: "", deckName: "D")
    var session = FlashcardSession(cards: [makeCard(1)])

    session.replaceCurrentCard(with: editedCard)
    #expect(session.state == .showingQuestion(editedCard))

    session.revealAnswer()
    session.replaceCurrentCard(with: editedCard)
    #expect(session.state == .showingAnswer(editedCard))
    #expect(session.answers.isEmpty)
}

@Test("Replacing with a card of another id is ignored")
func replaceCurrentCardIgnoresOtherCard() {
    var session = FlashcardSession(cards: [makeCard(1)])
    session.replaceCurrentCard(with: makeCard(2))
    #expect(session.state == .showingQuestion(makeCard(1)))
}

@Test("A session with no cards is finished at once")
func emptySessionIsFinished() {
    #expect(FlashcardSession(cards: []).state == .finished)
}
