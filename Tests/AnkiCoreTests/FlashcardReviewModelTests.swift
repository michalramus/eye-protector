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
    var events: [String] = []
    var submittedAnswers: [AnkiAnswer] = []
    var syncCount = 0
    var loadCount = 0
    var loadRequests: [String] = []
}

@MainActor
private func makeModel(cards: [AnkiCard], recorder: Recorder) -> FlashcardReviewModel {
    FlashcardReviewModel(
        loadCards: { deck, count in
            await MainActor.run {
                recorder.loadCount += 1
                recorder.loadRequests.append("\(deck)/\(count)")
            }
            return cards
        },
        submitAnswer: { answer in
            recorder.submittedAnswers.append(answer)
            recorder.events.append("answer")
        },
        syncAnki: {
            recorder.syncCount += 1
            recorder.events.append("sync")
        },
        startSession: { recorder.startCount += 1 }
    )
}

@Test("Anki disabled starts the session without loading")
@MainActor
func disabledStartsImmediately() {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: false, deck: "D", count: 2)

    #expect(recorder.startCount == 1)
    #expect(recorder.loadCount == 0)
    #expect(model.phase == .idle)
}

@Test("Enabled with no due cards starts the session")
@MainActor
func emptyLoadStartsSession() async {
    let recorder = Recorder()
    let model = makeModel(cards: [], recorder: recorder)

    model.begin(isEnabled: true, deck: "D", count: 2)
    #expect(model.phase == .loading)
    #expect(recorder.startCount == 0)
    await model.waitForLoad()

    #expect(recorder.startCount == 1)
    #expect(recorder.submittedAnswers.isEmpty)
    #expect(recorder.syncCount == 0)
    #expect(model.phase == .idle)
}

@Test("Each grade is submitted at once, sync follows the last, then the session starts")
@MainActor
func reviewSubmitsEachGradeThenSyncs() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: true, deck: "D", count: 2)
    await model.waitForLoad()

    #expect(model.phase == .reviewing)
    #expect(model.progressText == "1/2")
    #expect(model.session?.state == .showingQuestion(sampleCards[0]))
    #expect(recorder.startCount == 0)

    model.revealAnswer()
    #expect(model.session?.state == .showingAnswer(sampleCards[0]))
    model.grade(ease: 3)
    #expect(model.progressText == "2/2")
    #expect(recorder.submittedAnswers == [AnkiAnswer(cardId: 1, ease: 3)])
    #expect(recorder.syncCount == 0)

    model.revealAnswer()
    model.grade(ease: 1)

    #expect(recorder.submittedAnswers == [
        AnkiAnswer(cardId: 1, ease: 3),
        AnkiAnswer(cardId: 2, ease: 1),
    ])
    #expect(recorder.events == ["answer", "answer", "sync"])
    #expect(recorder.startCount == 1)
    #expect(model.phase == .idle)
    #expect(model.session == nil)
}

@Test("A second begin while loading or reviewing is ignored")
@MainActor
func doubleBeginIgnored() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: true, deck: "D", count: 2)
    model.begin(isEnabled: true, deck: "D", count: 2)
    await model.waitForLoad()
    model.begin(isEnabled: true, deck: "D", count: 2)
    model.begin(isEnabled: false, deck: "D", count: 2)

    #expect(recorder.loadCount == 1)
    #expect(recorder.startCount == 0)
    #expect(model.phase == .reviewing)
}

@Test("The loader receives the deck and card count given to begin")
@MainActor
func loaderGetsDeckAndCount() async {
    let recorder = Recorder()
    let model = makeModel(cards: [], recorder: recorder)

    model.begin(isEnabled: true, deck: "Spanish", count: 5)
    await model.waitForLoad()

    #expect(recorder.loadRequests == ["Spanish/5"])
}
