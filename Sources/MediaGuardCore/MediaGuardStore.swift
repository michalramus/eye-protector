import Foundation

/// The media guard record on disk, shared by every app of the same user.
public struct MediaGuardStore: Sendable {
    public let path: String
    private let writeData: @Sendable (Data, URL) throws -> Void
    private let lockTimeout: TimeInterval

    public init(
        path: String,
        lockTimeout: TimeInterval = 1,
        writeData: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) {
        self.path = path
        self.lockTimeout = lockTimeout
        self.writeData = writeData
    }

    /// The saved record without taking the lock; writes are atomic, so it is whole but may be stale.
    public func readRecord() -> MediaGuardRecord {
        readRecord(at: URL(fileURLWithPath: path))
    }

    /// True while a record is saved on disk.
    public var hasRecord: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// Changes the record, writes it, then executes the actions, all under the lock.
    /// When the write fails only actions that do not silence run, and the error is thrown.
    public func perform(
        _ change: (inout MediaGuardRecord) -> [MediaGuardAction],
        execute: (MediaGuardAction) -> Void
    ) throws {
        try withLock {
            let (actions, writeError) = changeRecord(change)
            let allowedActions = writeError == nil ? actions : actions.filter { !$0.isSilencing }
            allowedActions.forEach(execute)
            if let writeError { throw writeError }
        }
    }

    /// Reads, changes and writes the record while holding a lock on it.
    public func update<Result>(_ change: (inout MediaGuardRecord) -> Result) throws -> Result {
        try withLock {
            let (result, writeError) = changeRecord(change)
            if let writeError { throw writeError }
            return result
        }
    }

    /// Runs `body` holding the lock file; throws when another process keeps it past `lockTimeout`.
    private func withLock<Result>(_ body: () throws -> Result) throws -> Result {
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)

        let lockDescriptor = open(path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lockDescriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(lockDescriptor) }
        try waitForLock(lockDescriptor)
        return try body()
    }

    /// Retries a non-blocking `flock` until it succeeds or the timeout passes.
    private func waitForLock(_ lockDescriptor: Int32) throws {
        let deadline = Date().addingTimeInterval(lockTimeout)
        while flock(lockDescriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard Date() < deadline else { throw POSIXError(.ETIMEDOUT) }
            usleep(10_000)
        }
    }

    /// Changes the saved record and writes it if it changed; returns the write error instead of throwing.
    private func changeRecord<Result>(
        _ change: (inout MediaGuardRecord) -> Result
    ) -> (Result, (any Error)?) {
        let fileURL = URL(fileURLWithPath: path)
        let savedRecord = readRecord(at: fileURL)
        var record = savedRecord
        let result = change(&record)
        guard record != savedRecord else { return (result, nil) }
        do {
            if record == MediaGuardRecord() {
                try FileManager.default.removeItem(at: fileURL)
            } else {
                try writeData(JSONEncoder().encode(record), fileURL)
            }
            return (result, nil)
        } catch {
            return (result, error)
        }
    }

    /// The saved record; empty when there is none, and owing an unmute when it cannot be read.
    private func readRecord(at fileURL: URL) -> MediaGuardRecord {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return MediaGuardRecord() }
        do {
            return try JSONDecoder().decode(MediaGuardRecord.self, from: Data(contentsOf: fileURL))
        } catch {
            NSLog("media guard: unreadable record, will unmute once nobody holds it: %@", String(describing: error))
            return MediaGuardRecord(restore: .unmute)
        }
    }
}
