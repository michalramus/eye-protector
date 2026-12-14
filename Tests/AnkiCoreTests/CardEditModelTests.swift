import Testing

@testable import AnkiCore

private let sampleNote = AnkiNote(noteId: 55, modelName: "Basic", fields: [
    AnkiNoteField(name: "Front", value: "front <b>html</b>"),
    AnkiNoteField(name: "Back", value: "back"),
])

private let reloadedCard = AnkiCard(
    cardId: 7, question: "new q", answer: "new a", css: "", deckName: "D", noteId: 55)

private struct Boom: Error {}

/// Records what the model asked its collaborators to do.
@MainActor
private final class Recorder {
    var fetchedNoteIds: [Int] = []
    var savedFields: [[String: String]] = []
    var reloadedCardIds: [Int] = []
    var savedCards: [AnkiCard] = []
    var cancelCount = 0
    var noteToFetch: Result<AnkiNote, Error> = .success(sampleNote)
    var saveResult: Result<Void, Error> = .success(())
    var reloadResult: Result<AnkiCard, Error> = .success(reloadedCard)
    var duringSave: (@MainActor () -> Void)?
    var duringReload: (@MainActor () -> Void)?
}

@MainActor
private func makeModel(recorder: Recorder) -> CardEditModel {
    CardEditModel(
        cardId: 7,
        noteId: 55,
        fetchNote: { noteId in
            try await MainActor.run {
                recorder.fetchedNoteIds.append(noteId)
                return try recorder.noteToFetch.get()
            }
        },
        saveFields: { _, changedFields in
            try await MainActor.run {
                recorder.savedFields.append(changedFields)
                recorder.duringSave?()
                try recorder.saveResult.get()
            }
        },
        reloadCard: { cardId in
            try await MainActor.run {
                recorder.reloadedCardIds.append(cardId)
                recorder.duringReload?()
                return try recorder.reloadResult.get()
            }
        },
        onSaved: { recorder.savedCards.append($0) },
        onCancelled: { recorder.cancelCount += 1 }
    )
}

@Test("A new editor is loading until the note arrives")
@MainActor
func editorStartsLoading() {
    let model = makeModel(recorder: Recorder())

    #expect(model.phase == .loading)
    #expect(model.fields.isEmpty)
}

@Test("Loading fetches the note and lists its fields in order")
@MainActor
func loadShowsFields() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)

    await model.load()

    #expect(recorder.fetchedNoteIds == [55])
    #expect(model.phase == .editing)
    #expect(model.fields.map(\.name) == ["Front", "Back"])
    #expect(model.fields.map(\.text) == ["front <b>html</b>", "back"])
    #expect(model.errorMessage == nil)
}

@Test("A failed load shows an error and offers retry")
@MainActor
func loadFailureShowsError() async {
    let recorder = Recorder()
    recorder.noteToFetch = .failure(Boom())
    let model = makeModel(recorder: recorder)

    await model.load()

    #expect(model.phase == .loadFailed)
    #expect(model.errorMessage != nil)

    recorder.noteToFetch = .success(sampleNote)
    await model.load()

    #expect(model.phase == .editing)
    #expect(model.errorMessage == nil)
}

@Test("Cancel sends nothing and tells the owner")
@MainActor
func cancelSendsNothing() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "edited"

    model.cancel()

    #expect(recorder.savedFields.isEmpty)
    #expect(recorder.reloadedCardIds.isEmpty)
    #expect(recorder.cancelCount == 1)
}

@Test("Requesting cancel without changes closes at once")
@MainActor
func requestCancelWithoutChangesCloses() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()

    model.requestCancel()

    #expect(recorder.cancelCount == 1)
}

@Test("Requesting cancel with unsaved changes asks first, the second request discards")
@MainActor
func requestCancelAsksBeforeDiscarding() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "edited"

    model.requestCancel()

    #expect(model.isConfirmingDiscard)
    #expect(recorder.cancelCount == 0)

    model.requestCancel()

    #expect(recorder.cancelCount == 1)
    #expect(recorder.savedFields.isEmpty)
}

