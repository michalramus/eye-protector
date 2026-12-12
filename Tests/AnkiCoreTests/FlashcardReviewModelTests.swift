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

@Test("Reviewing all cards submits every grade, then starts the session")
@MainActor
func reviewSubmitsThenStarts() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: true)
    await model.waitForLoad()

    #expect(model.phase == .reviewing)
    #expect(model.progressText == "1/2")
    #expect(model.session?.state == .showingQuestion(sampleCards[0]))
    #expect(recorder.startCount == 0)

    model.revealAnswer()
    #expect(model.session?.state == .showingAnswer(sampleCards[0]))
    model.grade(ease: 3)
    #expect(model.progressText == "2/2")
    #expect(recorder.submittedBatches.isEmpty)

    model.revealAnswer()
    model.grade(ease: 1)

    #expect(recorder.submittedBatches == [[
        AnkiAnswer(cardId: 1, ease: 3),
        AnkiAnswer(cardId: 2, ease: 1),
    ]])
    #expect(recorder.startCount == 1)
    #expect(model.phase == .idle)
    #expect(model.session == nil)
}

@Test("A second begin while loading or reviewing is ignored")
@MainActor
func doubleBeginIgnored() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)

    model.begin(isEnabled: true)
    model.begin(isEnabled: true)
    await model.waitForLoad()
    model.begin(isEnabled: true)
    model.begin(isEnabled: false)

    #expect(recorder.loadCount == 1)
    #expect(recorder.startCount == 0)
    #expect(model.phase == .reviewing)
}

@Test("Abandoning mid-review submits only the grades already given, without starting")
@MainActor
func abandonSubmitsGivenGrades() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)
    model.begin(isEnabled: true)
    await model.waitForLoad()
    model.revealAnswer()
    model.grade(ease: 4)

    model.abandon()

    #expect(recorder.submittedBatches == [[AnkiAnswer(cardId: 1, ease: 4)]])
    #expect(recorder.startCount == 0)
    #expect(model.phase == .idle)
    #expect(model.session == nil)
    model.grade(ease: 3)
    #expect(recorder.submittedBatches.count == 1)
}

@Test("Abandoning before any grade submits nothing")
@MainActor
func abandonWithoutGradesSubmitsNothing() async {
    let recorder = Recorder()
    let model = makeModel(cards: sampleCards, recorder: recorder)
    model.begin(isEnabled: true)
    await model.waitForLoad()

    model.abandon()

    #expect(recorder.submittedBatches.isEmpty)
    #expect(model.phase == .idle)
}

@Test("Abandoning while loading drops the late result")
@MainActor
func abandonWhileLoadingDropsResult() async {
    let recorder = Recorder()
    let (gate, release) = AsyncStream<Void>.makeStream()
    let model = FlashcardReviewModel(
        loadCards: {
            for await _ in gate { break }
            return sampleCards
        },
        submitAnswers: { recorder.submittedBatches.append($0) },
        startSession: { recorder.startCount += 1 }
    )
    model.begin(isEnabled: true)

    model.abandon()
    release.yield()
    await model.waitForLoad()

    #expect(model.phase == .idle)
    #expect(model.session == nil)
    #expect(recorder.startCount == 0)
    #expect(recorder.submittedBatches.isEmpty)
}
