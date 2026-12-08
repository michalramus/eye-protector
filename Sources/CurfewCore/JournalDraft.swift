import Foundation

/// The entry being edited, and whether its text still has to reach the disk.
public struct JournalDraft: Equatable, Sendable {
    public private(set) var entry: JournalEntry?
    public private(set) var text = ""
    public private(set) var isDirty = false
    public private(set) var lastEditAt: Date?

    public init() {}

    /// Starts editing an entry whose text was just read. Nothing is dirty.
    public mutating func open(_ entry: JournalEntry, text: String) {
        self.entry = entry
        self.text = text
        isDirty = false
        lastEditAt = nil
    }

    public mutating func close() {
        self = JournalDraft()
    }

    /// Records the user's text. Identical text is not an edit.
    public mutating func edit(text nextText: String, at date: Date) {
        guard entry != nil, nextText != text else { return }
        text = nextText
        isDirty = true
        lastEditAt = date
    }

    /// True once the last edit is at least `delay` seconds old.
    public func isSaveDue(at date: Date, delay: TimeInterval = 1) -> Bool {
        guard isDirty, let lastEditAt else { return false }
        return date.timeIntervalSince(lastEditAt) >= delay
    }

    /// The write still owed, marked as done. Call `markSaveFailed` if it fails.
    public mutating func takePendingWrite() -> (entry: JournalEntry, text: String)? {
        guard isDirty, let entry else { return nil }
        isDirty = false
        return (entry, text)
    }

    public mutating func markSaveFailed() {
        isDirty = true
    }

    /// Follows the file after a rename; the text and dirty flag stay.
    public mutating func follow(renamed renamedEntry: JournalEntry) {
        entry = renamedEntry
    }
}