@Test("Typing after the discard question withdraws it")
@MainActor
func typingWithdrawsDiscardQuestion() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "edited"
    model.requestCancel()

    model.fields[0].text = "edited more"

    #expect(!model.isConfirmingDiscard)
    model.requestCancel()
    #expect(recorder.cancelCount == 0)
}

@Test("A load that finishes after cancel is ignored")
@MainActor
func lateLoadAfterCancelIsIgnored() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    let loadTask = Task { await model.load() }

    model.cancel()
    await loadTask.value

    #expect(model.phase != .editing)
    #expect(model.fields.isEmpty)
}

@Test("Save sends only the changed fields, reloads the card and hands it over")
@MainActor
func saveSendsChangedFieldsOnly() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[1].text = "back edited"

    await model.save()

    #expect(recorder.savedFields == [["Back": "back edited"]])
    #expect(recorder.reloadedCardIds == [7])
    #expect(recorder.savedCards == [reloadedCard])
    #expect(recorder.cancelCount == 0)
}

@Test("Save with no change sends nothing and closes like cancel")
@MainActor
func saveWithoutChangeCloses() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()

    await model.save()

    #expect(recorder.savedFields.isEmpty)
    #expect(recorder.reloadedCardIds.isEmpty)
    #expect(recorder.cancelCount == 1)
}

@Test("A failed save keeps the edits, shows the error and can be retried")
@MainActor
func failedSaveKeepsEdits() async {
    let recorder = Recorder()
    recorder.saveResult = .failure(Boom())
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "my edit"

    await model.save()

    #expect(model.phase == .editing)
    #expect(model.errorMessage != nil)
    #expect(model.fields[0].text == "my edit")
    #expect(recorder.savedCards.isEmpty)

    recorder.saveResult = .success(())
    await model.save()

    #expect(recorder.savedFields == [["Front": "my edit"], ["Front": "my edit"]])
    #expect(recorder.savedCards == [reloadedCard])
}

@Test("A failed reload after a saved edit retries only the reload")
@MainActor
func failedReloadRetriesReloadOnly() async {
    let recorder = Recorder()
    recorder.reloadResult = .failure(Boom())
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "my edit"

    await model.save()

    #expect(model.phase == .editing)
    #expect(model.errorMessage != nil)
    #expect(model.fields[0].text == "my edit")

    recorder.reloadResult = .success(reloadedCard)
    await model.save()

    #expect(recorder.savedFields.count == 1)
    #expect(recorder.reloadedCardIds == [7, 7])
    #expect(recorder.savedCards == [reloadedCard])
}

@Test("Cancel while the saved card reloads closes at once and the card still refreshes")
@MainActor
func cancelDuringReloadStillDeliversCard() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "edited"
    recorder.duringReload = { model.cancel() }

    await model.save()

    #expect(recorder.cancelCount == 1)
    #expect(recorder.savedCards == [reloadedCard])
}

@Test("Cancel during the field update itself is ignored")
@MainActor
func cancelDuringUpdateIsIgnored() async {
    let recorder = Recorder()
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "edited"
    recorder.duringSave = { model.cancel() }

    await model.save()

    #expect(recorder.cancelCount == 0)
    #expect(recorder.savedCards == [reloadedCard])
}

@Test("Text typed while saving is not marked as saved, so a retry still sends it")
@MainActor
func editDuringSaveSurvivesFailedReload() async {
    let recorder = Recorder()
    recorder.reloadResult = .failure(Boom())
    let model = makeModel(recorder: recorder)
    await model.load()
    model.fields[0].text = "first"
    recorder.duringSave = { model.fields[0].text = "newer" }

    await model.save()

    #expect(model.fields[0].text == "newer")

    recorder.duringSave = nil
    recorder.reloadResult = .success(reloadedCard)
    await model.save()

    #expect(recorder.savedFields == [["Front": "first"], ["Front": "newer"]])
    #expect(recorder.savedCards == [reloadedCard])
}
