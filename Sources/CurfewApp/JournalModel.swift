import CurfewCore
import Foundation

/// What the journal view shows: the entry list and the entry being edited.
@MainActor
final class JournalModel: ObservableObject {
    @Published private(set) var isOpen = false
    @Published private(set) var entries: [JournalEntry] = []
    @Published private(set) var draft = JournalDraft()
    @Published var nameText = ""
    /// Why the last file operation failed, when it did.
    @Published private(set) var note: String?
    /// Bumped to ask the view to focus the name field.
    @Published private(set) var nameFocusRequest = 0

    let directoryPath: String
    private let store: JournalStore
    private var saveTask: Task<Void, Never>?

    private static let saveDelay: TimeInterval = 1

    init(directoryPath: String) {
        self.directoryPath = directoryPath
        store = JournalStore(directory: URL(fileURLWithPath: directoryPath))
    }

    func open() {
        isOpen = true
        reloadEntries()
    }

    /// Saves what is owed and leaves the journal view.
    func close() {
        guard isOpen else { return }
        commitName()
        flush()
        draft.close()
        nameText = ""
        note = nil
        isOpen = false
    }

    func select(_ entry: JournalEntry) {
        guard entry != draft.entry else { return }
        commitName()
        flush()
        do {
            let entryText = try store.readEntry(entry)
            draft.open(entry, text: entryText)
            nameText = entry.name
            note = nil
        } catch {
            note = "Could not open the entry: \(error.localizedDescription)"
        }
    }

    func createEntry() {
        commitName()
        flush()
        do {
            let newEntry = try store.createEntry(named: JournalEntryName.makeDefault(for: Date()))
            reloadEntries()
            draft.open(newEntry, text: "")
            nameText = newEntry.name
            note = nil
            nameFocusRequest += 1
        } catch {
            note = "Could not create the entry: \(error.localizedDescription)"
        }
    }

    /// Renames the open entry to the typed name, or puts the old name back.
    func commitName() {
        guard let openEntry = draft.entry, nameText != openEntry.name else { return }
        do {
            let renamedEntry = try store.renameEntry(openEntry, to: nameText)
            draft.follow(renamed: renamedEntry)
            nameText = renamedEntry.name
            note = nil
            reloadEntries()
        } catch {
            note = Self.describe(renameError: error)
            nameText = openEntry.name
        }
    }

    func updateText(_ nextText: String) {
        draft.edit(text: nextText, at: Date())
        guard draft.isDirty else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.saveDelay))
            guard !Task.isCancelled else { return }
            self?.saveIfDue()
        }
    }

    /// Writes the text now if the user changed it since the last write.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard let pendingWrite = draft.takePendingWrite() else { return }
        do {
            try store.writeEntry(pendingWrite.entry, text: pendingWrite.text)
        } catch {
            draft.markSaveFailed()
            note = "Could not save: \(error.localizedDescription)"
        }
    }

    private func saveIfDue() {
        if draft.isSaveDue(at: Date(), delay: Self.saveDelay) { flush() }
    }

    private func reloadEntries() {
        do {
            entries = try store.listEntries()
        } catch {
            note = "Could not list the entries: \(error.localizedDescription)"
        }
    }

    private static func describe(renameError error: Error) -> String {
        switch error as? JournalStore.NameError {
        case .isEmpty: "The name cannot be empty."
        case .hasForbiddenCharacter: "The name cannot contain / or :."
        case nil: "Could not rename: \(error.localizedDescription)"
        }
    }
}
