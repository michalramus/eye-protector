import Foundation
import Testing

@testable import MediaGuardCore

private func makeStorePath() -> String {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return directory.appendingPathComponent("media-guard.json").path
}

private let playing = OutputReading(isMuted: false, volume: 0.5)
private let muted = OutputReading(isMuted: true, volume: 0.5)

@Test("A hold saved before a crash is restored after relaunch")
func holdSurvivesRelaunch() throws {
    let storePath = makeStorePath()
    _ = try MediaGuardStore(path: storePath).update { $0.hold("curfew", pid: 10, output: playing) }
    let restoreActions = try MediaGuardStore(path: storePath).update { $0.release("curfew") }
    #expect(restoreActions == [.unmute])
}

@Test("The file is removed once nothing is held or owed")
func emptyRecordRemovesFile() throws {
    let store = MediaGuardStore(path: makeStorePath())
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    #expect(store.hasRecord)
    _ = try store.update { $0.release("curfew") }
    #expect(!store.hasRecord)
}

/// Counts writes, and fails them when asked.
private final class WriteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var writeCountValue = 0
    let isFailing: Bool

    init(isFailing: Bool = false) {
        self.isFailing = isFailing
    }

    var writeCount: Int { lock.withLock { writeCountValue } }

    func write(_ data: Data, to fileURL: URL) throws {
        lock.withLock { writeCountValue += 1 }
        if isFailing { throw CocoaError(.fileWriteNoPermission) }
        try data.write(to: fileURL, options: .atomic)
    }
}

@Test("An unchanged record is not written again")
func unchangedRecordNotRewritten() throws {
    let writeLog = WriteLog()
    let store = MediaGuardStore(path: makeStorePath(), writeData: writeLog.write)
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    _ = try store.update { $0.recheck("curfew", pid: 10, output: muted, isPauseDue: false) }
    #expect(writeLog.writeCount == 1)
}
