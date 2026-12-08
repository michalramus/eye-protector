import Foundation
import Testing

@testable import CurfewCore

private let sampleEntry = JournalEntry(name: "a", url: URL(fileURLWithPath: "/x/a.md"))
private let startDate = Date(timeIntervalSince1970: 1000)

@Test("Opening an entry leaves nothing to write")
func openIsClean() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "hello")
    #expect(!draft.isDirty)
    #expect(draft.takePendingWrite() == nil)
    #expect(!draft.isSaveDue(at: startDate.addingTimeInterval(10)))
}

@Test("Setting the same text is not an edit")
func sameTextIsNotEdit() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "hello")
    draft.edit(text: "hello", at: startDate)
    #expect(!draft.isDirty)
}

@Test("An edit is dirty and due after the delay")
func editIsDueAfterDelay() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "")
    draft.edit(text: "hi", at: startDate)
    #expect(draft.isDirty)
    #expect(!draft.isSaveDue(at: startDate.addingTimeInterval(0.5)))
    #expect(draft.isSaveDue(at: startDate.addingTimeInterval(1)))
}

@Test("A newer edit pushes the due time back")
func laterEditDelaysSave() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "")
    draft.edit(text: "h", at: startDate)
    draft.edit(text: "hi", at: startDate.addingTimeInterval(0.8))
    #expect(!draft.isSaveDue(at: startDate.addingTimeInterval(1.2)))
    #expect(draft.isSaveDue(at: startDate.addingTimeInterval(1.8)))
}

@Test("Taking the write clears dirty, a failure sets it again")
func takeWriteAndFail() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "")
    draft.edit(text: "hi", at: startDate)
    let pendingWrite = draft.takePendingWrite()
    #expect(pendingWrite?.text == "hi")
    #expect(pendingWrite?.entry == sampleEntry)
    #expect(!draft.isDirty)
    draft.markSaveFailed()
    #expect(draft.isDirty)
}

@Test("Edits without an open entry are ignored")
func editWithoutEntry() {
    var draft = JournalDraft()
    draft.edit(text: "hi", at: startDate)
    #expect(!draft.isDirty)
}

@Test("A rename keeps the text and the dirty flag")
func renameKeepsState() {
    var draft = JournalDraft()
    draft.open(sampleEntry, text: "")
    draft.edit(text: "hi", at: startDate)
    let renamedEntry = JournalEntry(name: "b", url: URL(fileURLWithPath: "/x/b.md"))
    draft.follow(renamed: renamedEntry)
    #expect(draft.entry == renamedEntry)
    #expect(draft.isDirty)
    #expect(draft.text == "hi")
}
