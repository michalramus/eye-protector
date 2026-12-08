import Foundation
import Testing

@testable import CurfewCore

private func makeTempStore() throws -> (JournalStore, URL) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("journal-tests-\(UUID().uuidString)")
    return (JournalStore(directory: root.appendingPathComponent("entries")), root)
}

@Test("Creating an entry makes the folder and an empty file")
func createsFolderAndEntry() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let entry = try store.createEntry(named: "a")
    #expect(entry.name == "a")
    #expect(entry.url.lastPathComponent == "a.md")
    #expect(try store.readEntry(entry) == "")
}

@Test("A name collision appends a counter")
func createCollision() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(try store.createEntry(named: "a").name == "a")
    #expect(try store.createEntry(named: "a").name == "a 2")
    #expect(try store.createEntry(named: "a").name == "a 3")
}

@Test("Text written to an entry reads back")
func writesAndReads() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let entry = try store.createEntry(named: "a")
    try store.writeEntry(entry, text: "hello ąę")
    #expect(try store.readEntry(entry) == "hello ąę")
}

@Test("Listing returns only markdown files, newest first")
func listsNewestFirst() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let older = try store.createEntry(named: "old")
    let newer = try store.createEntry(named: "new")
    try Data().write(to: store.directory.appendingPathComponent("skip.txt"))
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: older.url.path)
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSince1970: 2000)], ofItemAtPath: newer.url.path)
    #expect(try store.listEntries().map(\.name) == ["new", "old"])
}

@Test("Listing a missing folder gives nothing")
func listsMissingFolder() throws {
    let (store, _) = try makeTempStore()
    #expect(try store.listEntries().isEmpty)
}

@Test("Renaming moves the file and applies the collision rule")
func renames() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try store.createEntry(named: "a")
    _ = try store.createEntry(named: "b")
    try store.writeEntry(first, text: "x")
    let renamed = try store.renameEntry(first, to: "b")
    #expect(renamed.name == "b 2")
    #expect(try store.readEntry(renamed) == "x")
    #expect(try store.listEntries().map(\.name).sorted() == ["b", "b 2"])
}

@Test("Renaming to the same name keeps it")
func renamesToSameName() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let entry = try store.createEntry(named: "a")
    #expect(try store.renameEntry(entry, to: "a").name == "a")
}

@Test("Empty names and names with slash or colon are rejected")
func rejectsBadNames() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    let entry = try store.createEntry(named: "a")
    for name in ["", "  ", "a/b", "a:b"] {
        #expect(throws: JournalStore.NameError.self) { try store.renameEntry(entry, to: name) }
        #expect(throws: JournalStore.NameError.self) { try store.createEntry(named: name) }
    }
}

@Test("A trailing space in the name is kept")
func keepsTrailingSpace() throws {
    let (store, root) = try makeTempStore()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(try store.createEntry(named: "2026.12.08 Tuesday - ").url.lastPathComponent == "2026.12.08 Tuesday - .md")
}
