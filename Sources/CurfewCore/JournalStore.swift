import Foundation

/// One markdown file in the journal folder.
public struct JournalEntry: Equatable, Sendable {
    /// File name without the `.md` extension.
    public let name: String
    public let url: URL
}

/// The journal folder, read and written through `FileManager`.
public struct JournalStore: Sendable {
    public enum NameError: Error, Equatable {
        case isEmpty
        case hasForbiddenCharacter
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Markdown entries, most recently modified first.
    public func listEntries() throws -> [JournalEntry] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let fileUrls = try manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        let datedEntries = fileUrls
            .filter { $0.pathExtension == "md" }
            .map { url -> (JournalEntry, Date) in
                let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return (JournalEntry(name: url.deletingPathExtension().lastPathComponent, url: url), modifiedAt)
            }
        return datedEntries.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Creates an empty entry, adding the folder if needed.
    public func createEntry(named name: String) throws -> JournalEntry {
        let cleanName = try Self.validate(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entry = makeFreeEntry(named: cleanName, ignoring: nil)
        try Data().write(to: entry.url, options: .withoutOverwriting)
        return entry
    }

    public func readEntry(_ entry: JournalEntry) throws -> String {
        try String(contentsOf: entry.url, encoding: .utf8)
    }

    public func writeEntry(_ entry: JournalEntry, text: String) throws {
        try text.write(to: entry.url, atomically: true, encoding: .utf8)
    }

    /// Renames the file, adding a counter when the name is taken.
    public func renameEntry(_ entry: JournalEntry, to name: String) throws -> JournalEntry {
        let cleanName = try Self.validate(name)
        let target = makeFreeEntry(named: cleanName, ignoring: entry.url)
        if target.url != entry.url {
            try FileManager.default.moveItem(at: entry.url, to: target.url)
        }
        return target
    }

    private static func validate(_ name: String) throws -> String {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NameError.isEmpty
        }
        guard !name.contains("/"), !name.contains(":") else {
            throw NameError.hasForbiddenCharacter
        }
        return name
    }

    private func makeFreeEntry(named name: String, ignoring ownUrl: URL?) -> JournalEntry {
        var counter = 1
        while true {
            let candidateName = counter == 1 ? name : "\(name) \(counter)"
            let url = directory.appendingPathComponent(candidateName + ".md")
            if url == ownUrl || !FileManager.default.fileExists(atPath: url.path) {
                return JournalEntry(name: candidateName, url: url)
            }
            counter += 1
        }
    }
}
