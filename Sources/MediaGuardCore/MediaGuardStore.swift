import Foundation

/// The media guard record on disk, shared by every app of the same user.
public struct MediaGuardStore: Sendable {
    public let path: String
    private let writeData: @Sendable (Data, URL) throws -> Void

    public init(
        path: String,
        writeData: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) {
        self.path = path
        self.writeData = writeData
    }

    /// True while a record is saved on disk.
    public var hasRecord: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Reads, changes and writes the record while holding a lock on it.
    /// Blocks while another process holds the lock.
    public func update<Result>(_ change: (inout MediaGuardRecord) -> Result) throws -> Result {
        let fileURL = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let lockDescriptor = open(path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lockDescriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lockDescriptor) }
        flock(lockDescriptor, LOCK_EX)

        let savedRecord = readRecord(at: fileURL)
        var record = savedRecord
        let result = change(&record)
        if record == savedRecord {
            return result
        }
        if record == MediaGuardRecord() {
            try? FileManager.default.removeItem(at: fileURL)
        } else {
            try writeData(JSONEncoder().encode(record), fileURL)
        }
        return result
    }

    /// The saved record, or an empty one when the file is missing or unreadable.
    private func readRecord(at fileURL: URL) -> MediaGuardRecord {
        guard let data = try? Data(contentsOf: fileURL) else { return MediaGuardRecord() }
        return (try? JSONDecoder().decode(MediaGuardRecord.self, from: data)) ?? MediaGuardRecord()
    }
}
