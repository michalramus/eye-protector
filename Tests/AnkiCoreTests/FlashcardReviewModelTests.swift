import Testing

@testable import AnkiCore

private let sampleCards = [
    AnkiCard(cardId: 1, question: "q1", answer: "a1", css: "", deckName: "D"),
    AnkiCard(cardId: 2, question: "q2", answer: "a2", css: "", deckName: "D"),
]

/// Records what the model asked its collaborators to do.
@MainActor
private final class Recorder {
    var startCount = 0
    var submittedBatches: [[AnkiAnswer]] = []
    var loadCount = 0
}

@MainActor
private func makeModel(cards: [AnkiCard], recorder: Recorder) -> FlashcardReviewModel {
    FlashcardReviewModel(
        loadCards: {
            await MainActor.run { recorder.loadCount += 1 }
            return cards
        },
        submitAnswers: { answers in recorder.submittedBatches.append(answers) },
        startSession: { recorder.startCount += 1 }
    )
}

@Test("Anki disabled starts the session without loading")
@MainActor
func disabledStartsImmediately() {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: false)

    #expect(recorder.startCount == 1)
    #expect(recorder.loadCount == 0)
    #expect(model.phase == .idle)
}

@Test("Enabled with no due cards starts the session")
@MainActor
func emptyLoadStartsSession() async {
    let recorder = Recorder()
    let model = makeModel(cards: [], recorder: recorder)

    model.begin(isEnabled: true)
    #expect(model.phase == .loading)
    #expect(recorder.startCount == 0)
    await model.waitForLoad()

    #expect(recorder.startCount == 1)
    #expect(recorder.submittedBatches.isEmpty)
    #expect(model.phase == .idle)
}
