import Testing

@testable import AnkiCore

private let sampleCards = [
    AnkiCard(cardId: 1, question: "q1", answer: "a1", css: "", deckName: "D", noteId: 11),
    AnkiCard(cardId: 2, question: "q2", answer: "a2", css: "", deckName: "D", noteId: 12),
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

private let editedCard = AnkiCard(cardId: 1, question: "edited q", answer: "edited a", css: "", deckName: "D", noteId: 9)

@MainActor
private func makeEditingModel(recorder: Recorder) async -> FlashcardReviewModel {
    let model = FlashcardReviewModel(
        loadCards: { _, _ in sampleCards },
        submitAnswer: { recorder.submittedAnswers.append($0) },
        syncAnki: { recorder.syncCount += 1 },
        startSession: { recorder.startCount += 1 },
        fetchNote: { noteId in AnkiNote(noteId: noteId, modelName: "M", fields: [AnkiNoteField(name: "Front", value: "f")]) },
        saveNoteFields: { _, _ in },
        reloadCard: { _ in editedCard }
    )
    model.begin(isEnabled: true, deck: "D", count: 2)
    await model.waitForLoad()
    return model
}

@Test("Editing disables reveal and grading until it ends")
@MainActor
func editingBlocksReviewActions() async {
    let recorder = Recorder()
    let model = await makeEditingModel(recorder: recorder)

    model.startEditing()
    #expect(model.isEditing)
    model.revealAnswer()
    #expect(model.session?.state == .showingQuestion(sampleCards[0]))

    model.editor?.cancel()
    #expect(!model.isEditing)
    model.revealAnswer()
    model.startEditing()
    model.grade(ease: 3)
    #expect(model.session?.state == .showingAnswer(sampleCards[0]))
    #expect(recorder.submittedAnswers.isEmpty)
}

@Test("A saved edit swaps in the reloaded card on the same side and is no grade")
@MainActor
func savedEditReplacesCard() async {
    let recorder = Recorder()
    let model = await makeEditingModel(recorder: recorder)
    model.revealAnswer()
    model.startEditing()
    await model.editor?.load()
    model.editor?.fields[0].text = "changed"

    await model.editor?.save()

    #expect(!model.isEditing)
    #expect(model.session?.state == .showingAnswer(editedCard))
    #expect(recorder.submittedAnswers.isEmpty)
    #expect(model.progressText == "1/2")
}

@Test("A saved edit refreshes the queued cards of the same note only")
@MainActor
func savedEditRefreshesSiblingCards() async {
    let recorder = Recorder()
    let siblingCards = [
        AnkiCard(cardId: 1, question: "q1", answer: "a1", css: "", deckName: "D", noteId: 11),
        AnkiCard(cardId: 2, question: "q2", answer: "a2", css: "", deckName: "D", noteId: 11),
        AnkiCard(cardId: 3, question: "q3", answer: "a3", css: "", deckName: "D", noteId: 12),
    ]
    let model = FlashcardReviewModel(
        loadCards: { _, _ in siblingCards },
        submitAnswer: { recorder.submittedAnswers.append($0) },
        syncAnki: {},
        startSession: {},
        fetchNote: { noteId in AnkiNote(noteId: noteId, modelName: "M", fields: [AnkiNoteField(name: "Front", value: "f")]) },
        saveNoteFields: { _, _ in },
        reloadCard: { cardId in
            await MainActor.run { recorder.loadRequests.append("reload\(cardId)") }
            return AnkiCard(cardId: cardId, question: "fresh\(cardId)", answer: "fresh", css: "", deckName: "D", noteId: 11)
        }
    )
    model.begin(isEnabled: true, deck: "D", count: 3)
    await model.waitForLoad()
    model.startEditing()
    await model.editor?.load()
    model.editor?.fields[0].text = "changed"

    await model.editor?.save()
    await model.waitForSiblingRefresh()

    #expect(recorder.loadRequests == ["reload1", "reload2"])
    model.revealAnswer()
    model.grade(ease: 3)
    #expect(model.session?.state == .showingQuestion(
        AnkiCard(cardId: 2, question: "fresh2", answer: "fresh", css: "", deckName: "D", noteId: 11)))
}

@Test("An older sibling refresh answering last does not overwrite the newer one")
@MainActor
func olderSiblingRefreshIsDropped() async {
    let siblingCards = [
        AnkiCard(cardId: 1, question: "q1", answer: "a1", css: "", deckName: "D", noteId: 11),
        AnkiCard(cardId: 2, question: "q2", answer: "a2", css: "", deckName: "D", noteId: 11),
    ]
    let recorder = Recorder()
    var isFirstRefreshReleased = false
    let model = FlashcardReviewModel(
        loadCards: { _, _ in siblingCards },
        submitAnswer: { _ in },
        syncAnki: {},
        startSession: {},
        fetchNote: { noteId in AnkiNote(noteId: noteId, modelName: "M", fields: [AnkiNoteField(name: "Front", value: "f")]) },
        saveNoteFields: { _, _ in },
        reloadCard: { cardId in
            guard cardId == 2 else {
                return AnkiCard(cardId: cardId, question: "q\(cardId)", answer: "a", css: "", deckName: "D", noteId: 11)
            }
            let refreshNumber = await MainActor.run { () -> Int in
                recorder.loadCount += 1
                return recorder.loadCount
            }
            if refreshNumber == 1 {
                while await MainActor.run(body: { !isFirstRefreshReleased }) {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            return AnkiCard(
                cardId: 2, question: refreshNumber == 1 ? "stale" : "fresh", answer: "a", css: "", deckName: "D", noteId: 11)
        }
    )
    model.begin(isEnabled: true, deck: "D", count: 2)
    await model.waitForLoad()
    for editText in ["one", "two"] {
        model.startEditing()
        await model.editor?.load()
        model.editor?.fields[0].text = editText
        await model.editor?.save()
    }
    await model.waitForSiblingRefresh()

    isFirstRefreshReleased = true
    try? await Task.sleep(for: .milliseconds(100))

    model.revealAnswer()
    model.grade(ease: 3)
    #expect(model.session?.state == .showingQuestion(
        AnkiCard(cardId: 2, question: "fresh", answer: "a", css: "", deckName: "D", noteId: 11)))
}

@Test("A late save result does not close a newer editor")
@MainActor
func lateSaveDoesNotCloseNewerEditor() async {
    var duringReload: (@MainActor () -> Void)?
    let model = FlashcardReviewModel(
        loadCards: { _, _ in sampleCards },
        submitAnswer: { _ in },
        syncAnki: {},
        startSession: {},
        fetchNote: { noteId in AnkiNote(noteId: noteId, modelName: "M", fields: [AnkiNoteField(name: "Front", value: "f")]) },
        saveNoteFields: { _, _ in },
        reloadCard: { _ in
            await MainActor.run { duringReload?() }
            return editedCard
        }
    )
    model.begin(isEnabled: true, deck: "D", count: 2)
    await model.waitForLoad()
    model.startEditing()
    let firstEditor = model.editor
    await firstEditor?.load()
    firstEditor?.fields[0].text = "changed"
    var secondEditor: CardEditModel?
    duringReload = {
        firstEditor?.cancel()
        model.startEditing()
        secondEditor = model.editor
    }

    await firstEditor?.save()

    #expect(secondEditor != nil)
    #expect(secondEditor !== firstEditor)
    #expect(model.editor === secondEditor)
    #expect(model.session?.state == .showingQuestion(editedCard))
}

@Test("Cancelling an edit keeps the card as it was")
@MainActor
func cancelledEditKeepsCard() async {
    let recorder = Recorder()
    let model = await makeEditingModel(recorder: recorder)
    model.startEditing()

    model.editor?.cancel()

    #expect(model.session?.state == .showingQuestion(sampleCards[0]))
}

@Test("A card without a note id cannot be edited")
@MainActor
func editingNeedsNoteId() async {
    let recorder = Recorder()
    let model = makeModel(cards: [AnkiCard(cardId: 3, question: "q", answer: "a", css: "", deckName: "D")], recorder: recorder)
    model.begin(isEnabled: true, deck: "D", count: 1)
    await model.waitForLoad()

    model.startEditing()

    #expect(!model.isEditing)
}

@Test("Editing cannot start outside a review")
@MainActor
func editingNeedsReview() {
    let model = makeModel(cards: sampleCards, recorder: Recorder())
    model.startEditing()
    #expect(!model.isEditing)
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
